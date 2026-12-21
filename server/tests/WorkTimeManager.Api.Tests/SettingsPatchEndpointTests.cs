using System.Net;
using System.Net.Http.Json;
using System.Security.Claims;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using Google.Cloud.Firestore;
using Google.Cloud.Firestore.V1;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Tests.Integration;

namespace WorkTimeManager.Api.Tests;

/// <summary>Test-Anmeldung: UID aus dem Header <c>X-Test-Uid</c>, ohne Header nicht angemeldet.</summary>
internal sealed class TestAuthHandler(
    IOptionsMonitor<AuthenticationSchemeOptions> options, ILoggerFactory logger, UrlEncoder encoder)
    : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
{
    public const string SchemeName = "Test";
    public const string UidHeader = "X-Test-Uid";

    protected override Task<AuthenticateResult> HandleAuthenticateAsync()
    {
        if (!Request.Headers.TryGetValue(UidHeader, out var uid) || string.IsNullOrEmpty(uid))
            return Task.FromResult(AuthenticateResult.NoResult());
        var identity = new ClaimsIdentity([new Claim("user_id", uid.ToString())], SchemeName);
        return Task.FromResult(AuthenticateResult.Success(new AuthenticationTicket(new ClaimsPrincipal(identity), SchemeName)));
    }
}

internal static class SettingsPatchTestHost
{
    public static WebApplicationFactory<Program> WithTestAuthAndDb(
        this WebApplicationFactory<Program> factory, FirestoreDb db) =>
        factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
        {
            services.AddAuthentication(TestAuthHandler.SchemeName)
                .AddScheme<AuthenticationSchemeOptions, TestAuthHandler>(TestAuthHandler.SchemeName, _ => { });
            services.RemoveAll<FirestoreDb>();
            services.AddSingleton(db);
        }));

    public static HttpClient ClientFor(this WebApplicationFactory<Program> factory, string uid)
    {
        var client = factory.CreateClient();
        client.DefaultRequestHeaders.Add(TestAuthHandler.UidHeader, uid);
        return client;
    }

    public static Task<HttpResponseMessage> PatchJsonAsync(this HttpClient client, string url, string json) =>
        client.PatchAsync(url, new StringContent(json, Encoding.UTF8, "application/json"));
}

/// <summary>
/// #597: <c>PATCH /api/settings</c> lehnt ungültige Bodys mit 400 ab, bevor Firestore berührt wird.
/// Die Firestore-Instanz zeigt auf einen nicht erreichbaren Host — ein Zugriff würde den Test scheitern lassen.
/// </summary>
public class SettingsPatchValidationEndpointTests(WebApplicationFactory<Program> factory)
    : IClassFixture<WebApplicationFactory<Program>>
{
    private static readonly FirestoreDb UnreachableDb = FirestoreDb.Create(
        "unreachable-test",
        new FirestoreClientBuilder
        {
            Endpoint = "127.0.0.1:1",
            ChannelCredentials = Grpc.Core.ChannelCredentials.Insecure,
        }.Build());

    private readonly HttpClient _client = factory.WithTestAuthAndDb(UnreachableDb).ClientFor("user-validation");

    [Theory]
    [InlineData("", "invalid_json", null)]
    [InlineData("[1]", "invalid_json", null)]
    [InlineData("{}", "empty_patch", null)]
    [InlineData("""{"effectiveDate":"2026-12-04"}""", "empty_patch", null)]
    [InlineData("""{"foo":true}""", "unknown_field", "foo")]
    [InlineData("""{"weeklyTargetHours":200}""", "invalid_value", "weeklyTargetHours")]
    [InlineData("""{"workdays":[1,1]}""", "invalid_value", "workdays")]
    [InlineData("""{"vacationDaysPerYear":400}""", "invalid_value", "vacationDaysPerYear")]
    [InlineData("""{"bundesland":"atlantis"}""", "invalid_value", "bundesland")]
    [InlineData("""{"notificationTime":"25:00"}""", "invalid_value", "notificationTime")]
    [InlineData("""{"workdays":[1],"effectiveDate":"2026-13-01"}""", "invalid_value", "effectiveDate")]
    [InlineData("""{"notifyBreaks":"ja"}""", "invalid_value", "notifyBreaks")]
    public async Task InvalidBody_Returns400ProblemWithCodeAndField(string json, string code, string? field)
    {
        var response = await _client.PatchJsonAsync("/api/settings?profileId=second", json);

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);
        using var problem = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.Equal(code, problem.RootElement.GetProperty("code").GetString());
        var fieldElement = problem.RootElement.GetProperty("field");
        Assert.Equal(field, fieldElement.ValueKind == JsonValueKind.Null ? null : fieldElement.GetString());
        Assert.False(string.IsNullOrWhiteSpace(problem.RootElement.GetProperty("detail").GetString()));
    }

    [Fact]
    public async Task WithoutToken_Returns401EvenWithInvalidBody()
    {
        var anonymous = factory.WithTestAuthAndDb(UnreachableDb).CreateClient();
        var response = await anonymous.PatchJsonAsync("/api/settings", "{}");
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }
}

/// <summary>#597: Merge-Verhalten von <c>PATCH /api/settings</c> gegen den Firestore-Emulator (ohne Docker übersprungen).</summary>
[Collection(FirestoreEmulatorCollection.Name)]
public class SettingsPatchEmulatorEndpointTests(FirestoreEmulatorFixture fixture)
{
    private static readonly CancellationToken Ct = CancellationToken.None;

    private static string NewUid() => $"user-{Guid.NewGuid():N}";

    private (HttpClient Client, SettingsRepository Repo, WebApplicationFactory<Program> Factory) Start(string uid)
    {
        Skip.If(fixture.SkipReason is not null, fixture.SkipReason);
        var factory = new WebApplicationFactory<Program>().WithTestAuthAndDb(fixture.Db!);
        return (factory.ClientFor(uid), new SettingsRepository(fixture.Db!), factory);
    }

    private static async Task<SettingsDto> ReadSettings(HttpResponseMessage response)
    {
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        return (await response.Content.ReadFromJsonAsync<SettingsDto>())!;
    }

    [SkippableFact]
    public async Task Patch_ChangesOnlySetField_KeepsAllOthers()
    {
        var uid = NewUid();
        var (client, repo, factory) = Start(uid);
        using var _ = factory;
        await repo.SaveAsync(uid, new SettingsDto
        {
            WeeklyTargetHours = 38.5,
            Workdays = [1, 2, 3, 4],
            NotificationsEnabled = true,
            NotificationTime = "07:30",
            NotificationDays = [1, 3],
            NotifyBreaks = true,
            VacationDaysPerYear = 25,
            Bundesland = "bayern",
            ShowWorkLocationOnDashboard = true,
            ShowHomeOfficeOnDashboard = false,
        }, null, Ct);

        var result = await ReadSettings(await client.PatchJsonAsync(
            "/api/settings", """{"weeklyTargetHours":30,"effectiveDate":"2026-12-04"}"""));

        Assert.Equal(30, result.WeeklyTargetHours);
        Assert.Equal([1, 2, 3, 4], result.Workdays);
        Assert.True(result.NotificationsEnabled);
        Assert.Equal("07:30", result.NotificationTime);
        Assert.Equal([1, 3], result.NotificationDays);
        Assert.True(result.NotifyBreaks);
        Assert.Equal(25, result.VacationDaysPerYear);
        Assert.Equal("bayern", result.Bundesland);
        Assert.True(result.ShowWorkLocationOnDashboard);
        Assert.False(result.ShowHomeOfficeOnDashboard);
        Assert.Equal(30, (await repo.GetAsync(uid, null, Ct)).WeeklyTargetHours);
    }

    [SkippableFact]
    public async Task TwoPatchesOfDifferentFields_BothSurvive()
    {
        var uid = NewUid();
        var (client, repo, factory) = Start(uid);
        using var _ = factory;

        // Parallel wie zwei schnelle Änderungen im Client: kein Lesen-Ändern-Schreiben, kein verlorenes Update.
        var responses = await Task.WhenAll(
            client.PatchJsonAsync("/api/settings", """{"workdays":[1,2,3]}"""),
            client.PatchJsonAsync("/api/settings", """{"vacationDaysPerYear":27}"""));
        Assert.All(responses, r => Assert.Equal(HttpStatusCode.OK, r.StatusCode));

        var stored = await repo.GetAsync(uid, null, Ct);
        Assert.Equal([1, 2, 3], stored.Workdays);
        Assert.Equal(27, stored.VacationDaysPerYear);
    }

    [SkippableFact]
    public async Task Patch_OnMissingDocument_CreatesItWithDefaultsForOthers()
    {
        var uid = NewUid();
        var (client, _, factory) = Start(uid);
        using var __ = factory;

        var result = await ReadSettings(await client.PatchJsonAsync("/api/settings", """{"notifyBreaks":true}"""));

        Assert.True(result.NotifyBreaks);
        Assert.Equal(40, result.WeeklyTargetHours);
        Assert.Equal([1, 2, 3, 4, 5], result.Workdays);
        Assert.Equal(30, result.VacationDaysPerYear);
        Assert.Null(result.Bundesland);
        Assert.True(result.ShowHomeOfficeOnDashboard);
    }

    [SkippableFact]
    public async Task Patch_EmptyBundesland_DeletesOnlyBundesland()
    {
        var uid = NewUid();
        var (client, repo, factory) = Start(uid);
        using var _ = factory;
        await repo.SaveAsync(uid, new SettingsDto { Bundesland = "berlin", VacationDaysPerYear = 20 }, null, Ct);

        var result = await ReadSettings(await client.PatchJsonAsync("/api/settings", """{"bundesland":""}"""));

        Assert.Null(result.Bundesland);
        Assert.Equal(20, result.VacationDaysPerYear);
    }

    [SkippableFact]
    public async Task Patch_WithProfileId_TouchesOnlyThatProfile()
    {
        var uid = NewUid();
        var (client, repo, factory) = Start(uid);
        using var _ = factory;
        await repo.SaveAsync(uid, new SettingsDto { WeeklyTargetHours = 40, VacationDaysPerYear = 30 }, null, Ct);
        await repo.SaveAsync(uid, new SettingsDto { WeeklyTargetHours = 20, VacationDaysPerYear = 10 }, "second", Ct);

        var result = await ReadSettings(await client.PatchJsonAsync(
            "/api/settings?profileId=second", """{"weeklyTargetHours":15}"""));

        Assert.Equal(15, result.WeeklyTargetHours);
        Assert.Equal(10, result.VacationDaysPerYear);
        var root = await repo.GetAsync(uid, null, Ct);
        Assert.Equal(40, root.WeeklyTargetHours);

        var viaDefault = await ReadSettings(await client.PatchJsonAsync(
            "/api/settings?profileId=default", """{"vacationDaysPerYear":31}"""));
        Assert.Equal(31, viaDefault.VacationDaysPerYear);
        Assert.Equal(40, viaDefault.WeeklyTargetHours);
        Assert.Equal(10, (await repo.GetAsync(uid, "second", Ct)).VacationDaysPerYear);
    }

    [SkippableFact]
    public async Task InvalidPatch_WritesNothing()
    {
        var uid = NewUid();
        var (client, repo, factory) = Start(uid);
        using var _ = factory;
        await repo.SaveAsync(uid, new SettingsDto { WeeklyTargetHours = 40, NotifyBreaks = false }, null, Ct);

        var response = await client.PatchJsonAsync("/api/settings", """{"notifyBreaks":true,"workdays":[0]}""");

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.False((await repo.GetAsync(uid, null, Ct)).NotifyBreaks);
    }
}

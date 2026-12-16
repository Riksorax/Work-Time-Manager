using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Google.Cloud.Firestore;
using Google.Cloud.Firestore.V1;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Firestore.Documents;
using WorkTimeManager.Api.Tests.Integration;

namespace WorkTimeManager.Api.Tests;

internal static class CorrectionTestHttp
{
    public static async Task<string> ProblemCode(HttpResponseMessage response, HttpStatusCode status)
    {
        Assert.Equal(status, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);
        using var problem = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        return problem.RootElement.GetProperty("code").GetString()!;
    }

    public static async Task<T> Read<T>(HttpResponseMessage response, HttpStatusCode status = HttpStatusCode.OK)
    {
        Assert.Equal(status, response.StatusCode);
        return (await response.Content.ReadFromJsonAsync<T>())!;
    }
}

/// <summary>
/// #536 Teil A4: <c>POST /api/overtime/corrections</c> lehnt ungültige Bodys mit 400 ab, bevor Firestore berührt wird
/// (die Firestore-Instanz zeigt auf einen nicht erreichbaren Host).
/// </summary>
public class OvertimeCorrectionValidationEndpointTests(WebApplicationFactory<Program> factory)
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
    [InlineData("", "invalid_json")]
    [InlineData("""{"date":"2026-12-09","amountMs":60000,"x":1}""", "unknown_field")]
    [InlineData("""{"date":"2026-13-01","amountMs":60000}""", "invalid_date")]
    [InlineData("""{"date":"2026-12-09"}""", "invalid_amount")]
    [InlineData("""{"date":"2026-12-09","amountMs":60000,"targetBalanceMs":60000}""", "invalid_amount")]
    [InlineData("""{"date":"2026-12-09","amountMs":0}""", "invalid_amount")]
    [InlineData("""{"date":"2026-12-09","amountMs":1000}""", "invalid_amount")]
    [InlineData("""{"date":"2026-12-09","amountMs":60000,"note":7}""", "invalid_note")]
    public async Task InvalidBody_Returns400ProblemWithCode(string body, string code)
    {
        var response = await _client.PostAsync(
            "/api/overtime/corrections?profileId=p2",
            new StringContent(body, System.Text.Encoding.UTF8, "application/json"));

        Assert.Equal(code, await CorrectionTestHttp.ProblemCode(response, HttpStatusCode.BadRequest));
    }
}

/// <summary>
/// #536 Teil A4: Status-Codes und JSON-Form der Korrektur-Endpunkte über die ganze Pipeline, mit der Fälschung aus A3 statt
/// Firestore (läuft ohne Emulator).
/// </summary>
public class OvertimeCorrectionEndpointTests(WebApplicationFactory<Program> factory)
    : IClassFixture<WebApplicationFactory<Program>>
{
    private const string Uid = "user-corrections";
    private const long Min = 60_000L;
    private static readonly TimeSpan Berlin = TimeSpan.FromHours(1);
    private static readonly DateTimeOffset Now = new(2026, 12, 9, 20, 0, 0, Berlin);

    private readonly FakeOvertimeBalanceStore _store = new();

    /// <summary>Nicht erreichbar: Ein Zugriff an der Fälschung vorbei würde den Test scheitern lassen.</summary>
    private static readonly FirestoreDb UnreachableDb = FirestoreDb.Create(
        "unreachable-test",
        new FirestoreClientBuilder
        {
            Endpoint = "127.0.0.1:1",
            ChannelCredentials = Grpc.Core.ChannelCredentials.Insecure,
        }.Build());

    private HttpClient Client() => factory.WithTestAuthAndDb(UnreachableDb).WithWebHostBuilder(b => b.ConfigureTestServices(services =>
    {
        services.RemoveAll<IOvertimeBalanceStore>();
        services.AddSingleton<IOvertimeBalanceStore>(_store);
        services.RemoveAll<IOvertimeLedgerConfigSource>();
        services.AddSingleton<IOvertimeLedgerConfigSource>(new FakeLedgerConfig(OvertimeLedgerConfig.Disabled));
        services.RemoveAll<TimeProvider>();
        services.AddSingleton<TimeProvider>(new FixedTimeProvider(Now));
    })).ClientFor(Uid);

    private OvertimeLedgerDocument SeedLedger(string? profileId = null)
    {
        var doc = new OvertimeLedgerDocument
        {
            StartDate = "2026-12-01",
            StartMinutes = 100,
            ActivatedAt = Timestamp.FromDateTimeOffset(Now.AddDays(-8)),
            Source = "tester",
            TargetHistory = FirestoreMappings.ToDocument([new TargetPeriod(new DateOnly(2026, 12, 1), 40, [1, 2, 3, 4, 5])]),
        };
        _store.Ledgers[FakeOvertimeBalanceStore.Key(Uid, profileId)] = doc;
        return doc;
    }

    [Fact]
    public async Task LegacyProfile_AllThree_Return409LedgerInactive()
    {
        var client = Client();

        var list = await client.GetAsync("/api/overtime/corrections");
        var post = await client.PostAsJsonAsync("/api/overtime/corrections", new { date = "2026-12-09", amountMs = Min });
        var delete = await client.DeleteAsync("/api/overtime/corrections/abc");

        Assert.Equal("ledger_inactive", await CorrectionTestHttp.ProblemCode(list, HttpStatusCode.Conflict));
        Assert.Equal("ledger_inactive", await CorrectionTestHttp.ProblemCode(post, HttpStatusCode.Conflict));
        Assert.Equal("ledger_inactive", await CorrectionTestHttp.ProblemCode(delete, HttpStatusCode.Conflict));
    }

    [Fact]
    public async Task Post_Amount_Returns201_ListShowsIt_DeleteReturns204_ThenUnknown404()
    {
        SeedLedger("p2");
        var client = Client();

        var created = await CorrectionTestHttp.Read<OvertimeCorrectionResultDto>(
            await client.PostAsJsonAsync(
                "/api/overtime/corrections?profileId=p2", new { date = "2026-12-09", amountMs = 90 * Min, note = " Abgleich " }),
            HttpStatusCode.Created);
        var list = await CorrectionTestHttp.Read<List<OvertimeCorrectionDto>>(
            await client.GetAsync("/api/overtime/corrections?profileId=p2"));
        var deleted = await client.DeleteAsync($"/api/overtime/corrections/{created.Correction!.Id}?profileId=p2");
        var again = await client.DeleteAsync($"/api/overtime/corrections/{created.Correction.Id}?profileId=p2");

        Assert.Equal(("2026-12-09", 90 * Min, "Abgleich", Now), (
            created.Correction.Date, created.Correction.AmountMs, created.Correction.Note, created.Correction.CreatedAt));
        Assert.Equal((100 + 90) * Min, created.Balance.BalanceMs);
        Assert.Equal(created.Correction, Assert.Single(list));
        Assert.Equal(HttpStatusCode.NoContent, deleted.StatusCode);
        Assert.Equal("not_found", await CorrectionTestHttp.ProblemCode(again, HttpStatusCode.NotFound));
        Assert.Empty(_store.Ledgers[FakeOvertimeBalanceStore.Key(Uid, "p2")].Corrections);
    }

    [Fact]
    public async Task Post_TargetWithZeroDifference_Returns200WithNullCorrection()
    {
        SeedLedger();
        var client = Client();

        var response = await client.PostAsJsonAsync(
            "/api/overtime/corrections", new { date = "2026-12-09", targetBalanceMs = 100 * Min });
        var json = await response.Content.ReadAsStringAsync();
        var result = await CorrectionTestHttp.Read<OvertimeCorrectionResultDto>(response);

        Assert.Contains("\"correction\":null", json);
        Assert.Null(result.Correction);
        Assert.Equal(100 * Min, result.Balance.BalanceMs);
        Assert.Empty(_store.CorrectionWrites);
    }

    [Fact]
    public async Task Post_Target_BooksDifference()
    {
        SeedLedger();
        var client = Client();

        var result = await CorrectionTestHttp.Read<OvertimeCorrectionResultDto>(
            await client.PostAsJsonAsync("/api/overtime/corrections", new { date = "2026-12-09", targetBalanceMs = 40 * Min }),
            HttpStatusCode.Created);

        Assert.Equal(-60 * Min, result.Correction!.AmountMs);
        Assert.Equal(40 * Min, result.Balance.BalanceMs);
    }

    [Fact]
    public async Task Post_BeforeStartDate_Returns400BeforeStart()
    {
        SeedLedger();

        var response = await Client().PostAsJsonAsync(
            "/api/overtime/corrections", new { date = "2026-11-30", amountMs = Min });

        Assert.Equal("before_start", await CorrectionTestHttp.ProblemCode(response, HttpStatusCode.BadRequest));
    }

    [Fact]
    public async Task Post_TargetDifferenceTooLarge_Returns400InvalidAmount()
    {
        SeedLedger().StartMinutes = -OvertimeLedgerRules.MaxCorrectionMinutes;

        var response = await Client().PostAsJsonAsync(
            "/api/overtime/corrections", new { date = "2026-12-09", targetBalanceMs = Min });

        Assert.Equal("invalid_amount", await CorrectionTestHttp.ProblemCode(response, HttpStatusCode.BadRequest));
    }

    [Fact]
    public async Task Post_AtLimit_Returns400TooManyCorrections()
    {
        var doc = SeedLedger();
        for (var i = 0; i < OvertimeLedgerRules.MaxCorrections; i++)
            doc.Corrections[$"c{i}"] = new OvertimeCorrectionData { Date = "2026-12-02", Minutes = 1, CreatedAt = Timestamp.FromDateTimeOffset(Now) };

        var response = await Client().PostAsJsonAsync(
            "/api/overtime/corrections", new { date = "2026-12-09", amountMs = Min });

        Assert.Equal("too_many_corrections", await CorrectionTestHttp.ProblemCode(response, HttpStatusCode.BadRequest));
    }

    [Fact]
    public async Task Post_PersistentConflict_Returns409ConcurrentUpdate()
    {
        SeedLedger();
        _store.BeforeCorrectionWrite = key => _store.Touch(key);

        var response = await Client().PostAsJsonAsync(
            "/api/overtime/corrections", new { date = "2026-12-09", amountMs = Min });

        Assert.Equal("concurrent_update", await CorrectionTestHttp.ProblemCode(response, HttpStatusCode.Conflict));
    }
}

/// <summary>
/// #536 Teil A4 gegen den Firestore-Emulator (ohne Emulator übersprungen): Korrekturen im echten <c>overtime/ledger</c>,
/// Profilbezug, Löschen, parallele Buchungen.
/// </summary>
[Collection(FirestoreEmulatorCollection.Name)]
public class OvertimeCorrectionEmulatorTests(FirestoreEmulatorFixture fixture)
{
    private static readonly CancellationToken Ct = CancellationToken.None;
    private static readonly TimeSpan Berlin = TimeSpan.FromHours(1);
    private static readonly DateTimeOffset Now = new(2026, 12, 9, 20, 0, 0, Berlin);
    private const long Min = 60_000L;

    private static string NewUid() => $"user-{Guid.NewGuid():N}";

    private FirestoreDb Db => fixture.Db!;

    private (HttpClient Client, WebApplicationFactory<Program> Factory) Start(string uid)
    {
        Skip.If(fixture.SkipReason is not null, fixture.SkipReason);
        var factory = new WebApplicationFactory<Program>().WithTestAuthAndDb(Db)
            .WithWebHostBuilder(b => b.ConfigureTestServices(services =>
            {
                services.RemoveAll<TimeProvider>();
                services.AddSingleton<TimeProvider>(new FixedTimeProvider(Now));
            }));
        return (factory.ClientFor(uid), factory);
    }

    private Task<bool> SeedLedger(string uid, string? profileId, int startMinutes) =>
        new OvertimeLedgerRepository(Db).TryCreateAsync(uid, profileId, new OvertimeLedgerDocument
        {
            StartDate = "2026-12-01",
            StartMinutes = startMinutes,
            ActivatedAt = Timestamp.FromDateTimeOffset(Now.AddDays(-8)),
            Source = "tester",
            TargetHistory = [new() { From = "2026-12-01", WeeklyTargetHours = 40, Workdays = [1, 2, 3, 4, 5] }],
        }, Ct);

    [SkippableFact]
    public async Task Corrections_RoundTrip_InProfile_AndDelete()
    {
        var uid = NewUid();
        var (client, factory) = Start(uid);
        using var _ = factory;
        await SeedLedger(uid, "p2", 100);

        var legacy = await client.GetAsync("/api/overtime/corrections");
        var created = await CorrectionTestHttp.Read<OvertimeCorrectionResultDto>(
            await client.PostAsJsonAsync(
                "/api/overtime/corrections?profileId=p2", new { date = "2026-12-09", targetBalanceMs = 40 * Min, note = "Abgleich" }),
            HttpStatusCode.Created);
        var stored = (await new OvertimeLedgerRepository(Db).GetAsync(uid, "p2", Ct))!;
        var list = await CorrectionTestHttp.Read<List<OvertimeCorrectionDto>>(
            await client.GetAsync("/api/overtime/corrections?profileId=p2"));
        var balance = await CorrectionTestHttp.Read<OvertimeBalanceDto>(
            await client.GetAsync("/api/overtime/balance?date=2026-12-09&profileId=p2"));

        Assert.Equal(HttpStatusCode.Conflict, legacy.StatusCode);
        Assert.Equal(-60 * Min, created.Correction!.AmountMs);
        var data = stored.Corrections[created.Correction.Id];
        Assert.Equal(("2026-12-09", -60, "Abgleich"), (data.Date, data.Minutes, data.Note));
        Assert.Equal(Now, data.CreatedAt.ToDateTimeOffset());
        Assert.Equal(created.Correction, Assert.Single(list));
        Assert.Equal(40 * Min, balance.BalanceMs);
        Assert.Single(stored.TargetHistory);

        Assert.Equal(HttpStatusCode.NoContent,
            (await client.DeleteAsync($"/api/overtime/corrections/{created.Correction.Id}?profileId=p2")).StatusCode);
        Assert.Equal(HttpStatusCode.NotFound,
            (await client.DeleteAsync($"/api/overtime/corrections/{created.Correction.Id}?profileId=p2")).StatusCode);
        Assert.Empty((await new OvertimeLedgerRepository(Db).GetAsync(uid, "p2", Ct))!.Corrections);
    }

    [SkippableFact]
    public async Task ParallelPosts_AllCorrectionsAreKept()
    {
        var uid = NewUid();
        var (client, factory) = Start(uid);
        using var _ = factory;
        await SeedLedger(uid, null, 0);

        var responses = await Task.WhenAll(Enumerable.Range(1, 5).Select(i =>
            client.PostAsJsonAsync("/api/overtime/corrections", new { date = "2026-12-09", amountMs = i * Min })));

        Assert.All(responses, r => Assert.Equal(HttpStatusCode.Created, r.StatusCode));
        var stored = (await new OvertimeLedgerRepository(Db).GetAsync(uid, null, Ct))!;
        Assert.Equal(5, stored.Corrections.Count);
        Assert.Equal(15, stored.Corrections.Values.Sum(c => c.Minutes));
    }

    [SkippableFact]
    public async Task Repository_StaleUpdateTime_IsRejected()
    {
        Skip.If(fixture.SkipReason is not null, fixture.SkipReason);
        var uid = NewUid();
        await SeedLedger(uid, null, 0);
        var repo = new OvertimeLedgerRepository(Db);
        var read = (await repo.GetAsync(uid, null, Ct))!;
        var data = new OvertimeCorrectionData { Date = "2026-12-09", Minutes = 5, CreatedAt = Timestamp.FromDateTimeOffset(Now) };

        Assert.NotNull(read.UpdateTime);
        Assert.True(await repo.TryAddCorrectionAsync(uid, null, "a", data, read.UpdateTime, Ct));
        Assert.False(await repo.TryAddCorrectionAsync(uid, null, "b", data, read.UpdateTime, Ct));
        Assert.False(await repo.TryDeleteCorrectionAsync(uid, null, "a", read.UpdateTime, Ct));
        Assert.False(await repo.TryAddCorrectionAsync(NewUid(), null, "c", data, read.UpdateTime, Ct));

        var fresh = (await repo.GetAsync(uid, null, Ct))!;
        Assert.Equal(["a"], fresh.Corrections.Keys);
        Assert.True(await repo.TryDeleteCorrectionAsync(uid, null, "a", fresh.UpdateTime, Ct));
        Assert.Empty((await repo.GetAsync(uid, null, Ct))!.Corrections);
    }
}

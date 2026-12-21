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
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Tests.Integration;

namespace WorkTimeManager.Api.Tests;

/// <summary>
/// #536: <c>GET /api/overtime/balance</c> lehnt ungültige Parameter mit 400 ab, bevor Firestore berührt wird
/// (die Firestore-Instanz zeigt auf einen nicht erreichbaren Host).
/// </summary>
public class OvertimeBalanceValidationEndpointTests(WebApplicationFactory<Program> factory)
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
    [InlineData("/api/overtime/balance", "invalid_date")]
    [InlineData("/api/overtime/balance?date=", "invalid_date")]
    [InlineData("/api/overtime/balance?date=2026-02-30", "invalid_date")]
    [InlineData("/api/overtime/balance?date=09.12.2026", "invalid_date")]
    [InlineData("/api/overtime/balance?date=1999-12-31", "invalid_date")]
    [InlineData("/api/overtime/balance?date=2101-01-01&profileId=p2", "invalid_date")]
    [InlineData("/api/overtime/balance?date=2026-12-09&tz=Mars/Olympus", "invalid_tz")]
    [InlineData("/api/overtime/balance?date=2026-12-09&tz=localtime", "invalid_tz")]
    [InlineData("/api/overtime/balance?date=2026-12-09&tz=W.%20Europe%20Standard%20Time", "invalid_tz")]
    public async Task InvalidQuery_Returns400ProblemWithCode(string url, string code)
    {
        var response = await _client.GetAsync(url);

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);
        using var problem = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.Equal(code, problem.RootElement.GetProperty("code").GetString());
    }
}

/// <summary>
/// #536 Teil A3 gegen den Firestore-Emulator (ohne Emulator übersprungen): Umstellung über
/// <c>server_config/overtime_ledger</c>, alte Endpunkte, Soll-Historie, Ledger-Repository.
/// </summary>
[Collection(FirestoreEmulatorCollection.Name)]
public class OvertimeBalanceEmulatorTests(FirestoreEmulatorFixture fixture)
{
    private static readonly CancellationToken Ct = CancellationToken.None;
    private static readonly TimeSpan Berlin = TimeSpan.FromHours(1);

    /// <summary>Feste Uhr: Mi 09.12.2026 20:00 in Berlin.</summary>
    private static readonly DateTimeOffset Now = new(2026, 12, 9, 20, 0, 0, Berlin);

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

    /// <summary>Nimmt <paramref name="uid"/> in die Tester-Liste auf (andere Tests bleiben unberührt, kein activeFrom).</summary>
    private Task AddTester(string uid) =>
        Db.Collection(ServerConfigRepository.Collection).Document(ServerConfigRepository.OvertimeLedgerDocumentId)
            .SetAsync(new Dictionary<string, object>
            {
                ["enabled"] = true,
                ["testerUids"] = FieldValue.ArrayUnion(uid),
            }, SetOptions.MergeAll, Ct);

    private static WorkEntryDto Work(int day, int startHour, int endHour) => new()
    {
        Id = $"2026-12-{day:D2}",
        Date = new DateTimeOffset(2026, 12, day, 0, 0, 0, TimeSpan.Zero),
        WorkStart = new DateTimeOffset(2026, 12, day, startHour, 0, 0, Berlin),
        WorkEnd = new DateTimeOffset(2026, 12, day, endHour, 0, 0, Berlin),
    };

    private static async Task<T> Read<T>(HttpResponseMessage response)
    {
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        return (await response.Content.ReadFromJsonAsync<T>())!;
    }

    [SkippableFact]
    public async Task NotATester_EverythingStaysLegacy()
    {
        var uid = NewUid();
        var (client, factory) = Start(uid);
        using var _ = factory;
        var overtime = new OvertimeRepository(Db);
        await overtime.SaveAsync(uid, 120, null, Ct);

        var balance = await Read<OvertimeBalanceDto>(await client.GetAsync("/api/overtime/balance?date=2026-12-09"));
        var put = await Read<OvertimeDto>(await client.PutAsJsonAsync("/api/overtime", new { minutes = 45 }));

        Assert.Equal("legacy", balance.Mode);
        Assert.Equal(120 * 60_000L, balance.BalanceMs);
        Assert.NotNull(balance.LastUpdated);
        Assert.Equal(45, put.Minutes);
        Assert.Equal(45, (await overtime.GetAsync(uid, null, Ct)).Minutes);
        Assert.Null(await new OvertimeLedgerRepository(Db).GetAsync(uid, null, Ct));
    }

    [SkippableFact]
    public async Task Tester_IsActivatedOnce_OldPutIsIgnored_OldGetIsRecalculated()
    {
        var uid = NewUid();
        var (client, factory) = Start(uid);
        using var _ = factory;
        await AddTester(uid);
        var overtime = new OvertimeRepository(Db);
        await overtime.SaveAsync(uid, 100, "p2", Ct);
        await new WorkEntryRepository(Db).SaveAsync(uid, Work(9, 8, 17), "p2", Ct);

        var first = await Read<OvertimeBalanceDto>(
            await client.GetAsync("/api/overtime/balance?date=2026-12-09&tz=Europe/Berlin&profileId=p2"));
        var ledger = await new OvertimeLedgerRepository(Db).GetAsync(uid, "p2", Ct);

        Assert.Equal("ledger", first.Mode);
        Assert.NotNull(ledger);
        Assert.Equal("2026-12-09", ledger.StartDate);
        Assert.Equal("tester", ledger.Source);
        Assert.Equal(100, ledger.LegacyMinutes);
        Assert.Single(ledger.TargetHistory);
        Assert.Null(await new OvertimeLedgerRepository(Db).GetAsync(uid, null, Ct));

        var put = await Read<OvertimeDto>(await client.PutAsJsonAsync("/api/overtime?profileId=p2", new { minutes = 9999 }));
        var get = await Read<OvertimeDto>(await client.GetAsync("/api/overtime?profileId=p2"));
        var second = await Read<OvertimeBalanceDto>(
            await client.GetAsync("/api/overtime/balance?date=2026-12-09&profileId=p2"));

        Assert.Equal(100, (await overtime.GetAsync(uid, "p2", Ct)).Minutes);
        Assert.Equal(first.BalanceMs / 60_000, put.Minutes);
        Assert.Equal(put, get);
        Assert.Equal(new DateTimeOffset(2026, 12, 9, 17, 0, 0, Berlin), get.LastUpdated);
        Assert.Equal(first.StartBalanceMs, second.StartBalanceMs);
    }

    [SkippableFact]
    public async Task SettingsChange_OnActivatedProfile_WritesTargetHistoryInSameBatch()
    {
        var uid = NewUid();
        var (client, factory) = Start(uid);
        using var _ = factory;
        await AddTester(uid);
        await Read<OvertimeBalanceDto>(await client.GetAsync("/api/overtime/balance?date=2026-12-01"));

        await Read<SettingsDto>(await client.PatchJsonAsync(
            "/api/settings", """{"weeklyTargetHours":30,"effectiveDate":"2026-12-05"}"""));
        await Read<SettingsDto>(await client.PutAsJsonAsync(
            "/api/settings", new SettingsDto { WeeklyTargetHours = 30, Workdays = [1, 2, 3, 4], Bundesland = "" }));

        var ledger = (await new OvertimeLedgerRepository(Db).GetAsync(uid, null, Ct))!;
        Assert.Equal(["2026-12-01", "2026-12-05", "2026-12-09"], ledger.TargetHistory.Select(p => p.From));
        Assert.Equal(30, ledger.TargetHistory[1].WeeklyTargetHours);
        Assert.Equal([1, 2, 3, 4], ledger.TargetHistory[2].Workdays);
        var settings = await new SettingsRepository(Db).GetAsync(uid, null, Ct);
        Assert.Equal([1, 2, 3, 4], settings.Workdays);
    }

    [SkippableFact]
    public async Task LedgerRepository_CreateOnce_RoundTripsAllFields()
    {
        Skip.If(fixture.SkipReason is not null, fixture.SkipReason);
        var repo = new OvertimeLedgerRepository(Db);
        var uid = NewUid();
        var doc = new Firestore.Documents.OvertimeLedgerDocument
        {
            StartDate = "2026-12-09",
            StartMinutes = -40,
            ActivatedAt = Timestamp.FromDateTimeOffset(Now),
            LegacyMinutes = 20,
            LegacyLastUpdated = null,
            StartAdjustmentMinutes = -60,
            Source = "rollout",
            Corrections = new()
            {
                ["c1"] = new() { Date = "2026-12-10", Minutes = 90, Note = "Abgleich", CreatedAt = Timestamp.FromDateTimeOffset(Now) },
            },
            TargetHistory = [new() { From = "2026-12-09", WeeklyTargetHours = 38.5, Workdays = [1, 2, 3, 4, 5] }],
        };

        Assert.True(await repo.TryCreateAsync(uid, "p2", doc, Ct));
        Assert.False(await repo.TryCreateAsync(uid, "p2", new() { StartDate = "2027-01-01" }, Ct));
        var loaded = (await repo.GetAsync(uid, "p2", Ct))!;

        Assert.Equal(("2026-12-09", -40, 20, -60, "rollout"),
            (loaded.StartDate, loaded.StartMinutes, loaded.LegacyMinutes, loaded.StartAdjustmentMinutes, loaded.Source));
        Assert.Null(loaded.LegacyLastUpdated);
        Assert.Equal("Abgleich", loaded.Corrections["c1"].Note);
        Assert.Equal(38.5, Assert.Single(loaded.TargetHistory).WeeklyTargetHours);
        Assert.Null(await repo.GetAsync(uid, null, Ct));
    }

    [SkippableFact]
    public async Task ServerConfigRepository_ReadsRealDocument()
    {
        Skip.If(fixture.SkipReason is not null, fixture.SkipReason);
        var uid = NewUid();
        await AddTester(uid);

        var config = await new ServerConfigRepository(
                Db, TimeProvider.System, Microsoft.Extensions.Logging.Abstractions.NullLogger<ServerConfigRepository>.Instance)
            .GetOvertimeLedgerConfigAsync(Ct);

        Assert.True(config.Enabled);
        Assert.Contains(uid, config.TesterUids);
    }
}

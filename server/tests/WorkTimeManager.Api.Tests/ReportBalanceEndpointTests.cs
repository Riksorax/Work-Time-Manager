using System.Net;
using System.Net.Http.Json;
using Google.Cloud.Firestore;
using Google.Cloud.Firestore.V1;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Firestore.Documents;
using WorkTimeManager.Api.Tests.Integration;

namespace WorkTimeManager.Api.Tests;

/// <summary>
/// #536 Teil A5: <c>GET /api/reports/monthly/{y}/{m}?date=</c> lehnt einen ungültigen Bezugstag mit 400 ab, bevor Firestore
/// berührt wird (die Firestore-Instanz zeigt auf einen nicht erreichbaren Host).
/// </summary>
public class ReportBalanceValidationEndpointTests(WebApplicationFactory<Program> factory)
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
    [InlineData("/api/reports/monthly/2026/12?date=")]
    [InlineData("/api/reports/monthly/2026/12?date=2026-02-30")]
    [InlineData("/api/reports/monthly/2026/12?date=09.12.2026")]
    [InlineData("/api/reports/monthly/2026/12?date=2026-12-9")]
    [InlineData("/api/reports/monthly/2026/12?date=1999-12-31")]
    [InlineData("/api/reports/monthly/2026/12?date=2101-01-01&profileId=p2")]
    public async Task InvalidDate_Returns400ProblemWithCode(string url)
    {
        var response = await _client.GetAsync(url);

        Assert.Equal("invalid_date", await CorrectionTestHttp.ProblemCode(response, HttpStatusCode.BadRequest));
    }
}

/// <summary>
/// #536 Teil A5 gegen den Firestore-Emulator (ohne Emulator übersprungen): Monatsbericht (<c>totalOvertimeMs</c>) und
/// Prognose (<c>forecast.currentBalanceMs</c>) nehmen bei einem umgestellten Profil den neuen Saldo, sonst den gespeicherten;
/// die Berichte stellen nie um.
/// </summary>
[Collection(FirestoreEmulatorCollection.Name)]
public class ReportBalanceEmulatorTests(FirestoreEmulatorFixture fixture)
{
    private static readonly CancellationToken Ct = CancellationToken.None;
    private static readonly TimeSpan Berlin = TimeSpan.FromHours(1);
    private const long Min = 60_000L;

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

    private static WorkEntryDto Work(int month, int day, int startHour, int endHour) => new()
    {
        Id = $"2026-{month:D2}-{day:D2}",
        Date = new DateTimeOffset(2026, month, day, 0, 0, 0, TimeSpan.Zero),
        WorkStart = new DateTimeOffset(2026, month, day, startHour, 0, 0, Berlin),
        WorkEnd = new DateTimeOffset(2026, month, day, endHour, 0, 0, Berlin),
    };

    /// <summary>
    /// Gespeicherter Saldo 999 min; Einträge an vier Montagen vor der Woche des 09.12. (je 8 h, für die Prognose), Di 08.12.
    /// 8–17 (+60) und Do 10.12. 8–18 (+120).
    /// </summary>
    private async Task SeedEntries(string uid, string? profileId)
    {
        await new OvertimeRepository(Db).SaveAsync(uid, 999, profileId, Ct);
        var entries = new WorkEntryRepository(Db);
        foreach (var e in new[]
                 {
                     Work(11, 9, 8, 16), Work(11, 16, 8, 16), Work(11, 23, 8, 16), Work(11, 30, 8, 16),
                     Work(12, 8, 8, 17), Work(12, 10, 8, 18),
                 })
            await entries.SaveAsync(uid, e, profileId, Ct);
    }

    /// <summary>Ledger ab 01.12.2026 mit 100 min, 40 h Mo–Fr: Saldo 09.12. = 160 min, 10.12. = 280 min.</summary>
    private Task<bool> SeedLedger(string uid, string? profileId) =>
        new OvertimeLedgerRepository(Db).TryCreateAsync(uid, profileId, new OvertimeLedgerDocument
        {
            StartDate = "2026-12-01",
            StartMinutes = 100,
            ActivatedAt = Timestamp.FromDateTimeOffset(Now.AddDays(-8)),
            Source = "tester",
            TargetHistory = [new() { From = "2026-12-01", WeeklyTargetHours = 40, Workdays = [1, 2, 3, 4, 5] }],
        }, Ct);

    [SkippableFact]
    public async Task Legacy_ReportsUseStoredBalance_AndNeverActivate()
    {
        var uid = NewUid();
        var (client, factory) = Start(uid);
        using var _ = factory;
        await SeedEntries(uid, null);
        // Selbst als Tester stellen die Berichte nicht um (nur GET /api/overtime/balance).
        await Db.Collection(ServerConfigRepository.Collection).Document(ServerConfigRepository.OvertimeLedgerDocumentId)
            .SetAsync(new Dictionary<string, object>
            {
                ["enabled"] = true,
                ["testerUids"] = FieldValue.ArrayUnion(uid),
            }, SetOptions.MergeAll, Ct);

        var withoutDate = await CorrectionTestHttp.Read<MonthlyReportDto>(await client.GetAsync("/api/reports/monthly/2026/12"));
        var withDate = await CorrectionTestHttp.Read<MonthlyReportDto>(
            await client.GetAsync("/api/reports/monthly/2026/12?date=2026-12-10"));
        var trend = await CorrectionTestHttp.Read<TrendReportDto>(
            await client.GetAsync("/api/reports/trend/2026/12/9?granularity=week"));

        Assert.Equal(999 * Min, withoutDate.TotalOvertimeMs);
        Assert.Equal(999 * Min, withDate.TotalOvertimeMs);
        Assert.Equal(999 * Min, trend.Forecast!.CurrentBalanceMs);
        Assert.Null(await new OvertimeLedgerRepository(Db).GetAsync(uid, null, Ct));
    }

    [SkippableFact]
    public async Task Ledger_ReportsUseNewBalance_InProfile()
    {
        var uid = NewUid();
        var (client, factory) = Start(uid);
        using var _ = factory;
        await SeedEntries(uid, "p2");
        await SeedEntries(uid, null);
        Assert.True(await SeedLedger(uid, "p2"));

        var atDate = await CorrectionTestHttp.Read<MonthlyReportDto>(
            await client.GetAsync("/api/reports/monthly/2026/12?date=2026-12-10&profileId=p2"));
        var today = await CorrectionTestHttp.Read<MonthlyReportDto>(
            await client.GetAsync("/api/reports/monthly/2026/12?profileId=p2"));
        var otherMonth = await CorrectionTestHttp.Read<MonthlyReportDto>(
            await client.GetAsync("/api/reports/monthly/2026/11?date=2026-12-09&profileId=p2"));
        var trend = await CorrectionTestHttp.Read<TrendReportDto>(
            await client.GetAsync("/api/reports/trend/2026/12/9?granularity=month&profileId=p2"));
        var defaultProfile = await CorrectionTestHttp.Read<MonthlyReportDto>(
            await client.GetAsync("/api/reports/monthly/2026/12?date=2026-12-10"));

        Assert.Equal(280 * Min, atDate.TotalOvertimeMs);
        Assert.Equal(160 * Min, today.TotalOvertimeMs);       // ohne date: heute (09.12.) in Europe/Berlin
        Assert.Equal(160 * Min, otherMonth.TotalOvertimeMs);  // aktueller Saldo, nicht Monatsende (F5)
        Assert.Equal(160 * Min, trend.Forecast!.CurrentBalanceMs);
        Assert.Equal(999 * Min, defaultProfile.TotalOvertimeMs);
    }
}

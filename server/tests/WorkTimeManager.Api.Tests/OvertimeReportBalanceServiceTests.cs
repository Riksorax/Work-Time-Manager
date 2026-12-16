using Google.Cloud.Firestore;
using Microsoft.Extensions.Logging.Abstractions;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Tests;

/// <summary>
/// #536 Teil A5: Saldo für Monatsbericht (<c>totalOvertimeMs</c>, #535) und Prognose (<c>currentBalanceMs</c>, #532) über
/// <see cref="OvertimeBalanceService.GetReportBalanceMsAsync"/>. Feste Uhr und feste Offsets (+01:00 = Europe/Berlin im
/// Dezember); nichts hängt von Datum oder Zone der Maschine ab.
/// </summary>
public class OvertimeReportBalanceServiceTests
{
    private const string Uid = "user-report";
    private const long Min = 60_000L;
    private static readonly TimeSpan Berlin = TimeSpan.FromHours(1);

    private readonly FakeOvertimeBalanceStore _store = new();
    private readonly FakeLedgerConfig _config = new(OvertimeLedgerConfig.Disabled);

    private OvertimeBalanceService Service(DateTimeOffset? now = null) => new(
        _store, _config, new FixedTimeProvider(now ?? new DateTimeOffset(2026, 12, 9, 20, 0, 0, Berlin)),
        NullLogger<OvertimeBalanceService>.Instance);

    private static string K(string? profileId = null) => FakeOvertimeBalanceStore.Key(Uid, profileId);

    private static DateTimeOffset At(DateOnly day, int hour) => new(day.Year, day.Month, day.Day, hour, 0, 0, Berlin);

    private static WorkEntryDto Work(DateOnly day, int startHour, int endHour) => new()
    {
        Id = FirestoreMappings.DayString(day),
        Date = new DateTimeOffset(day.Year, day.Month, day.Day, 0, 0, 0, TimeSpan.Zero),
        WorkStart = At(day, startHour),
        WorkEnd = At(day, endHour),
    };

    /// <summary>
    /// Ledger ab Di 01.12.2026 mit 100 min, 40 h Mo–Fr (Tagessoll 8 h); Einträge Di 08.12. 8–17 (+60), Do 10.12. 8–18
    /// (+120); Korrekturen 09.12. +30 und 11.12. +500.
    /// </summary>
    private void SeedLedgerWithHistory(string? profileId = null)
    {
        _store.Ledgers[K(profileId)] = new OvertimeLedgerDocument
        {
            StartDate = "2026-12-01",
            StartMinutes = 100,
            ActivatedAt = Timestamp.FromDateTimeOffset(At(new DateOnly(2026, 12, 1), 7)),
            Source = "tester",
            TargetHistory = FirestoreMappings.ToDocument(
                [new TargetPeriod(new DateOnly(2026, 12, 1), 40, [1, 2, 3, 4, 5])]),
            Corrections = new()
            {
                ["c1"] = new() { Date = "2026-12-09", Minutes = 30, CreatedAt = Timestamp.FromDateTimeOffset(At(new DateOnly(2026, 12, 9), 9)) },
                ["c2"] = new() { Date = "2026-12-11", Minutes = 500, CreatedAt = Timestamp.FromDateTimeOffset(At(new DateOnly(2026, 12, 9), 9)) },
            },
        };
        _store.Entries[K(profileId)] =
        [
            Work(new DateOnly(2026, 12, 8), 8, 17),
            Work(new DateOnly(2026, 12, 10), 8, 18),
        ];
        // Der alte gespeicherte Saldo darf nach der Umstellung keine Rolle mehr spielen.
        _store.Legacy[K(profileId)] = new OvertimeDto { Minutes = 999 };
    }

    [Fact]
    public async Task Legacy_ReturnsStoredBalance_WithoutReadingServerConfig()
    {
        _store.Legacy[K()] = new OvertimeDto { Minutes = -125, LastUpdated = At(new DateOnly(2026, 12, 9), 17) };

        var ms = await Service().GetReportBalanceMsAsync(Uid, null, new DateOnly(2026, 12, 9), default);

        Assert.Equal(-125 * Min, ms);
        Assert.Equal(0, _config.Reads);
    }

    [Fact]
    public async Task Legacy_EvenWhenEligible_ReportsNeverActivate()
    {
        _config.Config = new OvertimeLedgerConfig(true, new HashSet<string>([Uid], StringComparer.Ordinal), null);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 40 };

        var ms = await Service().GetReportBalanceMsAsync(Uid, null, new DateOnly(2026, 12, 9), default);

        Assert.Equal(40 * Min, ms);
        Assert.Equal(0, _store.CreateAttempts);
        Assert.Empty(_store.Ledgers);
    }

    [Fact]
    public async Task Ledger_WithDate_IsBalanceAtEndOfThatDay()
    {
        SeedLedgerWithHistory();

        var ms = await Service().GetReportBalanceMsAsync(Uid, null, new DateOnly(2026, 12, 9), default);

        Assert.Equal((100 + 60 + 30) * Min, ms); // ohne den 10.12. und die Korrektur vom 11.12.
    }

    [Fact]
    public async Task Ledger_WithDate_MatchesBalanceEndpoint()
    {
        SeedLedgerWithHistory();
        var day = new DateOnly(2026, 12, 11);

        var ms = await Service().GetReportBalanceMsAsync(Uid, null, day, default);
        var balance = await Service().GetBalanceAsync(Uid, null, day, OvertimeBalanceService.DefaultTimeZone, default);

        Assert.Equal((100 + 60 + 30 + 120 + 500) * Min, ms);
        Assert.Equal(balance.BalanceMs, ms);
    }

    [Fact]
    public async Task Ledger_WithoutDate_UsesTodayInEuropeBerlin()
    {
        SeedLedgerWithHistory();
        // 09.12. 23:30 UTC = 10.12. 00:30 in Berlin: der 10.12. zählt schon, die Korrektur vom 11.12. noch nicht.
        var now = new DateTimeOffset(2026, 12, 9, 23, 30, 0, TimeSpan.Zero);

        var ms = await Service(now).GetReportBalanceMsAsync(Uid, null, null, default);

        Assert.Equal((100 + 60 + 30 + 120) * Min, ms);
    }

    [Fact]
    public async Task Ledger_DateBeforeStart_IsStartBalance()
    {
        SeedLedgerWithHistory();

        var ms = await Service().GetReportBalanceMsAsync(Uid, null, new DateOnly(2026, 11, 30), default);

        Assert.Equal(100 * Min, ms);
    }

    [Fact]
    public async Task Profile_OnlyTheConvertedProfileUsesTheLedger()
    {
        SeedLedgerWithHistory("p2");
        _store.Legacy[K()] = new OvertimeDto { Minutes = 7 };
        var day = new DateOnly(2026, 12, 9);

        var converted = await Service().GetReportBalanceMsAsync(Uid, "p2", day, default);
        var legacy = await Service().GetReportBalanceMsAsync(Uid, "default", day, default);

        Assert.Equal((100 + 60 + 30) * Min, converted);
        Assert.Equal(7 * Min, legacy);
        Assert.Single(_store.Ledgers);
    }
}

using Google.Cloud.Firestore;
using Microsoft.Extensions.Logging.Abstractions;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Tests;

/// <summary>
/// #536 Teil A3: <see cref="OvertimeBalanceService"/> mit Fälschungen statt Firestore. Alle Zeiten mit festem Offset
/// (+01:00 = Europe/Berlin im Dezember), die Uhr steht fest; nichts hängt von Datum oder Zone der Maschine ab.
/// </summary>
public class OvertimeBalanceServiceTests
{
    private const string Uid = "user-1";
    private const long Min = 60_000L;
    private static readonly TimeSpan Berlin = TimeSpan.FromHours(1);

    /// <summary>Mittwoch, 09.12.2026 (Bezugstag der Tests).</summary>
    private static readonly DateOnly Today = new(2026, 12, 9);

    private static readonly TimeZoneInfo Zone = OvertimeBalanceService.DefaultTimeZone;

    private readonly FakeOvertimeBalanceStore _store = new();
    private readonly FakeLedgerConfig _config = new(OvertimeLedgerConfig.Disabled);
    private readonly FixedTimeProvider _time = new(new DateTimeOffset(2026, 12, 9, 20, 0, 0, Berlin));

    private OvertimeBalanceService Service => new(_store, _config, _time, NullLogger<OvertimeBalanceService>.Instance);

    private static string K(string? profileId = null) => FakeOvertimeBalanceStore.Key(Uid, profileId);

    private static OvertimeLedgerConfig Testers(params string[] uids) =>
        new(true, uids.ToHashSet(StringComparer.Ordinal), null);

    private static DateTimeOffset At(DateOnly day, int hour, int minute = 0) =>
        new(day.Year, day.Month, day.Day, hour, minute, 0, Berlin);

    private static WorkEntryDto Work(DateOnly day, int startHour, int endHour, int endMinute = 0, int breakMinutes = 0)
    {
        var id = FirestoreMappings.DayString(day);
        var breaks = breakMinutes == 0
            ? Array.Empty<BreakDto>()
            : [new BreakDto { Id = "b", Start = At(day, 12), End = At(day, 12).AddMinutes(breakMinutes) }];
        return new WorkEntryDto
        {
            Id = id,
            Date = new DateTimeOffset(day.Year, day.Month, day.Day, 0, 0, 0, TimeSpan.Zero),
            WorkStart = At(day, startHour),
            WorkEnd = At(day, endHour, endMinute),
            Breaks = breaks,
        };
    }

    private static WorkEntryDto Open(DateOnly day, int startHour) => Work(day, startHour, 0) with { WorkEnd = null };

    private OvertimeLedgerDocument SeedLedger(DateOnly start, int startMinutes, string? profileId = null)
    {
        var doc = new OvertimeLedgerDocument
        {
            StartDate = FirestoreMappings.DayString(start),
            StartMinutes = startMinutes,
            ActivatedAt = Timestamp.FromDateTimeOffset(At(start, 7)),
            Source = "tester",
            TargetHistory = FirestoreMappings.ToDocument([new TargetPeriod(start, 40, [1, 2, 3, 4, 5])]),
        };
        _store.Ledgers[K(profileId)] = doc;
        return doc;
    }

    // ── Ohne Steuerdokument: alles wie vor #536 ─────────────────────────────

    [Fact]
    public async Task WithoutServerConfig_BalanceIsLegacy_AndNothingIsWritten()
    {
        var lastUpdated = At(Today, 17);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 125, LastUpdated = lastUpdated };

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal("legacy", balance.Mode);
        Assert.Equal("2026-12-09", balance.Date);
        Assert.Equal(125 * Min, balance.BalanceMs);
        Assert.Equal(0, balance.ReferenceDayMs);
        Assert.Null(balance.StartDate);
        Assert.Null(balance.StartBalanceMs);
        Assert.Equal(0, balance.CorrectionsMs);
        Assert.Empty(balance.OpenEntryDates);
        Assert.Empty(balance.Months);
        Assert.Equal(lastUpdated, balance.LastUpdated);
        Assert.Equal(0, _store.CreateAttempts);
        Assert.Empty(_store.Ledgers);
    }

    [Fact]
    public async Task WithoutServerConfig_OldGetAndPut_BehaveAsBefore()
    {
        _store.Legacy[K("p2")] = new OvertimeDto { Minutes = 10, LastUpdated = At(Today, 8) };

        Assert.Equal(10, (await Service.GetOvertimeAsync(Uid, "p2", default)).Minutes);
        var saved = await Service.SaveOvertimeAsync(Uid, "p2", -30, keepLastUpdated: true, default);

        Assert.Equal((-30, true), Assert.Single(_store.LegacySaves));
        Assert.Equal(-30, saved.Minutes);
        Assert.Equal(At(Today, 8), saved.LastUpdated);
        Assert.Equal(0, _config.Reads);
    }

    [Fact]
    public async Task WithoutServerConfig_SettingsWritesCarryNoHistory()
    {
        await Service.SaveSettingsAsync(Uid, null, new SettingsDto { WeeklyTargetHours = 30 }, default);
        await Service.PatchSettingsAsync(Uid, null, new SettingsPatchDto { WeeklyTargetHours = 20 }, default);

        Assert.Null(Assert.Single(_store.SettingsSaves).History);
        Assert.Null(Assert.Single(_store.SettingsPatches).History);
        Assert.Empty(_store.Ledgers);
    }

    [Fact]
    public async Task PatchWithoutTargetFields_DoesNotReadLedger()
    {
        SeedLedger(Today, 0);

        await Service.PatchSettingsAsync(Uid, null, new SettingsPatchDto { NotifyBreaks = true }, default);

        Assert.Equal(0, _store.LedgerReads);
        Assert.Null(Assert.Single(_store.SettingsPatches).History);
    }

    // ── Berechtigung (Plan 0.1) ─────────────────────────────────────────────

    [Fact]
    public async Task EnabledButNotTester_StaysLegacy()
    {
        _config.Config = Testers("someone-else");

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal("legacy", balance.Mode);
        Assert.Empty(_store.Ledgers);
    }

    [Fact]
    public async Task TesterButDisabled_StaysLegacy()
    {
        _config.Config = new OvertimeLedgerConfig(false, new HashSet<string> { Uid }, null);

        Assert.Equal("legacy", (await Service.GetBalanceAsync(Uid, null, Today, Zone, default)).Mode);
        Assert.Empty(_store.Ledgers);
    }

    [Theory]
    [InlineData(10, "legacy")]
    [InlineData(9, "ledger")]
    [InlineData(1, "ledger")]
    public async Task ActiveFrom_UsesClientReferenceDay(int activeFromDay, string expectedMode)
    {
        _config.Config = new OvertimeLedgerConfig(true, new HashSet<string>(), new DateOnly(2026, 12, activeFromDay));

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal(expectedMode, balance.Mode);
        if (expectedMode == "ledger") Assert.Equal("rollout", _store.Ledgers[K()].Source);
    }

    // ── Umstellung (Plan 2.4) ──────────────────────────────────────────────

    [Fact]
    public async Task Tester_IsActivated_WithLegacyBalanceAsStart()
    {
        _config.Config = Testers(Uid);
        var lastUpdated = At(Today.AddDays(-1), 18);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 754, LastUpdated = lastUpdated };
        _store.Settings[K()] = new SettingsDto { WeeklyTargetHours = 32, Workdays = [4, 1, 2, 3] };

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal("ledger", balance.Mode);
        Assert.Equal(754 * Min, balance.BalanceMs);
        Assert.Equal("2026-12-09", balance.StartDate);
        Assert.Equal(754 * Min, balance.StartBalanceMs);
        Assert.Null(balance.LastUpdated);
        var month = Assert.Single(balance.Months);
        Assert.Equal("2026-12", month.Month);

        var ledger = _store.Ledgers[K()];
        Assert.Equal(1, ledger.Version);
        Assert.Equal("2026-12-09", ledger.StartDate);
        Assert.Equal(754, ledger.StartMinutes);
        Assert.Equal(754, ledger.LegacyMinutes);
        Assert.Equal(Timestamp.FromDateTimeOffset(lastUpdated), ledger.LegacyLastUpdated);
        Assert.Equal(0, ledger.StartAdjustmentMinutes);
        Assert.Equal("tester", ledger.Source);
        Assert.Equal(Timestamp.FromDateTimeOffset(_time.Now), ledger.ActivatedAt);
        Assert.Empty(ledger.Corrections);
        var period = Assert.Single(ledger.TargetHistory);
        Assert.Equal("2026-12-09", period.From);
        Assert.Equal(32, period.WeeklyTargetHours);
        Assert.Equal([1, 2, 3, 4], period.Workdays);
    }

    [Fact]
    public async Task Activation_WithoutLegacyDocument_StartsAtZero()
    {
        _config.Config = Testers(Uid);

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal(0, balance.BalanceMs);
        Assert.Equal(0, _store.Ledgers[K()].StartMinutes);
        Assert.Null(_store.Ledgers[K()].LegacyLastUpdated);
    }

    [Fact]
    public async Task Activation_TodayAlreadyInLegacyBalance_NumberDoesNotChange()
    {
        // 08:00–17:30 mit 30 min Pause = 9 h netto, Soll 8 h → +60 min; alter Saldo um 17:45 gespeichert (enthält heute).
        _config.Config = Testers(Uid);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 100, LastUpdated = At(Today, 17, 45) };
        _store.Entries[K()] = [Work(Today, 8, 17, 30, breakMinutes: 30)];

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal(100 * Min, balance.BalanceMs);
        Assert.Equal(60 * Min, balance.ReferenceDayMs);
        Assert.Equal(40 * Min, balance.StartBalanceMs);
        Assert.Equal(40, _store.Ledgers[K()].StartMinutes);
        Assert.Equal(-60, _store.Ledgers[K()].StartAdjustmentMinutes);
    }

    [Fact]
    public async Task Activation_TodayNotYetInLegacyBalance_TodayCountsOnTop()
    {
        _config.Config = Testers(Uid);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 100, LastUpdated = At(Today.AddDays(-1), 18) };
        _store.Entries[K()] = [Work(Today, 8, 17, 30, breakMinutes: 30)];

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal(100, _store.Ledgers[K()].StartMinutes);
        Assert.Equal(160 * Min, balance.BalanceMs);
    }

    [Fact]
    public async Task Activation_UsesClientTimeZoneForLastUpdated()
    {
        // lastUpdated 09.12. 23:30 UTC liegt in Berlin schon auf dem 10.12., in Los Angeles auf dem 09.12.
        _config.Config = Testers(Uid);
        var lastUpdated = new DateTimeOffset(2026, 12, 9, 23, 30, 0, TimeSpan.Zero);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 100, LastUpdated = lastUpdated };
        _store.Entries[K()] = [Work(Today, 8, 17, 30, breakMinutes: 30)];
        var la = TimeZoneInfo.FindSystemTimeZoneById("America/Los_Angeles");

        await Service.GetBalanceAsync(Uid, null, Today, la, default);

        Assert.Equal(40, _store.Ledgers[K()].StartMinutes);
    }

    [Fact]
    public async Task ParallelActivation_LoserUsesWinnerLedger()
    {
        _config.Config = Testers(Uid);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 100 };
        var winner = new OvertimeLedgerDocument
        {
            StartDate = "2026-12-09",
            StartMinutes = 77,
            ActivatedAt = Timestamp.FromDateTimeOffset(At(Today, 9)),
            Source = "tester",
        };
        _store.BeforeCreate = key => _store.Ledgers[key] = winner;

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal(1, _store.CreateAttempts);
        Assert.Same(winner, _store.Ledgers[K()]);
        Assert.Equal(77 * Min, balance.BalanceMs);
    }

    [Fact]
    public async Task ActivatedProfile_IsNotActivatedAgain_EvenIfConfigIsGone()
    {
        SeedLedger(Today.AddDays(-2), 50);
        _config.Config = OvertimeLedgerConfig.Disabled;

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal("ledger", balance.Mode);
        Assert.Equal(0, _store.CreateAttempts);
        Assert.Equal(0, _config.Reads);
    }

    [Fact]
    public async Task Activation_IsPerProfile()
    {
        _config.Config = Testers(Uid);
        SeedLedger(Today, 10, "p2");
        _store.Legacy[K()] = new OvertimeDto { Minutes = 5 };

        var root = await Service.GetBalanceAsync(Uid, ProfileScope.DefaultProfileId, Today, Zone, default);

        Assert.Equal("ledger", root.Mode);
        Assert.Equal(5, _store.Ledgers[K()].StartMinutes);
        Assert.Equal(10, _store.Ledgers[K("p2")].StartMinutes);
    }

    // ── Rechnung nach der Umstellung ───────────────────────────────────────

    [Fact]
    public async Task Ledger_RecalculatesFromEntries_OpenEntriesDoNotCount()
    {
        var start = new DateOnly(2026, 11, 30); // Montag
        SeedLedger(start, 30);
        _store.Entries[K()] =
        [
            Work(start.AddDays(-1), 8, 20),       // vor dem Stichtag: zählt nicht
            Work(start, 8, 17),                   // +60 min
            Work(new DateOnly(2026, 12, 1), 8, 15), // −60 min
            Open(new DateOnly(2026, 12, 2), 8),   // offen: zählt nicht
            Work(Today, 8, 18),                   // +120 min
        ];

        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        Assert.Equal((30 + 60 - 60 + 120) * Min, balance.BalanceMs);
        Assert.Equal(120 * Min, balance.ReferenceDayMs);
        Assert.Equal(["2026-12-02"], balance.OpenEntryDates);
        Assert.Equal(["2026-11", "2026-12"], balance.Months.Select(m => m.Month));
        Assert.Equal((30 + 60) * Min, balance.Months[0].EndBalanceMs);
    }

    [Fact]
    public async Task Ledger_ReferenceDayBeforeStart_ReturnsStartBalance()
    {
        SeedLedger(Today, 42);

        var balance = await Service.GetBalanceAsync(Uid, null, Today.AddDays(-5), Zone, default);

        Assert.Equal(42 * Min, balance.BalanceMs);
        Assert.Empty(balance.Months);
    }

    // ── Alte Endpunkte nach der Umstellung (Entscheidung 4, F9) ────────────

    [Fact]
    public async Task OldGet_AfterActivation_ReturnsRecalculatedBalance_LastUpdatedIsLatestWorkEnd()
    {
        var start = new DateOnly(2026, 12, 7);
        SeedLedger(start, 10);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 999, LastUpdated = At(Today, 19) };
        _store.Entries[K()] = [Work(start, 8, 17), Work(Today, 8, 16, 30), Open(Today.AddDays(1), 8)];

        var overtime = await Service.GetOvertimeAsync(Uid, null, default);

        Assert.Equal(10 + 60 + 30, overtime.Minutes);
        Assert.Equal(At(Today, 16, 30), overtime.LastUpdated);
    }

    [Fact]
    public async Task OldGet_AfterActivation_WithoutCountedWork_LastUpdatedIsActivatedAt()
    {
        var doc = SeedLedger(Today, -15);
        _store.Entries[K()] = [Open(Today, 8)];

        var overtime = await Service.GetOvertimeAsync(Uid, null, default);

        Assert.Equal(-15, overtime.Minutes);
        Assert.Equal(doc.ActivatedAt.ToDateTimeOffset(), overtime.LastUpdated);
    }

    [Fact]
    public async Task OldGet_UsesTodayInBerlin()
    {
        // 09.12. 23:30 UTC = 10.12. 00:30 in Berlin: der Eintrag vom 10.12. zählt schon.
        _time.Now = new DateTimeOffset(2026, 12, 9, 23, 30, 0, TimeSpan.Zero);
        SeedLedger(Today, 0);
        var tomorrow = Today.AddDays(1);
        _store.Entries[K()] = [Work(tomorrow, 0, 0) with { WorkStart = At(tomorrow, 0), WorkEnd = At(tomorrow, 0).AddMinutes(20) }];

        var overtime = await Service.GetOvertimeAsync(Uid, null, default);

        Assert.Equal(20 - 8 * 60, overtime.Minutes);
    }

    [Fact]
    public async Task OldPut_AfterActivation_WritesNothing_AndReturnsRecalculatedBalance()
    {
        SeedLedger(Today, 25);
        _store.Legacy[K()] = new OvertimeDto { Minutes = 500, LastUpdated = At(Today, 6) };

        var result = await Service.SaveOvertimeAsync(Uid, null, 9999, keepLastUpdated: false, default);

        Assert.Empty(_store.LegacySaves);
        Assert.Equal(500, _store.Legacy[K()].Minutes);
        Assert.Equal(25, result.Minutes);
    }

    // ── Soll-Historie (Plan 1.5, F3) ────────────────────────────────────────

    [Fact]
    public async Task Put_ChangedTarget_AppendsHistoryFromTodayInBerlin()
    {
        SeedLedger(new DateOnly(2026, 12, 1), 0);

        await Service.SaveSettingsAsync(Uid, null, new SettingsDto { WeeklyTargetHours = 30, Workdays = [1, 2, 3] }, default);

        var history = Assert.Single(_store.SettingsSaves).History!;
        Assert.Equal([new DateOnly(2026, 12, 1), Today], history.Select(p => p.From));
        Assert.Equal(30, history[1].WeeklyTargetHours);
        Assert.Equal(2, _store.Ledgers[K()].TargetHistory.Count);
    }

    [Fact]
    public async Task Put_UnchangedTarget_WritesNoHistory()
    {
        SeedLedger(new DateOnly(2026, 12, 1), 0);

        await Service.SaveSettingsAsync(Uid, null, new SettingsDto { NotifyBreaks = true }, default);

        Assert.Null(Assert.Single(_store.SettingsSaves).History);
    }

    [Fact]
    public async Task Patch_UsesEffectiveDate_AndStoredValueForMissingField()
    {
        SeedLedger(new DateOnly(2026, 12, 1), 0, "p2");
        _store.Settings[K("p2")] = new SettingsDto { WeeklyTargetHours = 40, Workdays = [1, 2, 3, 4, 5] };

        await Service.PatchSettingsAsync(
            Uid, "p2", new SettingsPatchDto { Workdays = [1, 2, 3, 4], EffectiveDate = "2026-12-05" }, default);

        var history = Assert.Single(_store.SettingsPatches).History!;
        Assert.Equal(new DateOnly(2026, 12, 5), history[^1].From);
        Assert.Equal(40, history[^1].WeeklyTargetHours);
        Assert.Equal([1, 2, 3, 4], history[^1].Workdays);
    }

    [Fact]
    public async Task Patch_WithoutEffectiveDate_UsesTodayInBerlin()
    {
        SeedLedger(new DateOnly(2026, 12, 1), 0);

        await Service.PatchSettingsAsync(Uid, null, new SettingsPatchDto { WeeklyTargetHours = 20 }, default);

        Assert.Equal(Today, Assert.Single(_store.SettingsPatches).History![^1].From);
    }

    [Fact]
    public async Task HistoryChange_AffectsBalanceOnlyFromItsDay()
    {
        var start = new DateOnly(2026, 12, 7); // Montag
        SeedLedger(start, 0);
        _store.Entries[K()] = [Work(start, 8, 16), Work(Today, 8, 16)]; // je 8 h

        await Service.PatchSettingsAsync(
            Uid, null, new SettingsPatchDto { WeeklyTargetHours = 30, EffectiveDate = "2026-12-08" }, default);
        var balance = await Service.GetBalanceAsync(Uid, null, Today, Zone, default);

        // 07.12. Soll 8 h → 0; 09.12. Soll 6 h → +120 min.
        Assert.Equal(120 * Min, balance.BalanceMs);
    }
}

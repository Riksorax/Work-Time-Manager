using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;

namespace WorkTimeManager.Api.Tests;

/// <summary>
/// Gleitzeit-Saldo aus Startwert, Einträgen ab dem Stichtag und Korrekturen (#536, Plan Abschnitt 2.1/2.4).
/// Alle Daten fest (Januar/Februar 2027), keine Abhängigkeit von Datum oder Zeitzone des Testlaufs.
/// </summary>
public class OvertimeBalanceCalculatorTests
{
    private const long Minute = 60_000L;
    private const long Hour = 60 * Minute;

    /// <summary>40 h Mo–Fr: Tagessoll 8 h.</summary>
    private static readonly SettingsDto Settings = new() { WeeklyTargetHours = 40, Workdays = new[] { 1, 2, 3, 4, 5 } };

    // Mi 20.01.2027 ist ein Vertrags-Arbeitstag, Sa 23.01.2027 nicht.
    private static readonly DateOnly Start = new(2027, 1, 20);

    private static DateOnly D(string key) => DateOnly.ParseExact(key, "yyyy-MM-dd");

    private static DateTimeOffset At(string key, int hour, int minute = 0, int second = 0)
    {
        var d = D(key);
        return new DateTimeOffset(d.Year, d.Month, d.Day, hour, minute, second, TimeSpan.Zero);
    }

    private static WorkEntryDto Work(
        string id, int startHour, int endHour, int breakMinutes = 0, int? manual = null, int endMinute = 0, int endSecond = 0)
    {
        var start = At(id, startHour);
        var breaks = breakMinutes > 0
            ? new[] { new BreakDto { Id = "b", Name = "Pause", Start = start.AddHours(1), End = start.AddHours(1).AddMinutes(breakMinutes) } }
            : Array.Empty<BreakDto>();
        return new WorkEntryDto
        {
            Id = id,
            Date = At(id, 0),
            WorkStart = start,
            WorkEnd = At(id, endHour, endMinute, endSecond),
            Type = "work",
            ManualOvertimeMinutes = manual,
            Breaks = breaks,
        };
    }

    private static WorkEntryDto Open(string id, int startHour, int closedBreakMinutes = 0, int? manual = null) =>
        Work(id, startHour, startHour, closedBreakMinutes, manual) with { WorkEnd = null };

    private static WorkEntryDto Absence(string id, string type, int? manual = null) => new()
    {
        Id = id,
        Date = At(id, 0),
        Type = type,
        ManualOvertimeMinutes = manual,
    };

    private static OvertimeLedger Ledger(
        long startMs = 0, DateOnly? start = null, OvertimeCorrection[]? corrections = null, TargetPeriod[]? history = null) =>
        new(start ?? Start, startMs, corrections ?? Array.Empty<OvertimeCorrection>(), history ?? Array.Empty<TargetPeriod>());

    private static OvertimeBalanceResult Calc(IReadOnlyList<WorkEntryDto> entries, OvertimeLedger ledger, string reference) =>
        OvertimeBalanceCalculator.Calculate(entries, ledger, D(reference), Settings);

    // ─── 2.1 Grundformel ────────────────────────────────────────────────────

    [Fact]
    public void NoEntries_BalanceIsStartValue_AndMonthsAreListed()
    {
        var r = Calc(Array.Empty<WorkEntryDto>(), Ledger(-120 * Minute), "2027-02-10");

        Assert.Equal(-120 * Minute, r.BalanceMs);
        Assert.Equal(-120 * Minute, r.StartBalanceMs);
        Assert.Equal(Start, r.StartDate);
        Assert.Equal(D("2027-02-10"), r.Date);
        Assert.Equal(0, r.ReferenceDayMs);
        Assert.Equal(0, r.CorrectionsMs);
        Assert.Empty(r.OpenEntryDates);
        Assert.Null(r.LastCountedWorkEnd);
        Assert.Equal(
            new[]
            {
                new OvertimeBalanceMonth("2027-01", 0, 0, -120 * Minute),
                new OvertimeBalanceMonth("2027-02", 0, 0, -120 * Minute),
            },
            r.Months);
    }

    [Fact]
    public void ClosedWork_CountsNetMinusTargetPlusManual()
    {
        // 08–17 = 9 h brutto, 30 min Pause, Soll 8 h, +15 min manuell → +45 min.
        var r = Calc(new[] { Work("2027-01-20", 8, 17, breakMinutes: 30, manual: 15) }, Ledger(60 * Minute), "2027-01-20");

        Assert.Equal(45 * Minute, r.ReferenceDayMs);
        Assert.Equal(105 * Minute, r.BalanceMs);
        Assert.Equal(At("2027-01-20", 17), r.LastCountedWorkEnd);
    }

    [Fact]
    public void EntriesBeforeStartDate_AndAfterReferenceDate_DoNotCount()
    {
        var entries = new[]
        {
            Work("2027-01-19", 8, 18), // vor dem Stichtag (+2 h)
            Work("2027-01-20", 8, 17), // +1 h
            Work("2027-01-22", 8, 19), // nach dem Bezugstag (+3 h)
        };

        var r = Calc(entries, Ledger(), "2027-01-21");

        Assert.Equal(1 * Hour, r.BalanceMs);
        Assert.Equal(0, r.ReferenceDayMs);
        Assert.Equal(At("2027-01-20", 17), r.LastCountedWorkEnd);
    }

    [Fact]
    public void WorkOnNonWorkday_HasNoTarget()
    {
        var r = Calc(new[] { Work("2027-01-23", 9, 11) }, Ledger(), "2027-01-23");

        Assert.Equal(2 * Hour, r.ReferenceDayMs);
        Assert.Equal(2 * Hour, r.BalanceMs);
    }

    [Fact]
    public void NetPerDay_IsNotCappedAtZero()
    {
        // 1 h Arbeit, 90 min abgeschlossene Pause: netto −30 min, Soll 8 h → −8,5 h (wie SumPeriod).
        var r = Calc(new[] { Work("2027-01-20", 8, 9, breakMinutes: 90) }, Ledger(), "2027-01-20");

        Assert.Equal(-510 * Minute, r.ReferenceDayMs);
    }

    [Fact]
    public void DayComesFromId_NotFromDateInstant()
    {
        // date liegt (z. B. nach einer fehlerhaften Lesegrenze) auf dem Vortag; der Tag kommt aus der id.
        var entry = Work("2027-01-20", 8, 17) with { Date = At("2027-01-19", 23) };

        var r = Calc(new[] { entry }, Ledger(), "2027-01-20");

        Assert.Equal(1 * Hour, r.BalanceMs);
        Assert.Equal(1 * Hour, r.ReferenceDayMs);
    }

    // ─── Entscheidung 6: offene Einträge, Abwesenheiten ──────────────────────

    [Fact]
    public void OpenEntry_IsIgnoredCompletely_AndListed()
    {
        // Offen mit abgeschlossener Pause und manuellen Überstunden: zählt weder Ist noch Soll noch manuell.
        var entries = new[] { Work("2027-01-20", 8, 17), Open("2027-01-21", 8, closedBreakMinutes: 30, manual: 20) };

        var r = Calc(entries, Ledger(), "2027-01-21");

        Assert.Equal(1 * Hour, r.BalanceMs);
        Assert.Equal(0, r.ReferenceDayMs);
        Assert.Equal(new[] { D("2027-01-21") }, r.OpenEntryDates);
        Assert.Equal(At("2027-01-20", 17), r.LastCountedWorkEnd);
    }

    [Fact]
    public void OpenEntryDates_OnlyBetweenStartAndReference_Ascending()
    {
        var entries = new[]
        {
            Open("2027-01-19", 8), // vor dem Stichtag
            Open("2027-01-25", 8),
            Open("2027-01-21", 8),
            Open("2027-01-28", 8), // nach dem Bezugstag
        };

        var r = Calc(entries, Ledger(), "2027-01-26");

        Assert.Equal(new[] { D("2027-01-21"), D("2027-01-25") }, r.OpenEntryDates);
        Assert.Equal(0, r.BalanceMs);
    }

    [Fact]
    public void WorkEntryWithoutStart_DoesNotCount_AndIsNotOpen()
    {
        var empty = new WorkEntryDto { Id = "2027-01-20", Date = At("2027-01-20", 0), Type = "work", ManualOvertimeMinutes = 30 };

        var r = Calc(new[] { empty }, Ledger(), "2027-01-20");

        Assert.Equal(0, r.BalanceMs);
        Assert.Empty(r.OpenEntryDates);
    }

    [Theory]
    [InlineData("vacation", "2027-01-20")]
    [InlineData("sick", "2027-01-20")]
    [InlineData("holiday", "2027-01-20")]
    [InlineData("vacation", "2027-01-23")] // freier Tag (#535): zählt ebenfalls mit Tagessoll
    public void Absence_IsNeutral_ButManualOvertimeCounts(string type, string day)
    {
        var r = Calc(new[] { Absence(day, type, manual: 45) }, Ledger(), day);

        Assert.Equal(45 * Minute, r.ReferenceDayMs);
        Assert.Equal(45 * Minute, r.BalanceMs);
        Assert.Null(r.LastCountedWorkEnd);
    }

    [Fact]
    public void TwoAbsencesOnSameDay_CountOnce_ManualOfEachCounts()
    {
        var entries = new[] { Absence("2027-01-20", "vacation", manual: 10), Absence("2027-01-20", "sick", manual: 5) };

        var r = Calc(entries, Ledger(), "2027-01-20");

        Assert.Equal(15 * Minute, r.ReferenceDayMs);
    }

    [Fact]
    public void AbsenceAndClosedWorkOnSameDay_TargetCountsOnce()
    {
        // Abwesenheit bringt Tagessoll als geleistet und als Soll; die Arbeit kommt netto dazu.
        var entries = new[] { Absence("2027-01-23", "holiday"), Work("2027-01-23", 9, 11) };

        var r = Calc(entries, Ledger(), "2027-01-23");

        Assert.Equal(2 * Hour, r.ReferenceDayMs);
    }

    [Fact]
    public void NoWorkdays_TargetIsZero()
    {
        var none = new SettingsDto { WeeklyTargetHours = 40, Workdays = Array.Empty<int>() };
        var entries = new[] { Work("2027-01-20", 8, 10), Absence("2027-01-21", "vacation") };

        var r = OvertimeBalanceCalculator.Calculate(entries, Ledger(), D("2027-01-21"), none);

        Assert.Equal(2 * Hour, r.BalanceMs);
    }

    // ─── Korrekturen ─────────────────────────────────────────────────────────

    [Fact]
    public void Corrections_CountFromStartDateToReferenceDate_InclusiveBothEnds()
    {
        var corrections = new[]
        {
            new OvertimeCorrection("vor", D("2027-01-19"), 1000 * Minute),
            new OvertimeCorrection("stichtag", D("2027-01-20"), 30 * Minute),
            new OvertimeCorrection("bezug", D("2027-02-03"), -90 * Minute, "Abgleich"),
            new OvertimeCorrection("danach", D("2027-02-04"), 500 * Minute),
        };

        var r = Calc(Array.Empty<WorkEntryDto>(), Ledger(10 * Minute, corrections: corrections), "2027-02-03");

        Assert.Equal(-60 * Minute, r.CorrectionsMs);
        Assert.Equal(-50 * Minute, r.BalanceMs);
        Assert.Equal(0, r.ReferenceDayMs); // Korrekturen gehören nicht zum Tagesanteil
        Assert.Equal(
            new[]
            {
                new OvertimeBalanceMonth("2027-01", 0, 30 * Minute, 40 * Minute),
                new OvertimeBalanceMonth("2027-02", 0, -90 * Minute, -50 * Minute),
            },
            r.Months);
    }

    // ─── Verlauf je Monat ────────────────────────────────────────────────────

    [Fact]
    public void Months_RunAcrossYearChange_WithEmptyMonthsInBetween()
    {
        var start = new DateOnly(2026, 11, 30);
        var entries = new[]
        {
            Work("2026-11-30", 8, 17),                 // Mo +1 h
            Work("2027-01-04", 8, 15),                 // Mo −1 h
            Absence("2027-01-05", "sick", manual: 30), // +30 min
        };

        var r = Calc(entries, Ledger(5 * Minute, start: start), "2027-01-05");

        Assert.Equal(
            new[]
            {
                new OvertimeBalanceMonth("2026-11", 60 * Minute, 0, 65 * Minute),
                new OvertimeBalanceMonth("2026-12", 0, 0, 65 * Minute),
                new OvertimeBalanceMonth("2027-01", -30 * Minute, 0, 35 * Minute),
            },
            r.Months);
        Assert.Equal(35 * Minute, r.BalanceMs);
        Assert.Equal(30 * Minute, r.ReferenceDayMs);
    }

    [Fact]
    public void ReferenceDateBeforeStartDate_ReturnsStartValueOnly()
    {
        var entries = new[] { Work("2027-01-18", 8, 17), Open("2027-01-19", 8) };
        var corrections = new[] { new OvertimeCorrection("k", D("2027-01-20"), 30 * Minute) };

        var r = Calc(entries, Ledger(15 * Minute, corrections: corrections), "2027-01-19");

        Assert.Equal(15 * Minute, r.BalanceMs);
        Assert.Equal(0, r.ReferenceDayMs);
        Assert.Equal(0, r.CorrectionsMs);
        Assert.Empty(r.Months);
        Assert.Empty(r.OpenEntryDates);
    }

    // ─── Soll-Historie (1.5, F3) ─────────────────────────────────────────────

    [Fact]
    public void TargetHistory_EachDayUsesThePeriodValidOnThatDay()
    {
        var history = new[]
        {
            new TargetPeriod(D("2027-01-25"), 30, new[] { 1, 2, 3, 4, 5 }), // ab Mo 25.01.: 6 h
            new TargetPeriod(Start, 40, new[] { 1, 2, 3, 4, 5 }),           // ab Stichtag: 8 h (unsortiert übergeben)
        };
        var entries = new[]
        {
            Work("2027-01-22", 8, 16), // Fr, 8 h gegen 8 h → 0
            Work("2027-01-25", 8, 16), // Mo, 8 h gegen 6 h → +2 h
        };

        var r = Calc(entries, Ledger(history: history), "2027-01-25");

        Assert.Equal(2 * Hour, r.BalanceMs);
        Assert.Equal(2 * Hour, r.ReferenceDayMs);
    }

    [Fact]
    public void TargetHistory_ChangesWorkdays_FromChangeDay()
    {
        // Ab Sa 23.01. ist der Samstag Arbeitstag (40 h an 6 Tagen = 400 min).
        var history = new[]
        {
            new TargetPeriod(Start, 40, new[] { 1, 2, 3, 4, 5 }),
            new TargetPeriod(D("2027-01-23"), 40, new[] { 1, 2, 3, 4, 5, 6 }),
        };
        var entries = new[]
        {
            Work("2027-01-23", 8, 16), // Sa jetzt Arbeitstag: 480 − 400 = +80 min
        };

        var r = Calc(entries, Ledger(history: history), "2027-01-23");

        Assert.Equal(80 * Minute, r.BalanceMs);
    }

    [Fact]
    public void EmptyTargetHistory_UsesCurrentSettings()
    {
        var r = Calc(new[] { Work("2027-01-20", 8, 15) }, Ledger(), "2027-01-20");

        Assert.Equal(-1 * Hour, r.BalanceMs);
    }

    [Fact]
    public void SettingsAt_BeforeFirstPeriod_UsesEarliestPeriod()
    {
        var history = new[] { new TargetPeriod(D("2027-02-01"), 20, new[] { 1, 2, 3, 4, 5 }) };

        var s = OvertimeBalanceCalculator.SettingsAt(history, D("2027-01-20"), Settings);

        Assert.Equal(20, s.WeeklyTargetHours);
    }

    // ─── 2.4 Startwert bei der Umstellung ───────────────────────────────────

    private static readonly TimeZoneInfo Berlin = TimeZoneInfo.FindSystemTimeZoneById("Europe/Berlin");
    private static readonly TimeZoneInfo LosAngeles = TimeZoneInfo.FindSystemTimeZoneById("America/Los_Angeles");

    [Fact]
    public void Activation_DayAlreadyInLegacyBalance_SubtractsDayOvertime_SoBalanceStaysTheSame()
    {
        // D abgeschlossen (+1 h), lastUpdated danach am selben Tag → im alten Saldo schon enthalten.
        var entries = new[] { Work("2027-01-20", 8, 17) };

        var a = OvertimeBalanceCalculator.Activate(entries, 754, At("2027-01-20", 17, 5), Start, Berlin, Settings);

        Assert.Equal(new OvertimeActivation(Start, 694, -60, true), a);
        var r = Calc(entries, Ledger(a.StartMinutes * Minute), "2027-01-20");
        Assert.Equal(754 * Minute, r.BalanceMs);
    }

    [Fact]
    public void Activation_LastUpdatedBeforeWorkEnd_KeepsLegacyValue()
    {
        var entries = new[] { Work("2027-01-20", 8, 17) };

        var a = OvertimeBalanceCalculator.Activate(entries, 754, At("2027-01-20", 12), Start, Berlin, Settings);

        Assert.Equal(new OvertimeActivation(Start, 754, 0, false), a);
    }

    [Fact]
    public void Activation_LastUpdatedOnOtherDay_KeepsLegacyValue()
    {
        // workEnd ≤ L, aber L liegt in der Zone auf dem Folgetag.
        var entries = new[] { Work("2027-01-20", 8, 17) };

        var a = OvertimeBalanceCalculator.Activate(entries, 754, At("2027-01-21", 9), Start, Berlin, Settings);

        Assert.False(a.ReferenceDayIncluded);
        Assert.Equal(754, a.StartMinutes);
    }

    [Fact]
    public void Activation_UsesTimeZoneForDayOfLastUpdated()
    {
        // L = 20.01. 23:30 UTC: in Berlin 21.01. 00:30, in Los Angeles 20.01. 15:30.
        var entries = new[] { Work("2027-01-20", 8, 17) };
        var l = At("2027-01-20", 23, 30);

        var berlin = OvertimeBalanceCalculator.Activate(entries, 100, l, Start, Berlin, Settings);
        // Stichtag 21.01. in Berlin: kein Eintrag an diesem Tag.
        var berlinNext = OvertimeBalanceCalculator.Activate(entries, 100, l, D("2027-01-21"), Berlin, Settings);
        var la = OvertimeBalanceCalculator.Activate(entries, 100, l, Start, LosAngeles, Settings);

        Assert.False(berlin.ReferenceDayIncluded);
        Assert.False(berlinNext.ReferenceDayIncluded);
        Assert.True(la.ReferenceDayIncluded);
        Assert.Equal(40, la.StartMinutes);
    }

    [Fact]
    public void Activation_OpenEntryOrAbsenceOnly_KeepsLegacyValue()
    {
        var open = OvertimeBalanceCalculator.Activate(
            new[] { Open("2027-01-20", 8) }, 754, At("2027-01-20", 20), Start, Berlin, Settings);
        var absence = OvertimeBalanceCalculator.Activate(
            new[] { Absence("2027-01-20", "vacation", manual: 30) }, 754, At("2027-01-20", 20), Start, Berlin, Settings);

        Assert.Equal(new OvertimeActivation(Start, 754, 0, false), open);
        Assert.Equal(new OvertimeActivation(Start, 754, 0, false), absence);
    }

    [Fact]
    public void Activation_WithoutLegacyDocument_StartsAtZero()
    {
        var a = OvertimeBalanceCalculator.Activate(
            new[] { Work("2027-01-20", 8, 17) }, null, null, Start, Berlin, Settings);

        Assert.Equal(new OvertimeActivation(Start, 0, 0, false), a);
    }

    [Fact]
    public void Activation_RoundsNonMinuteDayOvertimeAwayFromZero()
    {
        // Ende 17:00:30 → Tag +60,5 min; 100 − 60,5 = 39,5 → 40 (kaufmännisch).
        var entries = new[] { Work("2027-01-20", 8, 17, endSecond: 30) };

        var a = OvertimeBalanceCalculator.Activate(entries, 100, At("2027-01-20", 18), Start, Berlin, Settings);

        Assert.Equal(new OvertimeActivation(Start, 40, -60, true), a);
    }
}

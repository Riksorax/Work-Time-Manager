using System.Globalization;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;

namespace WorkTimeManager.Api.Tests;

public class ReportCalculatorTests
{
    private static readonly SettingsDto Settings = new() { WeeklyTargetHours = 40, Workdays = new[] { 1, 2, 3, 4, 5 } };
    private const long EightHoursMs = 8 * 3_600_000L;

    private static WorkEntryDto WorkDay(int day, int startHour, int endHour, int breakMinutes = 0)
    {
        var date = new DateTimeOffset(2026, 6, day, 0, 0, 0, TimeSpan.Zero);
        var start = new DateTimeOffset(2026, 6, day, startHour, 0, 0, TimeSpan.Zero);
        var end = new DateTimeOffset(2026, 6, day, endHour, 0, 0, TimeSpan.Zero);
        var breaks = breakMinutes > 0
            ? new[] { new BreakDto { Id = "b", Start = start.AddHours(3), End = start.AddHours(3).AddMinutes(breakMinutes) } }
            : Array.Empty<BreakDto>();
        return new WorkEntryDto
        {
            Id = $"2026-06-{day:D2}",
            Date = date,
            WorkStart = start,
            WorkEnd = end,
            Type = "work",
            Breaks = breaks,
        };
    }

    [Fact]
    public void IsoWeekNumber_MatchesFrameworkAcrossYear()
    {
        // Gegen die ISO-8601-Referenzimplementierung des .NET-Frameworks validieren.
        for (var d = new DateOnly(2024, 1, 1); d < new DateOnly(2027, 1, 1); d = d.AddDays(1))
        {
            var expected = ISOWeek.GetWeekOfYear(d.ToDateTime(TimeOnly.MinValue));
            Assert.Equal(expected, ReportCalculator.GetIsoWeekNumber(d));
        }
    }

    [Fact]
    public void DailyStat_UsesNetWork_AgainstDailyTarget()
    {
        // 8h brutto − 30min Pause = 7,5h netto; Soll = 8h
        var entries = new[] { WorkDay(5, 8, 16, breakMinutes: 30) };
        var stat = ReportCalculator.CalculateDailyStat(entries, new DateOnly(2026, 6, 5), Settings);

        Assert.Equal(EightHoursMs, stat.TargetMs);
        Assert.Equal((long)(7.5 * 3_600_000), stat.WorkedMs);
        Assert.Equal((long)(-0.5 * 3_600_000), stat.OvertimeMs);
    }

    [Fact]
    public void DailyStat_NonWorkType_CountsAsTargetMet()
    {
        var vacation = new WorkEntryDto
        {
            Id = "2026-06-05",
            Date = new DateTimeOffset(2026, 6, 5, 0, 0, 0, TimeSpan.Zero),
            Type = "vacation",
        };
        var stat = ReportCalculator.CalculateDailyStat(new[] { vacation }, new DateOnly(2026, 6, 5), Settings);

        Assert.Equal(EightHoursMs, stat.WorkedMs);
        Assert.Equal(0, stat.OvertimeMs);
    }

    [Fact]
    public void WeeklyReport_TracksGrossWorkBreaksAndOvertime()
    {
        var entries = new[] { WorkDay(5, 8, 16, breakMinutes: 30) }; // Fr, 5. Juni 2026
        var report = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 5), Settings);

        Assert.Equal(1, report.WorkDays);
        Assert.Equal(EightHoursMs, report.TotalWorkedMs);
        Assert.Equal(30 * 60_000L, report.TotalBreaksMs);
        Assert.Equal((long)(-0.5 * 3_600_000), report.OvertimeMs); // 7,5h netto − 8h Soll
        Assert.Equal(ISOWeek.GetWeekOfYear(new DateTime(2026, 6, 5)), report.WeekNumber);
    }

    [Fact]
    public void MonthlyReport_TotalOvertimeIsStoredBalance_535()
    {
        // Vor #535: Total = Monat + Saldo (−0,5 h + 1 h). Der Saldo enthält den laufenden Monat schon,
        // deshalb ist das Gesamt jetzt nur der gespeicherte Saldo.
        var entries = new[] { WorkDay(5, 8, 16, breakMinutes: 30) };
        const long stored = 3_600_000L; // +1h Saldo
        var report = ReportCalculator.CalculateMonthlyReport(entries, new DateOnly(2026, 6, 1), Settings, stored);

        Assert.Equal((long)(-0.5 * 3_600_000), report.MonthlyOvertimeMs);
        Assert.Equal(stored, report.TotalOvertimeMs);
        Assert.Equal(1, report.WorkDays);
    }

    [Theory]
    [InlineData(-5_400_000L)]
    [InlineData(0L)]
    [InlineData(7_200_000L)]
    public void MonthlyReport_TotalOvertime_EqualsStoredBalance_IndependentOfMonth_535(long stored)
    {
        var entries = new[] { WorkDay(1, 8, 18), WorkDay(2, 8, 12) }; // +2 h, −4 h
        var report = ReportCalculator.CalculateMonthlyReport(entries, new DateOnly(2026, 6, 1), Settings, stored);

        Assert.Equal(-2 * 3_600_000L, report.MonthlyOvertimeMs);
        Assert.Equal(stored, report.TotalOvertimeMs);
    }

    [Fact]
    public void MonthlyReport_NoEntries_TotalOvertimeIsStoredBalance_535()
    {
        var report = ReportCalculator.CalculateMonthlyReport(
            Array.Empty<WorkEntryDto>(), new DateOnly(2026, 6, 1), Settings, -3_600_000L);

        Assert.Equal(0, report.MonthlyOvertimeMs);
        Assert.Equal(-3_600_000L, report.TotalOvertimeMs);
    }

    // ── Abwesenheit an einem freien Tag (#535) ──────────────────────────────

    private static WorkEntryDto Absence(int day, string type, int? manualMinutes = null) => new()
    {
        Id = $"2026-06-{day:D2}",
        Date = new DateTimeOffset(2026, 6, day, 0, 0, 0, TimeSpan.Zero),
        Type = type,
        ManualOvertimeMinutes = manualMinutes,
    };

    // 2026-06-06 = Samstag, 2026-06-07 = Sonntag (Mo–Fr-Vertrag: freie Tage).
    [Theory]
    [InlineData("vacation")]
    [InlineData("sick")]
    [InlineData("holiday")]
    public void DailyStat_AbsenceOnFreeDay_TargetAndWorkedAreDailyTarget_NoOvertime_535(string type)
    {
        var stat = ReportCalculator.CalculateDailyStat(new[] { Absence(6, type) }, new DateOnly(2026, 6, 6), Settings);

        Assert.Equal(EightHoursMs, stat.TargetMs);
        Assert.Equal(EightHoursMs, stat.WorkedMs);
        Assert.Equal(0, stat.OvertimeMs);
    }

    [Fact]
    public void DailyStat_AbsenceOnFreeDay_ManualOvertimeStillCounts_535()
    {
        var stat = ReportCalculator.CalculateDailyStat(
            new[] { Absence(6, "vacation", manualMinutes: 30) }, new DateOnly(2026, 6, 6), Settings);

        Assert.Equal(EightHoursMs, stat.TargetMs);
        Assert.Equal(EightHoursMs, stat.WorkedMs);
        Assert.Equal(30 * 60_000L, stat.OvertimeMs);
    }

    [Fact]
    public void DailyStat_AbsenceOnContractDay_Unchanged_535()
    {
        var stat = ReportCalculator.CalculateDailyStat(new[] { Absence(5, "sick") }, new DateOnly(2026, 6, 5), Settings);

        Assert.Equal(EightHoursMs, stat.TargetMs);
        Assert.Equal(EightHoursMs, stat.WorkedMs);
        Assert.Equal(0, stat.OvertimeMs);
    }

    [Fact]
    public void DailyStat_WorkOnFreeDay_Unchanged_NoTarget_AllOvertime_535()
    {
        var saturday = WorkDay(6, 8, 12);
        var stat = ReportCalculator.CalculateDailyStat(new[] { saturday }, new DateOnly(2026, 6, 6), Settings);

        Assert.Equal(0, stat.TargetMs);
        Assert.Equal(4 * 3_600_000L, stat.WorkedMs);
        Assert.Equal(4 * 3_600_000L, stat.OvertimeMs);
    }

    [Fact]
    public void DailyStat_FreeDayWithoutEntry_NoTarget_535()
    {
        var stat = ReportCalculator.CalculateDailyStat(Array.Empty<WorkEntryDto>(), new DateOnly(2026, 6, 6), Settings);

        Assert.Equal(0, stat.TargetMs);
        Assert.Equal(0, stat.WorkedMs);
        Assert.Equal(0, stat.OvertimeMs);
    }

    [Fact]
    public void WeeklyReport_AbsenceOnFreeDay_NoOvertime_535()
    {
        // Mo 1.6. Arbeit 8 h, Sa 6.6. Urlaub, So 7.6. Krank.
        var entries = new[] { WorkDay(1, 8, 16), Absence(6, "vacation"), Absence(7, "sick") };
        var report = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 3), Settings);

        Assert.Equal(3 * EightHoursMs, report.TotalWorkedMs);
        Assert.Equal(3, report.WorkDays);
        Assert.Equal(0, report.OvertimeMs); // vor #535: 16 h
    }

    [Fact]
    public void WeeklyReport_WorkOnFreeDay_StillOvertime_535()
    {
        // Sa 6.6. Arbeit 4 h: kein Soll, die 4 h sind Überstunden (unverändert).
        var entries = new[] { WorkDay(1, 8, 16), WorkDay(6, 8, 12) };
        var report = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 3), Settings);

        Assert.Equal(2, report.WorkDays);
        Assert.Equal(4 * 3_600_000L, report.OvertimeMs);
    }

    [Fact]
    public void WeeklyReport_AbsenceAndWorkOnSameFreeDay_TargetCountsOnce_535()
    {
        // Sa 6.6. Feiertag + 2 h Arbeit: Soll 8 h einmal, geleistet 8 h + 2 h → 2 h Überstunden.
        var entries = new[] { Absence(6, "holiday"), WorkDay(6, 8, 10) };
        var report = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 6), Settings);
        var stat = ReportCalculator.CalculateDailyStat(entries, new DateOnly(2026, 6, 6), Settings);

        Assert.Equal(1, report.WorkDays);
        Assert.Equal(2 * 3_600_000L, report.OvertimeMs);
        Assert.Equal(EightHoursMs, stat.TargetMs);
        Assert.Equal(2 * 3_600_000L, stat.OvertimeMs);
    }

    [Fact]
    public void MonthlyReport_AbsenceOnFreeDay_NoOvertime_ManualStillCounts_535()
    {
        var entries = new[] { Absence(6, "vacation", manualMinutes: 15), Absence(5, "vacation") };
        var report = ReportCalculator.CalculateMonthlyReport(entries, new DateOnly(2026, 6, 1), Settings, 0);

        Assert.Equal(2, report.WorkDays);
        Assert.Equal(2 * EightHoursMs, report.TotalWorkedMs);
        Assert.Equal(15 * 60_000L, report.MonthlyOvertimeMs); // vor #535: 8 h 15 min
    }

    [Fact]
    public void Reports_AbsenceWithoutWorkdays_TargetAndWorkedZero_535()
    {
        var none = new SettingsDto { WeeklyTargetHours = 40, Workdays = Array.Empty<int>() };
        var entries = new[] { Absence(6, "vacation") };

        var stat = ReportCalculator.CalculateDailyStat(entries, new DateOnly(2026, 6, 6), none);
        var week = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 6), none);
        var month = ReportCalculator.CalculateMonthlyReport(entries, new DateOnly(2026, 6, 1), none, 0);

        Assert.Equal(0, stat.TargetMs);
        Assert.Equal(0, stat.WorkedMs);
        Assert.Equal(0, stat.OvertimeMs);
        Assert.Equal(0, week.OvertimeMs);
        Assert.Equal(0, month.MonthlyOvertimeMs);
        Assert.Equal(1, month.WorkDays);
    }

    [Fact]
    public void DailyStat_TueSatContract_MondayHasNoTarget_SaturdayHasFullTarget_BugFix217()
    {
        // 2026-06-01 = Montag, 2026-06-06 = Samstag
        var tueSat = new SettingsDto { WeeklyTargetHours = 40, Workdays = new[] { 2, 3, 4, 5, 6 } };

        var mondayStat = ReportCalculator.CalculateDailyStat(Array.Empty<WorkEntryDto>(), new DateOnly(2026, 6, 1), tueSat);
        Assert.Equal(0, mondayStat.TargetMs);

        var saturdayStat = ReportCalculator.CalculateDailyStat(Array.Empty<WorkEntryDto>(), new DateOnly(2026, 6, 6), tueSat);
        Assert.Equal(EightHoursMs, saturdayStat.TargetMs);
    }

    // ── Tagessoll auf die Minute gerundet (#535) ────────────────────────────

    [Fact]
    public void DailyTarget_NotDivisible_RoundsToFullMinute_535()
    {
        // 39 h / 7 Tage = 334,2857… min → 334 min (vorher abgeschnitten: 20 057 142 ms).
        var settings = new SettingsDto { WeeklyTargetHours = 39, Workdays = new[] { 1, 2, 3, 4, 5, 6, 7 } };
        var stat = ReportCalculator.CalculateDailyStat(Array.Empty<WorkEntryDto>(), new DateOnly(2026, 6, 1), settings);

        Assert.Equal(334 * 60_000L, stat.TargetMs);
    }

    [Fact]
    public void DailyTarget_HalfMinute_RoundsUp_LikeWebRoundMsToMinute_535()
    {
        // 37,5 h / 4 Tage = 562,5 min → 563 min (kaufmännisch, wie roundMsToMinute im Web).
        var settings = new SettingsDto { WeeklyTargetHours = 37.5, Workdays = new[] { 1, 2, 3, 4 } };
        var stat = ReportCalculator.CalculateDailyStat(Array.Empty<WorkEntryDto>(), new DateOnly(2026, 6, 1), settings);

        Assert.Equal(563 * 60_000L, stat.TargetMs);
    }

    [Fact]
    public void DailyTarget_NoWorkdays_IsZero_NoDivisionByZero_535()
    {
        var settings = new SettingsDto { WeeklyTargetHours = 40, Workdays = Array.Empty<int>() };
        var stat = ReportCalculator.CalculateDailyStat(Array.Empty<WorkEntryDto>(), new DateOnly(2026, 6, 1), settings);
        var week = ReportCalculator.CalculateWeeklyReport(new[] { WorkDay(1, 8, 16) }, new DateOnly(2026, 6, 1), settings);

        Assert.Equal(0, stat.TargetMs);
        Assert.Equal(EightHoursMs, week.OvertimeMs);
    }

    // ── Jahresauswertung Urlaub/Krank (#278) ────────────────────────────────

    private static WorkEntryDto Leave(int year, int month, int day, string type) => new()
    {
        Id = $"{year:D4}-{month:D2}-{day:D2}",
        Date = new DateTimeOffset(year, month, day, 0, 0, 0, TimeSpan.Zero),
        Type = type,
    };

    [Fact]
    public void YearlyLeave_CountsVacationAndSick_HolidayNotCounted()
    {
        var entries = new[]
        {
            Leave(2026, 1, 5, "vacation"), Leave(2026, 7, 6, "vacation"),
            Leave(2026, 3, 2, "sick"), Leave(2026, 12, 24, "holiday"),
            Leave(2026, 6, 1, "work"),
        };
        var r = ReportCalculator.CalculateYearlyLeave(entries, 2026, new SettingsDto { VacationDaysPerYear = 30 });

        Assert.Equal(2026, r.Year);
        Assert.Equal(30, r.VacationDaysPerYear);
        Assert.Equal(2, r.VacationDaysTaken);
        Assert.Equal(28, r.VacationDaysRemaining);
        Assert.Equal(1, r.SickDays);
    }

    [Fact]
    public void YearlyLeave_YearBoundary_OnlyCountsRequestedYear()
    {
        var entries = new[]
        {
            Leave(2025, 12, 31, "vacation"), Leave(2026, 1, 1, "vacation"),
            Leave(2026, 12, 31, "sick"), Leave(2027, 1, 1, "sick"),
        };
        var r = ReportCalculator.CalculateYearlyLeave(entries, 2026, new SettingsDto { VacationDaysPerYear = 30 });

        Assert.Equal(1, r.VacationDaysTaken);
        Assert.Equal(1, r.SickDays);
    }

    [Fact]
    public void YearlyLeave_Weekend_StillCounts()
    {
        // 2026-06-06 ist ein Samstag.
        var r = ReportCalculator.CalculateYearlyLeave(
            new[] { Leave(2026, 6, 6, "vacation") }, 2026, new SettingsDto { VacationDaysPerYear = 30 });
        Assert.Equal(1, r.VacationDaysTaken);
    }

    [Fact]
    public void YearlyLeave_Remaining_CanBeNegative()
    {
        var entries = Enumerable.Range(1, 5).Select(d => Leave(2026, 2, d, "vacation")).ToArray();
        var r = ReportCalculator.CalculateYearlyLeave(entries, 2026, new SettingsDto { VacationDaysPerYear = 3 });
        Assert.Equal(-2, r.VacationDaysRemaining);
    }

    [Fact]
    public void YearlyLeave_MissingEntitlement_DefaultsTo30()
    {
        var r = ReportCalculator.CalculateYearlyLeave(
            new[] { Leave(2026, 2, 2, "vacation") }, 2026, new SettingsDto());
        Assert.Equal(30, r.VacationDaysPerYear);
        Assert.Equal(29, r.VacationDaysRemaining);
    }

    [Fact]
    public void YearlyLeave_NoEntries_AllZero()
    {
        var r = ReportCalculator.CalculateYearlyLeave(
            Array.Empty<WorkEntryDto>(), 2026, new SettingsDto { VacationDaysPerYear = 0 });
        Assert.Equal(0, r.VacationDaysTaken);
        Assert.Equal(0, r.VacationDaysRemaining);
        Assert.Equal(0, r.SickDays);
    }

    // ── Urlaubs-/Krank-Auswertung: Monate und Zeiträume (#284) ──────────────

    private static readonly SettingsDto Leave30 = new() { VacationDaysPerYear = 30 };

    private static YearlyLeaveReportDto LeaveReport(params WorkEntryDto[] entries) =>
        ReportCalculator.CalculateYearlyLeave(entries, 2026, Leave30);

    private static WorkEntryDto[] Days(int year, int month, int from, int to, string type) =>
        Enumerable.Range(from, to - from + 1).Select(d => Leave(year, month, d, type)).ToArray();

    private static LeavePeriodDto P(int m1, int d1, int m2, int d2, int days, int year = 2026) =>
        new(new DateOnly(year, m1, d1), new DateOnly(year, m2, d2), days);

    [Fact]
    public void YearlyLeave_EmptyYear_TwelveZeroMonthsAndEmptyLists()
    {
        var r = LeaveReport();
        Assert.Equal(12, r.Months.Count);
        Assert.Equal(Enumerable.Range(1, 12), r.Months.Select(m => m.Month));
        Assert.All(r.Months, m => { Assert.Equal(0, m.VacationDays); Assert.Equal(0, m.SickDays); });
        Assert.Empty(r.VacationPeriods);
        Assert.Empty(r.SickPeriods);
    }

    [Fact]
    public void YearlyLeave_SingleDays_SeparatePeriods()
    {
        var r = LeaveReport(Leave(2026, 3, 4, "vacation"), Leave(2026, 3, 9, "vacation"), Leave(2026, 5, 6, "sick"));
        Assert.Equal(new[] { P(3, 4, 3, 4, 1), P(3, 9, 3, 9, 1) }, r.VacationPeriods);
        Assert.Equal(new[] { P(5, 6, 5, 6, 1) }, r.SickPeriods);
    }

    [Fact]
    public void YearlyLeave_ConsecutiveDays_OnePeriod()
    {
        var r = LeaveReport(Days(2026, 8, 3, 7, "vacation"));
        Assert.Equal(new[] { P(8, 3, 8, 7, 5) }, r.VacationPeriods);
    }

    [Fact]
    public void YearlyLeave_WeekendWithoutEntries_SplitsPeriod()
    {
        // 2026-08-07 ist Freitag, 2026-08-10 Montag.
        var r = LeaveReport(Days(2026, 8, 3, 7, "vacation").Concat(Days(2026, 8, 10, 14, "vacation")).ToArray());
        Assert.Equal(new[] { P(8, 3, 8, 7, 5), P(8, 10, 8, 14, 5) }, r.VacationPeriods);
        Assert.Equal(10, r.VacationDaysTaken);
    }

    [Fact]
    public void YearlyLeave_WeekendWithEntries_OnePeriod()
    {
        var r = LeaveReport(Days(2026, 8, 3, 14, "vacation"));
        Assert.Equal(new[] { P(8, 3, 8, 14, 12) }, r.VacationPeriods);
    }

    [Fact]
    public void YearlyLeave_MonthChange_OnePeriodAndMonthsSplit()
    {
        var r = LeaveReport(Days(2026, 7, 30, 31, "vacation").Concat(Days(2026, 8, 1, 3, "vacation")).ToArray());
        Assert.Equal(new[] { P(7, 30, 8, 3, 5) }, r.VacationPeriods);
        Assert.Equal(2, r.Months[6].VacationDays);
        Assert.Equal(3, r.Months[7].VacationDays);
        Assert.Equal(0, r.Months[0].VacationDays);
    }

    [Fact]
    public void YearlyLeave_YearEnd_PeriodTruncatedAtDec31()
    {
        var r = LeaveReport(Leave(2026, 12, 30, "vacation"), Leave(2026, 12, 31, "vacation"), Leave(2027, 1, 1, "vacation"));
        Assert.Equal(new[] { P(12, 30, 12, 31, 2) }, r.VacationPeriods);
    }

    [Fact]
    public void YearlyLeave_YearStart_PeriodTruncatedAtJan1()
    {
        var r = LeaveReport(Leave(2025, 12, 31, "sick"), Leave(2026, 1, 1, "sick"), Leave(2026, 1, 2, "sick"));
        Assert.Equal(new[] { P(1, 1, 1, 2, 2) }, r.SickPeriods);
    }

    [Fact]
    public void YearlyLeave_LeapYear_Feb28Feb29Mar1_OnePeriod()
    {
        var entries = new[] { Leave(2028, 2, 28, "vacation"), Leave(2028, 2, 29, "vacation"), Leave(2028, 3, 1, "vacation") };
        var r = ReportCalculator.CalculateYearlyLeave(entries, 2028, Leave30);
        Assert.Equal(new[] { P(2, 28, 3, 1, 3, 2028) }, r.VacationPeriods);
        Assert.Equal(2, r.Months[1].VacationDays);
        Assert.Equal(1, r.Months[2].VacationDays);
    }

    [Fact]
    public void YearlyLeave_NonLeapYear_Feb28Mar1_OnePeriod()
    {
        var r = LeaveReport(Leave(2026, 2, 28, "vacation"), Leave(2026, 3, 1, "vacation"));
        Assert.Equal(new[] { P(2, 28, 3, 1, 2) }, r.VacationPeriods);
    }

    [Fact]
    public void YearlyLeave_SickInsideVacation_SplitsVacation()
    {
        var r = LeaveReport(
            Leave(2026, 8, 3, "vacation"), Leave(2026, 8, 4, "vacation"),
            Leave(2026, 8, 5, "sick"),
            Leave(2026, 8, 6, "vacation"), Leave(2026, 8, 7, "vacation"));
        Assert.Equal(new[] { P(8, 3, 8, 4, 2), P(8, 6, 8, 7, 2) }, r.VacationPeriods);
        Assert.Equal(new[] { P(8, 5, 8, 5, 1) }, r.SickPeriods);
    }

    [Fact]
    public void YearlyLeave_VacationThenSickNextDay_SeparateLists()
    {
        var r = LeaveReport(Days(2026, 2, 9, 10, "vacation").Concat(Days(2026, 2, 11, 12, "sick")).ToArray());
        Assert.Equal(new[] { P(2, 9, 2, 10, 2) }, r.VacationPeriods);
        Assert.Equal(new[] { P(2, 11, 2, 12, 2) }, r.SickPeriods);
    }

    [Fact]
    public void YearlyLeave_UnsortedInput_SortedOutput()
    {
        var r = LeaveReport(
            Leave(2026, 9, 3, "vacation"), Leave(2026, 4, 2, "vacation"),
            Leave(2026, 9, 1, "vacation"), Leave(2026, 9, 2, "vacation"));
        Assert.Equal(new[] { P(4, 2, 4, 2, 1), P(9, 1, 9, 3, 3) }, r.VacationPeriods);
    }

    [Fact]
    public void YearlyLeave_WorkAndHolidayEntries_DoNotAffectPeriodsOrMonths()
    {
        var r = LeaveReport(
            Leave(2026, 8, 3, "vacation"), Leave(2026, 8, 4, "holiday"), Leave(2026, 8, 5, "work"),
            Leave(2026, 8, 6, "vacation"));
        Assert.Equal(new[] { P(8, 3, 8, 3, 1), P(8, 6, 8, 6, 1) }, r.VacationPeriods);
        Assert.Empty(r.SickPeriods);
        Assert.Equal(2, r.Months[7].VacationDays);
        Assert.Equal(0, r.Months[7].SickDays);
    }

    [Fact]
    public void YearlyLeave_DuplicateEntriesSameDay_EachCountsAndInvariantsHold()
    {
        var r = LeaveReport(
            Leave(2026, 8, 3, "vacation"), Leave(2026, 8, 3, "vacation"), Leave(2026, 8, 4, "vacation"));
        Assert.Equal(3, r.VacationDaysTaken);
        Assert.Equal(new[] { P(8, 3, 8, 4, 3) }, r.VacationPeriods);
        Assert.Equal(3, r.Months[7].VacationDays);
    }

    [Fact]
    public void YearlyLeave_Invariants_HoldForMixedData()
    {
        var entries = Days(2025, 12, 28, 31, "vacation")
            .Concat(Days(2026, 1, 1, 3, "vacation"))
            .Concat(Days(2026, 2, 10, 12, "sick"))
            .Concat(Days(2026, 7, 27, 31, "vacation"))
            .Concat(Days(2026, 8, 1, 9, "vacation"))
            .Append(Leave(2026, 8, 5, "sick"))
            .Append(Leave(2026, 8, 5, "sick"))
            .Append(Leave(2026, 8, 5, "vacation"))
            .Concat(Days(2026, 12, 29, 31, "sick"))
            .Concat(Days(2027, 1, 1, 2, "sick"))
            .Append(Leave(2026, 5, 1, "holiday"))
            .Append(Leave(2026, 5, 4, "work"))
            .ToArray();
        var r = LeaveReport(entries);

        Assert.Equal(r.VacationDaysTaken, r.VacationPeriods.Sum(p => p.Days));
        Assert.Equal(r.SickDays, r.SickPeriods.Sum(p => p.Days));
        Assert.Equal(r.VacationDaysTaken, r.Months.Sum(m => m.VacationDays));
        Assert.Equal(r.SickDays, r.Months.Sum(m => m.SickDays));
        Assert.True(r.VacationDaysTaken > 0 && r.SickDays > 0);
        Assert.Equal(r.VacationPeriods.OrderBy(p => p.Start).ToList(), r.VacationPeriods);
    }

    [Fact]
    public void YearlyLeave_Serialization_DatesAsIsoDayAndCamelCase()
    {
        var r = LeaveReport(Days(2026, 8, 3, 4, "vacation"));
        var json = System.Text.Json.JsonSerializer.Serialize(
            r, new System.Text.Json.JsonSerializerOptions(System.Text.Json.JsonSerializerDefaults.Web));

        Assert.Contains("\"vacationPeriods\":[{\"start\":\"2026-08-03\",\"end\":\"2026-08-04\",\"days\":2}]", json);
        Assert.Contains("\"sickPeriods\":[]", json);
        Assert.Contains("\"months\":[{\"month\":1,\"vacationDays\":0,\"sickDays\":0}", json);
        Assert.Contains("\"vacationDaysRemaining\":28", json);
    }

    // ─── Netto je Tag und Woche (#551) ───────────────────────────────────────

    private const long Min = 60_000L;
    private static readonly DateOnly June1 = new(2026, 6, 1);

    private static DateTimeOffset At(int month, int day, int hour, int minute = 0) =>
        new(2026, month, day, hour, minute, 0, TimeSpan.Zero);

    private static BreakDto Break(int month, int day, int hour, int minute, int lengthMinutes, bool open = false) =>
        new()
        {
            Id = $"b{hour}{minute}",
            Start = At(month, day, hour, minute),
            End = open ? null : At(month, day, hour, minute).AddMinutes(lengthMinutes),
        };

    private static WorkEntryDto Entry(int month, int day, int? startHour, int? endHour, params BreakDto[] breaks) =>
        new()
        {
            Id = $"2026-{month:D2}-{day:D2}",
            Date = At(month, day, 0),
            WorkStart = startHour is null ? null : At(month, day, startHour.Value),
            WorkEnd = endHour is null ? null : At(month, day, endHour.Value),
            Type = "work",
            Breaks = breaks,
        };

    private static WorkEntryDto Absence(int month, int day, string type) =>
        new() { Id = $"2026-{month:D2}-{day:D2}", Date = At(month, day, 0), Type = type };

    /// <summary>Gemischte Juni-Daten: Pausen, offene Pause, offener Eintrag, mehrere Einträge je Tag, Abwesenheiten.</summary>
    private static List<WorkEntryDto> MixedJune() => new()
    {
        Entry(6, 1, 8, 16, Break(6, 1, 12, 0, 30)),
        Entry(6, 2, 8, 12, Break(6, 2, 10, 0, 15), Break(6, 2, 11, 0, 10)),
        Entry(6, 2, 13, 17, Break(6, 2, 15, 0, 20)),
        Entry(6, 3, 8, 16, Break(6, 3, 12, 0, 30, open: true)),
        Entry(6, 4, 9, null, Break(6, 4, 12, 0, 45)),
        Absence(6, 5, "vacation"),
        Absence(6, 6, "sick"),
        Absence(6, 7, "holiday"),
        Entry(6, 8, 8, 17, Break(6, 8, 12, 0, 60)),
        Entry(6, 30, 8, 16, Break(6, 30, 12, 0, 30)),
    };

    [Fact]
    public void WeeklyReport_NetPerDay_OneBreak()
    {
        var r = ReportCalculator.CalculateWeeklyReport(
            new[] { WorkDay(5, 8, 16, breakMinutes: 30) }, new DateOnly(2026, 6, 5), Settings);

        var day = Assert.Single(r.Days);
        Assert.Equal(EightHoursMs, day.WorkedMs);
        Assert.Equal(EightHoursMs - 30 * Min, day.NetWorkedMs);
    }

    [Fact]
    public void WeeklyReport_NetPerDay_MultipleBreaksAndEntriesOnSameDay()
    {
        var entries = new[]
        {
            Entry(6, 2, 8, 12, Break(6, 2, 10, 0, 15), Break(6, 2, 11, 0, 10)),
            Entry(6, 2, 13, 17, Break(6, 2, 15, 0, 20)),
        };
        var r = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 2), Settings);

        var day = Assert.Single(r.Days);
        Assert.Equal(8 * 60 * Min, day.WorkedMs);
        Assert.Equal((8 * 60 - 45) * Min, day.NetWorkedMs); // 15 + 10 + 20 min Pause
    }

    [Fact]
    public void WeeklyReport_NetPerDay_OpenBreakDoesNotCount()
    {
        var entries = new[] { Entry(6, 3, 8, 16, Break(6, 3, 12, 0, 30, open: true)) };
        var r = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 3), Settings);

        Assert.Equal(EightHoursMs, r.Days[0].NetWorkedMs);
        Assert.Equal(0, r.TotalBreaksMs);
    }

    [Fact]
    public void WeeklyReport_EntryWithoutEnd_DoesNotCount_DayStaysListedWithZero()
    {
        // #536 F4 (Entscheidung 6): ohne Ende zählt der Eintrag nicht — kein Soll, keine Pause, keine manuellen Überstunden.
        var entry = Entry(6, 4, 9, null, Break(6, 4, 12, 0, 45)) with { ManualOvertimeMinutes = 20 };
        var r = ReportCalculator.CalculateWeeklyReport(new[] { entry }, new DateOnly(2026, 6, 4), Settings);

        var day = Assert.Single(r.Days);
        Assert.Equal(0, day.WorkedMs);
        Assert.Equal(0, day.NetWorkedMs);
        Assert.Equal(0, r.TotalBreaksMs);
        Assert.Equal(0, r.WorkDays);
        Assert.Equal(0, r.OvertimeMs);
    }

    [Fact]
    public void WeeklyReport_NetPerDay_ClosedEntryWithLongBreak_IsNegative_NotClamped()
    {
        var entries = new[] { Entry(6, 4, 9, 10, Break(6, 4, 9, 0, 90)) };
        var r = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 4), Settings);

        Assert.Equal(60 * Min, r.Days[0].WorkedMs);
        Assert.Equal(-30 * Min, r.Days[0].NetWorkedMs);
        Assert.Equal(r.TotalWorkedMs - r.TotalBreaksMs, r.Days.Sum(d => d.NetWorkedMs));
    }

    [Fact]
    public void WeeklyReport_WorkEntryWithoutStart_DoesNotCount()
    {
        var entry = Entry(6, 4, null, null, Break(6, 4, 12, 0, 45)) with { ManualOvertimeMinutes = 20 };
        var r = ReportCalculator.CalculateWeeklyReport(new[] { entry }, new DateOnly(2026, 6, 4), Settings);

        Assert.Equal(0, r.TotalBreaksMs);
        Assert.Equal(0, r.OvertimeMs);
        Assert.Equal(0, r.Days[0].NetWorkedMs);
    }

    [Fact]
    public void WeeklyAndMonthly_TwoAbsencesOnSameDay_CountOnce()
    {
        // #536 F4: zwei Abwesenheiten am selben Tag zählen nur einmal (vorher +Tagessoll Überstunden).
        var entries = new[]
        {
            Absence(6, 3, "vacation") with { ManualOvertimeMinutes = 10 },
            Absence(6, 3, "sick") with { ManualOvertimeMinutes = 5 },
        };
        var weekly = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 3), Settings);
        var monthly = ReportCalculator.CalculateMonthlyReport(entries, June1, Settings, 0);

        Assert.Equal(EightHoursMs, weekly.TotalWorkedMs);
        Assert.Equal(EightHoursMs, Assert.Single(weekly.Days).WorkedMs);
        Assert.Equal(1, weekly.WorkDays);
        Assert.Equal(15 * Min, weekly.OvertimeMs);
        Assert.Equal(EightHoursMs, monthly.TotalWorkedMs);
        Assert.Equal(15 * Min, monthly.MonthlyOvertimeMs);
    }

    [Fact]
    public void DailyStat_TwoAbsences_CountOnce_OpenEntryManualIgnored()
    {
        var entries = new[]
        {
            Absence(6, 3, "vacation") with { ManualOvertimeMinutes = 10 },
            Absence(6, 3, "sick"),
            Entry(6, 3, 9, null) with { ManualOvertimeMinutes = 30 },
        };
        var stat = ReportCalculator.CalculateDailyStat(entries, new DateOnly(2026, 6, 3), Settings);

        Assert.Equal(EightHoursMs, stat.TargetMs);
        Assert.Equal(EightHoursMs, stat.WorkedMs);
        Assert.Equal(10 * Min, stat.OvertimeMs);
    }

    [Theory]
    [InlineData("vacation")]
    [InlineData("sick")]
    [InlineData("holiday")]
    public void WeeklyReport_NetPerDay_AbsenceEqualsDailyTarget(string type)
    {
        var r = ReportCalculator.CalculateWeeklyReport(
            new[] { Absence(6, 3, type) }, new DateOnly(2026, 6, 3), Settings);

        Assert.Equal(EightHoursMs, r.Days[0].WorkedMs);
        Assert.Equal(EightHoursMs, r.Days[0].NetWorkedMs);
    }

    [Fact]
    public void MonthlyReport_NetPerDay_WithBreaks()
    {
        var entries = new[] { WorkDay(5, 8, 16, breakMinutes: 30), WorkDay(8, 8, 17, breakMinutes: 60) };
        var r = ReportCalculator.CalculateMonthlyReport(entries, June1, Settings, 0);

        Assert.Equal(new[] { EightHoursMs - 30 * Min, 9 * 3_600_000L - 60 * Min }, r.Days.Select(d => d.NetWorkedMs));
    }

    [Fact]
    public void MonthlyReport_NetPerWeek_SumsDaysOfThatWeek()
    {
        var entries = new[] { WorkDay(5, 8, 16, breakMinutes: 30), WorkDay(8, 8, 17, breakMinutes: 60) };
        var r = ReportCalculator.CalculateMonthlyReport(entries, June1, Settings, 0);

        Assert.Equal(2, r.Weeks.Count);
        Assert.Equal(EightHoursMs, r.Weeks[0].TotalWorkedMs);
        Assert.Equal(EightHoursMs - 30 * Min, r.Weeks[0].NetWorkedMs);
        Assert.Equal(9 * 3_600_000L, r.Weeks[1].TotalWorkedMs);
        Assert.Equal(9 * 3_600_000L - 60 * Min, r.Weeks[1].NetWorkedMs);
    }

    [Fact]
    public void MonthlyReport_NetPerWeek_WeekAcrossMonthBoundary_OnlyDaysOfMonth()
    {
        // KW 27 = 29.06.-05.07.2026; der Julibericht bekommt nur Juli-Einträge, die Woche zählt nur den 1. und 2.7.
        var entries = new[]
        {
            Entry(7, 1, 8, 16, Break(7, 1, 12, 0, 30)),
            Entry(7, 2, 8, 12, Break(7, 2, 10, 0, 15)),
            Entry(7, 6, 8, 16, Break(7, 6, 12, 0, 30)),
        };
        var r = ReportCalculator.CalculateMonthlyReport(entries, new DateOnly(2026, 7, 1), Settings, 0);

        var kw27 = r.Weeks.Single(w => w.WeekNumber == 27);
        Assert.Equal(12 * 3_600_000L, kw27.TotalWorkedMs);
        Assert.Equal(12 * 3_600_000L - 45 * Min, kw27.NetWorkedMs);
        var kw28 = r.Weeks.Single(w => w.WeekNumber == 28);
        Assert.Equal(EightHoursMs - 30 * Min, kw28.NetWorkedMs);
    }

    [Fact]
    public void Invariant_Weekly_SumOfDayNet_EqualsTotalMinusBreaks()
    {
        var entries = MixedJune();
        foreach (var day in new[] { 1, 3, 4, 8, 30 })
        {
            var r = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, day), Settings);
            Assert.Equal(r.TotalWorkedMs - r.TotalBreaksMs, r.Days.Sum(d => d.NetWorkedMs));
        }

        // Die Woche vom 1. bis 7.6. enthält Pausen, einen negativen Tag und Abwesenheiten: Netto weicht von Brutto ab.
        var week = ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 3), Settings);
        Assert.True(week.TotalBreaksMs > 0);
    }

    [Fact]
    public void Invariant_Monthly_SumOfDayAndWeekNet_EqualsTotalMinusBreaks()
    {
        var r = ReportCalculator.CalculateMonthlyReport(MixedJune(), June1, Settings, 0);
        var expected = r.TotalWorkedMs - r.TotalBreaksMs;

        Assert.True(r.TotalBreaksMs > 0);
        Assert.Equal(expected, r.Days.Sum(d => d.NetWorkedMs));
        Assert.Equal(expected, r.Weeks.Sum(w => w.NetWorkedMs));
        Assert.Equal(r.TotalWorkedMs, r.Weeks.Sum(w => w.TotalWorkedMs));
    }

    [Fact]
    public void Invariant_PerDay_NetNeverExceedsGross()
    {
        var m = ReportCalculator.CalculateMonthlyReport(MixedJune(), June1, Settings, 0);
        Assert.All(m.Days, d => Assert.True(d.NetWorkedMs <= d.WorkedMs));
        var w = ReportCalculator.CalculateWeeklyReport(MixedJune(), new DateOnly(2026, 6, 2), Settings);
        Assert.All(w.Days, d => Assert.True(d.NetWorkedMs <= d.WorkedMs));
    }

    [Fact]
    public void Json_NetWorkedMsPresent_ExistingFieldNamesUnchanged()
    {
        var options = new System.Text.Json.JsonSerializerOptions(System.Text.Json.JsonSerializerDefaults.Web);
        var entries = new[] { WorkDay(5, 8, 16, breakMinutes: 30) };

        var weekly = System.Text.Json.JsonSerializer.Serialize(
            ReportCalculator.CalculateWeeklyReport(entries, new DateOnly(2026, 6, 5), Settings), options);
        Assert.Contains("\"days\":[{\"date\":\"2026-06-05T00:00:00+00:00\",\"workedMs\":28800000,\"netWorkedMs\":27000000}]", weekly);

        var monthly = System.Text.Json.JsonSerializer.Serialize(
            ReportCalculator.CalculateMonthlyReport(entries, June1, Settings, 0), options);
        Assert.Contains("\"weeks\":[{\"weekNumber\":23,\"totalWorkedMs\":28800000,\"netWorkedMs\":27000000}]", monthly);
        Assert.Contains("\"days\":[{\"date\":\"2026-06-05T00:00:00+00:00\",\"workedMs\":28800000,\"netWorkedMs\":27000000}]", monthly);
    }
}

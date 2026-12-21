using WorkTimeManager.Api.Contracts;

namespace WorkTimeManager.Api.Domain;

/// <summary>Korrekturbuchung des Gleitzeit-Saldos (#536, Entscheidung 2). Betrag in ms, darf negativ sein.</summary>
public sealed record OvertimeCorrection(string Id, DateOnly Date, long AmountMs, string? Note = null);

/// <summary>
/// Eintrag der Soll-Historie (#536, Plan 1.5, F3): gilt ab <paramref name="From"/> bis zum nächsten Eintrag.
/// Nur für den Saldo; die Berichte rechnen mit den heutigen Einstellungen.
/// </summary>
public sealed record TargetPeriod(DateOnly From, double WeeklyTargetHours, IReadOnlyList<int> Workdays);

/// <summary>
/// Eingaben des Saldos ohne Firestore (#536): Stichtag, Startwert, Korrekturen, Soll-Historie. Spiegelt die fachlichen
/// Felder von <c>overtime/ledger</c>; das Mapping aus dem Dokument gehört nach <c>FirestoreMappings</c> (Teil A3).
/// </summary>
public sealed record OvertimeLedger(
    DateOnly StartDate,
    long StartBalanceMs,
    IReadOnlyList<OvertimeCorrection> Corrections,
    IReadOnlyList<TargetPeriod> TargetHistory);

/// <summary>Saldo-Verlauf eines Kalendermonats (<c>yyyy-MM</c>); <c>EndBalanceMs</c> = Stand am Monatsende bzw. am Bezugstag.</summary>
public sealed record OvertimeBalanceMonth(string Month, long OvertimeMs, long CorrectionsMs, long EndBalanceMs);

/// <summary>
/// Ergebnis von <see cref="OvertimeBalanceCalculator.Calculate"/>. Feldnamen wie das geplante <c>OvertimeBalanceDto</c>
/// (Plan 1.3) ohne <c>mode</c>/<c>lastUpdated</c>; dazu <see cref="LastCountedWorkEnd"/> für <c>GET /api/overtime</c>
/// nach der Umstellung (spätestes <c>workEnd</c> der gezählten Arbeitseinträge, sonst <c>null</c>).
/// </summary>
public sealed record OvertimeBalanceResult(
    DateOnly Date,
    long BalanceMs,
    long ReferenceDayMs,
    DateOnly StartDate,
    long StartBalanceMs,
    long CorrectionsMs,
    IReadOnlyList<DateOnly> OpenEntryDates,
    IReadOnlyList<OvertimeBalanceMonth> Months,
    DateTimeOffset? LastCountedWorkEnd);

/// <summary>
/// Startwert bei der Umstellung (#536, Plan 2.4). <c>StartAdjustmentMinutes</c> = <c>StartMinutes − legacyMinutes</c>;
/// <c>ReferenceDayIncluded</c>: der alte Saldo enthielt den Umstellungstag schon.
/// </summary>
public sealed record OvertimeActivation(
    DateOnly StartDate, int StartMinutes, int StartAdjustmentMinutes, bool ReferenceDayIncluded);

/// <summary>
/// Gleitzeit-Saldo (#536), kanonische Rechnung für alle Clients:
/// <c>Saldo(R) = Startwert + Σ Tagesüberstunden(S ≤ d ≤ R) + Σ Korrekturen(S ≤ Datum ≤ R)</c>.
/// Rein, ohne DI/Firestore. Tagesüberstunden je Kalendertag (Tag aus der <c>id</c>, <see cref="EntryDays.Of"/>):
/// <list type="number">
/// <item>Gezählt werden Arbeitseinträge mit Start <b>und</b> Ende. Ein Arbeitseintrag ohne Ende zählt nicht (auch nicht seine
/// Pausen und manuellen Überstunden, Entscheidung 6); mit Start steht sein Tag in <c>OpenEntryDates</c>. Ein Arbeitseintrag
/// ohne Start zählt ebenfalls nicht und ist nicht „offen“.</item>
/// <item>Abwesenheit (<c>vacation</c>/<c>sick</c>/<c>holiday</c>): Der Tag zählt <b>einmal</b> mit dem Tagessoll als
/// geleistet und als Soll, auch an einem freien Tag (#535); manuelle Überstunden jedes Abwesenheitseintrags zählen.</item>
/// <item>Arbeit: Summe netto (brutto − abgeschlossene Pausen) der gezählten Einträge, je Tag nicht bei 0 gekappt, plus manuelle
/// Überstunden.</item>
/// <item>Soll: Tagessoll, wenn der Tag eine Abwesenheit hat oder gezählte Arbeit an einem Vertrags-Wochentag; sonst 0. Tage ohne
/// Eintrag erzeugen kein Soll (Entscheidung 5). Tagessoll wie <see cref="ReportCalculator.DailyTargetMs"/> mit dem Eintrag der
/// Soll-Historie, der an diesem Tag gilt (<see cref="SettingsAt"/>).</item>
/// </list>
/// </summary>
public static class OvertimeBalanceCalculator
{
    private const long MinuteMs = 60_000L;

    /// <summary>
    /// Saldo am Ende von <paramref name="referenceDate"/>. <paramref name="entries"/> muss mindestens den Stichtag bis
    /// <paramref name="referenceDate"/> abdecken (weitere Einträge werden ignoriert). <paramref name="currentSettings"/> gilt nur,
    /// wenn die Soll-Historie leer ist. Liegt der Bezugstag vor dem Stichtag, ist der Saldo der Startwert (ohne Monate).
    /// </summary>
    public static OvertimeBalanceResult Calculate(
        IReadOnlyList<WorkEntryDto> entries, OvertimeLedger ledger, DateOnly referenceDate, SettingsDto currentSettings)
    {
        var start = ledger.StartDate;
        var byDay = entries
            .Select(e => (Day: EntryDays.Of(e), Entry: e))
            .Where(x => x.Day >= start && x.Day <= referenceDate)
            .GroupBy(x => x.Day)
            .ToDictionary(g => g.Key, g => g.Select(x => x.Entry).ToList());

        var dayOvertime = byDay.ToDictionary(
            kvp => kvp.Key,
            kvp => DayOvertimeMs(kvp.Value, kvp.Key, SettingsAt(ledger.TargetHistory, kvp.Key, currentSettings)));
        var corrections = ledger.Corrections.Where(c => c.Date >= start && c.Date <= referenceDate).ToList();

        var months = new List<OvertimeBalanceMonth>();
        var running = ledger.StartBalanceMs;
        if (referenceDate >= start)
        {
            for (var m = new DateOnly(start.Year, start.Month, 1); m <= referenceDate; m = m.AddMonths(1))
            {
                var overtime = dayOvertime.Where(kvp => SameMonth(kvp.Key, m)).Sum(kvp => kvp.Value);
                var corrected = corrections.Where(c => SameMonth(c.Date, m)).Sum(c => c.AmountMs);
                running += overtime + corrected;
                months.Add(new OvertimeBalanceMonth($"{m.Year:D4}-{m.Month:D2}", overtime, corrected, running));
            }
        }

        var counted = byDay.Values.SelectMany(list => list).Where(IsClosedWork).ToList();
        return new OvertimeBalanceResult(
            Date: referenceDate,
            BalanceMs: running,
            ReferenceDayMs: dayOvertime.GetValueOrDefault(referenceDate),
            StartDate: start,
            StartBalanceMs: ledger.StartBalanceMs,
            CorrectionsMs: corrections.Sum(c => c.AmountMs),
            OpenEntryDates: byDay.Where(kvp => kvp.Value.Any(IsOpenWork)).Select(kvp => kvp.Key).Order().ToList(),
            Months: months,
            LastCountedWorkEnd: counted.Count > 0 ? counted.Max(e => e.WorkEnd!.Value) : null);
    }

    /// <summary>
    /// Startwert bei der Umstellung am Bezugstag <paramref name="activationDate"/> (Plan 2.4, Entscheidung 3). Stichtag =
    /// Bezugstag. Hat der alte Saldo den Tag schon enthalten — <paramref name="legacyLastUpdated"/> liegt in
    /// <paramref name="timeZone"/> auf dem Bezugstag, der Tag hat abgeschlossene Arbeit und jedes ihrer Enden liegt
    /// ≤ <paramref name="legacyLastUpdated"/> (Regel <c>dailyAlreadyStored</c> der Dashboards) —, wird der Tagesanteil nach
    /// der neuen Regel abgezogen, sonst bleibt der alte Saldo. Ergebnis kaufmännisch auf ganze Minuten. Damit ist der Saldo
    /// am Umstellungstag unverändert. <paramref name="legacyMinutes"/> <c>null</c> = kein <c>overtime/balance</c> (0).
    /// <paramref name="settings"/> = Einstellungen bei der Umstellung (erster Eintrag der Soll-Historie).
    /// </summary>
    public static OvertimeActivation Activate(
        IReadOnlyList<WorkEntryDto> entries,
        int? legacyMinutes,
        DateTimeOffset? legacyLastUpdated,
        DateOnly activationDate,
        TimeZoneInfo timeZone,
        SettingsDto settings)
    {
        var legacy = legacyMinutes ?? 0;
        var dayEntries = entries.Where(e => EntryDays.Of(e) == activationDate).ToList();
        var closedWork = dayEntries.Where(IsClosedWork).ToList();

        var included = false;
        if (legacyLastUpdated is { } l && closedWork.Count > 0)
        {
            var local = TimeZoneInfo.ConvertTime(l, timeZone);
            included = DateOnly.FromDateTime(local.DateTime) == activationDate
                && closedWork.All(e => e.WorkEnd!.Value <= l);
        }

        var startMs = legacy * MinuteMs - (included ? DayOvertimeMs(dayEntries, activationDate, settings) : 0);
        var startMinutes = (int)Math.Round((decimal)startMs / MinuteMs, MidpointRounding.AwayFromZero);
        return new OvertimeActivation(activationDate, startMinutes, startMinutes - legacy, included);
    }

    /// <summary>
    /// Überstunden eines Kalendertags nach der Saldo-Regel (siehe Klassenbeschreibung). <paramref name="dayEntries"/> sind
    /// alle Einträge dieses Tags; <paramref name="settings"/> die an diesem Tag gültigen Einstellungen.
    /// </summary>
    public static long DayOvertimeMs(IEnumerable<WorkEntryDto> dayEntries, DateOnly day, SettingsDto settings)
    {
        var daily = ReportCalculator.DailyTargetMs(settings);
        var list = dayEntries.ToList();
        var absences = list.Where(e => e.Type != "work").ToList();
        var work = list.Where(IsClosedWork).ToList();

        var hasAbsence = absences.Count > 0;
        var target = hasAbsence || (work.Count > 0 && settings.Workdays.Contains(IsoDow(day))) ? daily : 0;
        var net = work.Sum(e => (long)(e.WorkEnd!.Value - e.WorkStart!.Value).TotalMilliseconds - ClosedBreakMs(e));
        var manual = absences.Concat(work).Sum(e => (e.ManualOvertimeMinutes ?? 0) * MinuteMs);

        return (hasAbsence ? daily : 0) + net - target + manual;
    }

    /// <summary>
    /// Einstellungen für das Soll an <paramref name="day"/>: der jüngste Eintrag der Soll-Historie mit <c>From ≤ day</c>;
    /// liegt der Tag vor dem ersten Eintrag, der früheste; ohne Historie <paramref name="fallback"/>.
    /// </summary>
    public static SettingsDto SettingsAt(IReadOnlyList<TargetPeriod> history, DateOnly day, SettingsDto fallback)
    {
        if (history.Count == 0) return fallback;
        var ordered = history.OrderBy(p => p.From).ToList();
        var period = ordered.LastOrDefault(p => p.From <= day) ?? ordered[0];
        return new SettingsDto { WeeklyTargetHours = period.WeeklyTargetHours, Workdays = period.Workdays };
    }

    private static bool IsClosedWork(WorkEntryDto e) => e.Type == "work" && e.WorkStart is not null && e.WorkEnd is not null;

    private static bool IsOpenWork(WorkEntryDto e) => e.Type == "work" && e.WorkStart is not null && e.WorkEnd is null;

    private static long ClosedBreakMs(WorkEntryDto e) =>
        e.Breaks.Where(b => b.End is not null).Sum(b => (long)(b.End!.Value - b.Start).TotalMilliseconds);

    private static bool SameMonth(DateOnly d, DateOnly monthStart) => d.Year == monthStart.Year && d.Month == monthStart.Month;

    private static int IsoDow(DateOnly d) => d.DayOfWeek == DayOfWeek.Sunday ? 7 : (int)d.DayOfWeek;
}

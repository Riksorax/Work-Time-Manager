namespace WorkTimeManager.Api.Domain;

/// <summary>
/// Steuerung der Umstellung auf den neuen Gleitzeit-Saldo (#536, Plan 0.1), gelesen aus
/// <c>server_config/overtime_ledger</c>. <see cref="Disabled"/> gilt, wenn das Dokument fehlt.
/// </summary>
public sealed record OvertimeLedgerConfig(bool Enabled, IReadOnlySet<string> TesterUids, DateOnly? ActiveFrom)
{
    public const string SourceTester = "tester";
    public const string SourceRollout = "rollout";

    /// <summary>Kein Steuerdokument: niemand stellt um, das Backend verhält sich wie vor #536.</summary>
    public static readonly OvertimeLedgerConfig Disabled = new(false, new HashSet<string>(StringComparer.Ordinal), null);

    /// <summary>
    /// Berechtigung zur Umstellung am Bezugstag <paramref name="referenceDate"/> des Clients: <c>enabled</c> und
    /// (<paramref name="uid"/> in <c>testerUids</c> oder Bezugstag ≥ <c>activeFrom</c>). Ergebnis ist die Quelle für
    /// <c>ledger.source</c> (<see cref="SourceTester"/> vor <see cref="SourceRollout"/>) oder <c>null</c> (nicht berechtigt).
    /// </summary>
    public string? SourceFor(string uid, DateOnly referenceDate)
    {
        if (!Enabled) return null;
        if (TesterUids.Contains(uid)) return SourceTester;
        if (ActiveFrom is { } from && referenceDate >= from) return SourceRollout;
        return null;
    }
}

/// <summary>
/// Geprüfte Eingabe einer Korrekturbuchung (#536, Plan 1.3): genau eins von <paramref name="AmountMs"/> und
/// <paramref name="TargetBalanceMs"/> ist gesetzt, <paramref name="Note"/> getrimmt oder <c>null</c>.
/// </summary>
public sealed record OvertimeCorrectionInput(DateOnly Date, long? AmountMs, long? TargetBalanceMs, string? Note);

/// <summary>Reine Regeln rund um das <c>overtime/ledger</c>-Dokument (#536), ohne Firestore.</summary>
public static class OvertimeLedgerRules
{
    /// <summary>Höchstens so viele Korrekturen je Profil (Plan 1.1; weit unter dem 1-MiB-Dokumentlimit).</summary>
    public const int MaxCorrections = 500;

    /// <summary>Größter Betrag einer Korrektur und größtes |targetBalanceMs| in Minuten (Plan 1.3).</summary>
    public const int MaxCorrectionMinutes = 100_000;

    /// <summary>Höchstlänge der Notiz nach dem Trimmen (UTF-16-Zeichen).</summary>
    public const int MaxNoteLength = 200;

    private const long MinuteMs = 60_000L;

    /// <summary>Ganze Minuten im erlaubten Bereich (Vielfaches von 60 000 ms, |Wert| ≤ 100 000 min).</summary>
    public static bool IsValidCorrectionMs(long ms) =>
        ms % MinuteMs == 0 && Math.Abs(ms) <= MaxCorrectionMinutes * MinuteMs;

    /// <summary>
    /// „Saldo anpassen“ (Entscheidung 2): zu buchender Betrag <c>Ziel − Saldo</c>, kaufmännisch auf ganze Minuten gerundet
    /// (der Saldo selbst ist nur bei minutengenauen Zeiten ein Vielfaches von 60 000 ms).
    /// </summary>
    public static long DifferenceToTarget(long targetBalanceMs, long balanceMs) =>
        (long)Math.Round((decimal)(targetBalanceMs - balanceMs) / MinuteMs, MidpointRounding.AwayFromZero) * MinuteMs;

    /// <summary>
    /// Soll-Historie nach einer Einstellungsänderung (Plan 1.5, F3). Die neuen Werte gelten ab <paramref name="from"/>
    /// (vor dem Stichtag: ab dem Stichtag). Einträge ab diesem Tag fallen weg (die neue Einstellung ist die aktuelle);
    /// gleicht sie dem davor gültigen Eintrag, entsteht kein neuer Eintrag. Arbeitstage werden sortiert verglichen und
    /// gespeichert. Ergebnis aufsteigend nach <c>From</c>.
    /// </summary>
    public static IReadOnlyList<TargetPeriod> ApplyTargetChange(
        IReadOnlyList<TargetPeriod> history, DateOnly startDate, DateOnly from, double weeklyTargetHours,
        IReadOnlyList<int> workdays)
    {
        var effective = from < startDate ? startDate : from;
        var kept = history.Where(p => p.From < effective).OrderBy(p => p.From).ToList();
        var period = new TargetPeriod(effective, weeklyTargetHours, workdays.Order().ToList());
        if (kept.Count == 0 || !SameTarget(kept[^1], period)) kept.Add(period);
        return kept;
    }

    /// <summary>Gleiche Soll-Historie (Tag, Wochenstunden, Arbeitstage als Menge, Reihenfolge der Einträge nach Tag).</summary>
    public static bool SameHistory(IReadOnlyList<TargetPeriod> a, IReadOnlyList<TargetPeriod> b)
    {
        if (a.Count != b.Count) return false;
        var left = a.OrderBy(p => p.From).ToList();
        var right = b.OrderBy(p => p.From).ToList();
        return left.Zip(right).All(x => x.First.From == x.Second.From && SameTarget(x.First, x.Second));
    }

    private static bool SameTarget(TargetPeriod a, TargetPeriod b) =>
        a.WeeklyTargetHours.Equals(b.WeeklyTargetHours) && a.Workdays.Order().SequenceEqual(b.Workdays.Order());
}

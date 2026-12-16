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

/// <summary>Reine Regeln rund um das <c>overtime/ledger</c>-Dokument (#536), ohne Firestore.</summary>
public static class OvertimeLedgerRules
{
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

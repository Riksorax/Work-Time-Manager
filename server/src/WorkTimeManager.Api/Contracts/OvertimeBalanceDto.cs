namespace WorkTimeManager.Api.Contracts;

/// <summary>
/// Antwort von <c>GET /api/overtime/balance</c> (#536, Plan 1.3). Dauern in ms, Kalendertage als <c>yyyy-MM-dd</c>.
/// Im Modus <c>legacy</c> ist <see cref="BalanceMs"/> der gespeicherte Saldo aus <c>overtime/balance</c> und die
/// Ledger-Felder sind leer; im Modus <c>ledger</c> rechnet das Backend den Saldo bei jedem Abruf neu.
/// Felder nur hinzufügen, nie umdeuten.
/// </summary>
public sealed record OvertimeBalanceDto
{
    public const string ModeLegacy = "legacy";
    public const string ModeLedger = "ledger";

    /// <summary><c>legacy</c> oder <c>ledger</c>.</summary>
    public required string Mode { get; init; }

    /// <summary>Bezugstag (Echo der Anfrage).</summary>
    public required string Date { get; init; }

    /// <summary>Saldo am Ende des Bezugstags.</summary>
    public long BalanceMs { get; init; }

    /// <summary>Beitrag des Bezugstags (0: kein oder offener Eintrag; legacy immer 0).</summary>
    public long ReferenceDayMs { get; init; }

    /// <summary>Stichtag (nur ledger).</summary>
    public string? StartDate { get; init; }

    /// <summary>Startwert (nur ledger).</summary>
    public long? StartBalanceMs { get; init; }

    /// <summary>Summe der Korrekturen bis zum Bezugstag (legacy 0).</summary>
    public long CorrectionsMs { get; init; }

    /// <summary>Offene Arbeitseinträge ab Stichtag bis zum Bezugstag; zählen (noch) nicht (legacy leer).</summary>
    public IReadOnlyList<string> OpenEntryDates { get; init; } = Array.Empty<string>();

    /// <summary>Verlauf je Kalendermonat vom Stichtag-Monat bis zum Monat des Bezugstags (legacy leer).</summary>
    public IReadOnlyList<OvertimeBalanceMonthDto> Months { get; init; } = Array.Empty<OvertimeBalanceMonthDto>();

    /// <summary>Nur legacy: <c>lastUpdated</c> aus <c>overtime/balance</c>; ledger <c>null</c>.</summary>
    public DateTimeOffset? LastUpdated { get; init; }
}

/// <summary>Saldo-Verlauf eines Kalendermonats (<c>yyyy-MM</c>).</summary>
public sealed record OvertimeBalanceMonthDto(string Month, long OvertimeMs, long CorrectionsMs, long EndBalanceMs);

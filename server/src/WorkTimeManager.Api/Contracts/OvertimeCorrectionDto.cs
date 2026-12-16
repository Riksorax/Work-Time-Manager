namespace WorkTimeManager.Api.Contracts;

/// <summary>
/// Korrekturbuchung des Gleitzeit-Saldos (#536, Entscheidung 2, Plan 1.3) in <c>GET/POST /api/overtime/corrections</c>.
/// Betrag in ms (ganze Minuten, darf negativ sein), <see cref="Date"/> als Kalendertag <c>yyyy-MM-dd</c>.
/// </summary>
public sealed record OvertimeCorrectionDto(
    string Id, string Date, long AmountMs, string? Note, DateTimeOffset CreatedAt);

/// <summary>
/// Body von <c>POST /api/overtime/corrections</c>: <see cref="Date"/> Pflicht, <b>genau eins</b> von
/// <see cref="AmountMs"/> (Betrag buchen) und <see cref="TargetBalanceMs"/> („Saldo anpassen“: das Backend bucht die
/// Differenz zum Saldo am Ende von <see cref="Date"/>), <see cref="Note"/> optional. Geprüft in
/// <c>OvertimeCorrectionRequest</c>.
/// </summary>
public sealed record CreateOvertimeCorrectionDto
{
    public string? Date { get; init; }
    public long? AmountMs { get; init; }
    public long? TargetBalanceMs { get; init; }
    public string? Note { get; init; }
}

/// <summary>
/// Antwort von <c>POST /api/overtime/corrections</c>: die angelegte Buchung (<c>null</c>, wenn „Saldo anpassen“ eine
/// Differenz von 0 ergab und nichts gebucht wurde) und der Saldo zum <c>date</c> der Anfrage nach der Buchung.
/// </summary>
public sealed record OvertimeCorrectionResultDto(OvertimeCorrectionDto? Correction, OvertimeBalanceDto Balance);

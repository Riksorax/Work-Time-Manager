using System.Text.Json;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore;

namespace WorkTimeManager.Api.Endpoints;

/// <summary>Fehler der Korrektur-Endpunkte (#536, Problem-Details mit <c>code</c> und bei 400 <c>field</c>).</summary>
internal sealed record OvertimeCorrectionError(string Code, string? Field, string Message)
{
    public const string InvalidJson = "invalid_json";
    public const string UnknownField = "unknown_field";
    public const string InvalidDate = "invalid_date";
    public const string InvalidAmount = "invalid_amount";
    public const string InvalidNote = "invalid_note";
    public const string BeforeStart = "before_start";
    public const string TooManyCorrections = "too_many_corrections";
    public const string LedgerInactive = "ledger_inactive";
    public const string NotFound = "not_found";
    public const string ConcurrentUpdate = "concurrent_update";
}

/// <summary>
/// Liest und prüft den Body von <c>POST /api/overtime/corrections</c> (#536, Plan 1.3), ohne Firestore. Regeln: JSON-Objekt,
/// Feldnamen ohne Beachtung der Groß-/Kleinschreibung, unbekannte Felder 400; <c>date</c> Pflicht (<c>yyyy-MM-dd</c>,
/// 2000–2100); <b>genau eins</b> von <c>amountMs</c>/<c>targetBalanceMs</c> (<c>null</c> = nicht gesetzt), ganze Minuten,
/// |Wert| ≤ 100 000 min, <c>amountMs</c> ≠ 0; <c>note</c> Text oder <c>null</c>, getrimmt ≤ 200 Zeichen, leer = ohne Notiz.
/// Was das Ledger braucht (Stichtag, Grenze von 500, Differenz) prüft <see cref="OvertimeBalanceService"/>.
/// </summary>
internal static class OvertimeCorrectionRequest
{
    private const string DateField = "date";
    private const string AmountField = "amountMs";
    private const string TargetField = "targetBalanceMs";
    private const string NoteField = "note";

    private static readonly string[] KnownFields = [DateField, AmountField, TargetField, NoteField];

    public static OvertimeCorrectionError? TryParse(string json, out OvertimeCorrectionInput? input)
    {
        input = null;
        try
        {
            using var document = JsonDocument.Parse(json);
            return TryParse(document.RootElement, out input);
        }
        catch (JsonException)
        {
            return new OvertimeCorrectionError(OvertimeCorrectionError.InvalidJson, null, "Body muss ein JSON-Objekt sein.");
        }
    }

    private static OvertimeCorrectionError? TryParse(JsonElement root, out OvertimeCorrectionInput? input)
    {
        input = null;
        if (root.ValueKind != JsonValueKind.Object)
            return new OvertimeCorrectionError(OvertimeCorrectionError.InvalidJson, null, "Body muss ein JSON-Objekt sein.");

        var values = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var property in root.EnumerateObject())
        {
            var known = KnownFields.FirstOrDefault(f => string.Equals(f, property.Name, StringComparison.OrdinalIgnoreCase));
            if (known is null)
                return new OvertimeCorrectionError(
                    OvertimeCorrectionError.UnknownField, property.Name, $"Unbekanntes Feld '{property.Name}'.");
            if (property.Value.ValueKind != JsonValueKind.Null) values[known] = property.Value;
        }

        if (!values.TryGetValue(DateField, out var dateValue)
            || dateValue.ValueKind != JsonValueKind.String
            || dateValue.GetString() is not { } dateText
            || !FirestoreMappings.IsValidEffectiveDate(dateText))
            return new OvertimeCorrectionError(
                OvertimeCorrectionError.InvalidDate, DateField, "date muss ein Kalendertag yyyy-MM-dd (2000-2100) sein.");

        var hasAmount = values.TryGetValue(AmountField, out var amountValue);
        var hasTarget = values.TryGetValue(TargetField, out var targetValue);
        if (hasAmount == hasTarget)
            return new OvertimeCorrectionError(
                OvertimeCorrectionError.InvalidAmount, null, "Genau eins von amountMs und targetBalanceMs muss gesetzt sein.");

        long? amount = null, target = null;
        if (hasAmount)
        {
            if (!TryReadMs(amountValue, out var ms) || ms == 0)
                return InvalidAmount(AmountField, "amountMs muss ganze Minuten ≠ 0 und höchstens 100 000 min betragen.");
            amount = ms;
        }
        else
        {
            if (!TryReadMs(targetValue, out var ms))
                return InvalidAmount(TargetField, "targetBalanceMs muss ganze Minuten und höchstens 100 000 min betragen.");
            target = ms;
        }

        string? note = null;
        if (values.TryGetValue(NoteField, out var noteValue))
        {
            if (noteValue.ValueKind != JsonValueKind.String)
                return InvalidNote();
            note = noteValue.GetString()!.Trim();
            if (note.Length > OvertimeLedgerRules.MaxNoteLength) return InvalidNote();
            if (note.Length == 0) note = null;
        }

        input = new OvertimeCorrectionInput(FirestoreMappings.ParseDay(dateText)!.Value, amount, target, note);
        return null;
    }

    private static bool TryReadMs(JsonElement value, out long ms)
    {
        ms = 0;
        return value.ValueKind == JsonValueKind.Number
            && value.TryGetInt64(out ms)
            && OvertimeLedgerRules.IsValidCorrectionMs(ms);
    }

    private static OvertimeCorrectionError InvalidAmount(string field, string message) =>
        new(OvertimeCorrectionError.InvalidAmount, field, message);

    private static OvertimeCorrectionError InvalidNote() =>
        new(OvertimeCorrectionError.InvalidNote, NoteField, "note muss ein Text mit höchstens 200 Zeichen sein.");
}

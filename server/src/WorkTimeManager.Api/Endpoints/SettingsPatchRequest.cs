using System.Reflection;
using System.Text.Json;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Firestore;

namespace WorkTimeManager.Api.Endpoints;

/// <summary>Fehler eines <c>PATCH /api/settings</c>-Bodys (400, Problem-Details mit <c>code</c> und <c>field</c>).</summary>
internal sealed record SettingsPatchError(string Code, string? Field, string Message)
{
    public const string InvalidJson = "invalid_json";
    public const string UnknownField = "unknown_field";
    public const string InvalidValue = "invalid_value";
    public const string EmptyPatch = "empty_patch";
}

/// <summary>
/// Liest und prüft den Body von <c>PATCH /api/settings</c> (#597), ohne Firestore. Regeln:
/// Body ist ein JSON-Objekt; unbekannte Felder ergeben 400; <c>null</c> gilt als nicht gesetzt;
/// jedes gesetzte Feld wird einzeln geprüft; ohne mindestens ein gesetztes Einstellungsfeld
/// (<c>effectiveDate</c> allein zählt nicht) ist der Patch leer (400).
/// </summary>
internal static class SettingsPatchRequest
{
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web);

    /// <summary>Erlaubte Feldnamen (camelCase, ohne Beachtung der Groß-/Kleinschreibung wie beim PUT).</summary>
    internal static readonly IReadOnlySet<string> KnownFields = typeof(SettingsPatchDto)
        .GetProperties(BindingFlags.Public | BindingFlags.Instance)
        .Select(p => JsonNamingPolicy.CamelCase.ConvertName(p.Name))
        .ToHashSet(StringComparer.OrdinalIgnoreCase);

    public static SettingsPatchError? TryParse(string json, out SettingsPatchDto? patch)
    {
        patch = null;
        try
        {
            using var document = JsonDocument.Parse(json);
            return TryParse(document.RootElement, out patch);
        }
        catch (JsonException)
        {
            return new SettingsPatchError(SettingsPatchError.InvalidJson, null, "Body muss ein JSON-Objekt sein.");
        }
    }

    public static SettingsPatchError? TryParse(JsonElement root, out SettingsPatchDto? patch)
    {
        patch = null;
        if (root.ValueKind != JsonValueKind.Object)
            return new SettingsPatchError(SettingsPatchError.InvalidJson, null, "Body muss ein JSON-Objekt sein.");

        foreach (var property in root.EnumerateObject())
        {
            if (!KnownFields.Contains(property.Name))
                return new SettingsPatchError(
                    SettingsPatchError.UnknownField, property.Name, $"Unbekanntes Feld '{property.Name}'.");
        }

        try
        {
            patch = root.Deserialize<SettingsPatchDto>(JsonOptions)!;
        }
        catch (JsonException ex)
        {
            var field = FieldFromPath(ex.Path);
            return new SettingsPatchError(
                SettingsPatchError.InvalidValue, field, $"Feld '{field}' hat einen ungültigen Typ oder Wert.");
        }

        var error = Validate(patch);
        if (error is not null) patch = null;
        return error;
    }

    /// <summary>Prüft jedes gesetzte Feld; Regeln wie <c>PUT</c> plus Wertebereiche (#597).</summary>
    public static SettingsPatchError? Validate(SettingsPatchDto patch)
    {
        if (patch.WeeklyTargetHours is { } hours && !FirestoreMappings.IsValidWeeklyTargetHours(hours))
            return Invalid("weeklyTargetHours", "weeklyTargetHours muss zwischen 0 und 168 liegen.");
        if (patch.Workdays is { } workdays && !FirestoreMappings.IsValidWorkdays(workdays))
            return Invalid("workdays", "workdays muss mindestens einen Wochentag 1-7 ohne Duplikate enthalten.");
        if (patch.NotificationTime is { } time && !FirestoreMappings.IsValidNotificationTime(time))
            return Invalid("notificationTime", "notificationTime muss im Format HH:mm (00:00-23:59) sein.");
        if (patch.NotificationDays is { } days && !FirestoreMappings.IsValidNotificationDays(days))
            return Invalid("notificationDays", "notificationDays darf nur Wochentage 1-7 ohne Duplikate enthalten.");
        if (!FirestoreMappings.IsValidVacationDays(patch.VacationDaysPerYear))
            return Invalid("vacationDaysPerYear", "vacationDaysPerYear muss zwischen 0 und 366 liegen.");
        if (!FirestoreMappings.IsValidBundesland(patch.Bundesland))
            return Invalid("bundesland", "bundesland muss einer der 16 Bundesland-Werte, leer oder nicht gesetzt sein.");
        if (patch.EffectiveDate is { } date && !FirestoreMappings.IsValidEffectiveDate(date))
            return Invalid("effectiveDate", "effectiveDate muss ein Kalendertag yyyy-MM-dd (2000-2100) sein.");

        if (FirestoreMappings.SettingsPatchFields(patch).Count == 0)
            return new SettingsPatchError(
                SettingsPatchError.EmptyPatch, null, "Der Patch enthält kein Einstellungsfeld.");
        return null;
    }

    private static SettingsPatchError Invalid(string field, string message) =>
        new(SettingsPatchError.InvalidValue, field, message);

    /// <summary><c>$.workdays[0]</c> → <c>workdays</c>.</summary>
    private static string? FieldFromPath(string? path)
    {
        if (string.IsNullOrEmpty(path) || !path.StartsWith("$.", StringComparison.Ordinal)) return null;
        var rest = path[2..];
        var end = rest.IndexOfAny(['.', '[']);
        return end < 0 ? rest : rest[..end];
    }
}

using System.Globalization;
using Google.Cloud.Firestore;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Firestore;

/// <summary>Konvertierung zwischen Firestore-Dokumenten und API-DTOs (Flutter-kompatibel).</summary>
internal static class FirestoreMappings
{
    // ── Work Entry ──────────────────────────────────────────────────────────

    public static WorkEntryDto ToDto(DayData day, string id) => new()
    {
        Id = id,
        Date = day.Date.ToDateTimeOffset(),
        WorkStart = day.WorkStart?.ToDateTimeOffset(),
        WorkEnd = day.WorkEnd?.ToDateTimeOffset(),
        Type = day.Type,
        IsManuallyEntered = day.IsManuallyEntered,
        ManualOvertimeMinutes = day.ManualOvertimeMinutes,
        Description = day.Description,
        IsHomeOffice = day.IsHomeOffice ?? false,
        WorkLocations = (IReadOnlyList<string>?)day.WorkLocations ?? Array.Empty<string>(),
        Breaks = day.Breaks.Select(ToDto).ToList(),
    };

    /// <summary>
    /// Feldpfade (<c>days.{dayKey}.{feld}</c>) für <c>SetOptions.MergeFields</c> beim Speichern eines Tages.
    /// <c>isHomeOffice</c> ist nur enthalten, wenn der Client es gesendet hat (<c>true</c>/<c>false</c>);
    /// bei <c>null</c> (alte Clients) bleibt ein gespeicherter Wert unangetastet (MergeAll würde <c>null</c>
    /// schreiben). Siehe #277.
    /// </summary>
    public static string[] DayMergeFields(WorkEntryDto dto, string dayKey)
    {
        var fields = new List<string>
        {
            "date", "workStart", "workEnd", "type", "isManuallyEntered",
            "manualOvertimeMinutes", "description", "breaks",
        };
        if (dto.IsHomeOffice is not null) fields.Add("isHomeOffice");
        if (dto.WorkLocations is not null) fields.Add("workLocations"); // [] = löschen (siehe IsWorkLocationsDelete)
        return fields.Select(f => $"days.{dayKey}.{f}").ToArray();
    }

    /// <summary>Maximale Anzahl Arbeitsorte je Tag (#526).</summary>
    public const int MaxWorkLocations = 5;

    /// <summary>Maximale Länge eines Arbeitsorts nach dem Trimmen (#526).</summary>
    public const int MaxWorkLocationLength = 60;

    /// <summary>
    /// Trimmt die Orte und verwirft Duplikate (ohne Beachtung der Groß-/Kleinschreibung, der erste
    /// bleibt, Reihenfolge bleibt). <c>null</c> bleibt <c>null</c>. Leere Einträge werden hier nicht
    /// entfernt, sondern von <see cref="IsValidWorkLocations"/> abgelehnt (#526).
    /// </summary>
    public static List<string>? NormalizeWorkLocations(IReadOnlyList<string>? locations)
    {
        if (locations is null) return null;
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result = new List<string>();
        foreach (var location in locations)
        {
            var trimmed = (location ?? string.Empty).Trim();
            if (seen.Add(trimmed)) result.Add(trimmed);
        }
        return result;
    }

    /// <summary>
    /// Gültige Arbeitsorte: <c>null</c>, <c>[]</c> oder höchstens 5 Einträge (nach Trimmen und
    /// Duplikat-Entfernung), keiner leer, keiner länger als 60 Zeichen (nach Trimmen) (#526).
    /// </summary>
    public static bool IsValidWorkLocations(IReadOnlyList<string>? locations)
    {
        var normalized = NormalizeWorkLocations(locations);
        if (normalized is null) return true;
        if (normalized.Any(l => l.Length == 0 || l.Length > MaxWorkLocationLength)) return false;
        return normalized.Count <= MaxWorkLocations;
    }

    /// <summary>PUT mit <c>workLocations: []</c> = gespeichertes Feld entfernen (#526).</summary>
    public static bool IsWorkLocationsDelete(WorkEntryDto dto) => dto.WorkLocations is { Count: 0 };

    private static BreakDto ToDto(BreakData b) => new()
    {
        Id = b.Id,
        Name = b.Name,
        IsAutomatic = b.IsAutomatic,
        Start = b.Start.ToDateTimeOffset(),
        End = b.End?.ToDateTimeOffset(),
    };

    public static DayData ToDocument(WorkEntryDto dto) => new()
    {
        Date = Timestamp.FromDateTimeOffset(dto.Date.ToUniversalTime()),
        WorkStart = ToTimestamp(dto.WorkStart),
        WorkEnd = ToTimestamp(dto.WorkEnd),
        Type = dto.Type,
        IsManuallyEntered = dto.IsManuallyEntered,
        ManualOvertimeMinutes = dto.ManualOvertimeMinutes,
        Description = dto.Description,
        IsHomeOffice = dto.IsHomeOffice,
        WorkLocations = NormalizeWorkLocations(dto.WorkLocations) is { Count: > 0 } locations ? locations : null,
        Breaks = dto.Breaks.Select(ToDocument).ToList(),
    };

    private static BreakData ToDocument(BreakDto b) => new()
    {
        Id = b.Id,
        Name = b.Name,
        IsAutomatic = b.IsAutomatic,
        Start = Timestamp.FromDateTimeOffset(b.Start.ToUniversalTime()),
        End = ToTimestamp(b.End),
    };

    // ── Overtime ────────────────────────────────────────────────────────────

    public static OvertimeDto ToDto(OvertimeDocument doc) => new()
    {
        Minutes = doc.Minutes,
        LastUpdated = doc.LastUpdated?.ToDateTimeOffset(),
    };

    // ── Overtime-Ledger (#536) ──────────────────────────────────────────────

    private const long MinuteMs = 60_000L;

    /// <summary>Kalendertag <c>yyyy-MM-dd</c> (Format der Leitung und des Ledgers).</summary>
    public static string DayString(DateOnly day) => day.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    /// <summary>Liest einen Kalendertag <c>yyyy-MM-dd</c>; sonst <c>null</c>.</summary>
    public static DateOnly? ParseDay(string? value) =>
        DateOnly.TryParseExact(value, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var day)
            ? day
            : null;

    /// <summary>
    /// Fachliche Felder des Ledgers für <see cref="Domain.OvertimeBalanceCalculator"/>. Korrekturen und Soll-Einträge mit
    /// ungültigem Tag werden übersprungen (das Backend schreibt sie nie so). Ungültiger Stichtag: Ausnahme.
    /// </summary>
    public static Domain.OvertimeLedger ToDomain(OvertimeLedgerDocument doc)
    {
        var start = ParseDay(doc.StartDate)
            ?? throw new InvalidOperationException($"overtime/ledger: ungültiger startDate '{doc.StartDate}'.");
        var corrections = (doc.Corrections ?? new())
            .Where(kvp => kvp.Value is not null && ParseDay(kvp.Value.Date) is not null)
            .Select(kvp => new Domain.OvertimeCorrection(
                kvp.Key, ParseDay(kvp.Value.Date)!.Value, kvp.Value.Minutes * MinuteMs, kvp.Value.Note))
            .ToList();
        return new Domain.OvertimeLedger(start, doc.StartMinutes * MinuteMs, corrections, ToDomain(doc.TargetHistory));
    }

    /// <summary>Soll-Historie aus dem Dokument (ungültige Einträge übersprungen), aufsteigend nach Tag.</summary>
    public static IReadOnlyList<Domain.TargetPeriod> ToDomain(IEnumerable<TargetPeriodData>? history) =>
        (history ?? Enumerable.Empty<TargetPeriodData>())
            .Where(p => p is not null && ParseDay(p.From) is not null)
            .Select(p => new Domain.TargetPeriod(
                ParseDay(p.From)!.Value, p.WeeklyTargetHours, (IReadOnlyList<int>?)p.Workdays ?? Array.Empty<int>()))
            .OrderBy(p => p.From)
            .ToList();

    /// <summary>Soll-Historie als Firestore-Liste (<c>overtime/ledger.targetHistory</c>).</summary>
    public static List<TargetPeriodData> ToDocument(IEnumerable<Domain.TargetPeriod> history) =>
        history.OrderBy(p => p.From)
            .Select(p => new TargetPeriodData
            {
                From = DayString(p.From),
                WeeklyTargetHours = p.WeeklyTargetHours,
                Workdays = p.Workdays.ToList(),
            })
            .ToList();

    /// <summary>
    /// Neues Ledger bei der Umstellung (Plan 2.4): Startwert und Stichtag aus <paramref name="activation"/>, alter Saldo
    /// als Nachweis, erster Eintrag der Soll-Historie = <paramref name="settings"/> ab dem Stichtag, keine Korrekturen.
    /// </summary>
    public static OvertimeLedgerDocument ToLedgerDocument(
        Domain.OvertimeActivation activation, OvertimeDto legacy, SettingsDto settings, string source,
        DateTimeOffset activatedAt) => new()
    {
        Version = OvertimeLedgerDocument.CurrentVersion,
        StartDate = DayString(activation.StartDate),
        StartMinutes = activation.StartMinutes,
        ActivatedAt = Timestamp.FromDateTimeOffset(activatedAt.ToUniversalTime()),
        LegacyMinutes = legacy.Minutes,
        LegacyLastUpdated = ToTimestamp(legacy.LastUpdated),
        StartAdjustmentMinutes = activation.StartAdjustmentMinutes,
        Source = source,
        Corrections = new(),
        TargetHistory = ToDocument(
            [new Domain.TargetPeriod(activation.StartDate, settings.WeeklyTargetHours, settings.Workdays.Order().ToList())]),
    };

    /// <summary>
    /// Korrekturen für <c>GET /api/overtime/corrections</c>: absteigend nach <c>date</c>, dann <c>createdAt</c>, dann ID
    /// (stabil). Einträge mit ungültigem Tag werden wie in <see cref="ToDomain(OvertimeLedgerDocument)"/> übersprungen.
    /// </summary>
    public static IReadOnlyList<OvertimeCorrectionDto> ToCorrectionDtos(OvertimeLedgerDocument doc) =>
        (doc.Corrections ?? new())
            .Where(kvp => kvp.Value is not null && ParseDay(kvp.Value.Date) is not null)
            .Select(kvp => ToDto(kvp.Key, kvp.Value))
            .OrderByDescending(c => c.Date, StringComparer.Ordinal)
            .ThenByDescending(c => c.CreatedAt)
            .ThenBy(c => c.Id, StringComparer.Ordinal)
            .ToList();

    public static OvertimeCorrectionDto ToDto(string id, OvertimeCorrectionData data) =>
        new(id, data.Date, data.Minutes * MinuteMs, data.Note, data.CreatedAt.ToDateTimeOffset());

    /// <summary>Neue Korrektur (<paramref name="amountMs"/> ganze Minuten, vom Aufrufer geprüft).</summary>
    public static OvertimeCorrectionData ToCorrectionData(
        DateOnly date, long amountMs, string? note, DateTimeOffset createdAt) => new()
    {
        Date = DayString(date),
        Minutes = checked((int)(amountMs / MinuteMs)),
        Note = note,
        CreatedAt = Timestamp.FromDateTimeOffset(createdAt.ToUniversalTime()),
    };

    /// <summary>Antwort von <c>GET /api/overtime/balance</c> im Modus <c>ledger</c>.</summary>
    public static OvertimeBalanceDto ToDto(Domain.OvertimeBalanceResult result) => new()
    {
        Mode = OvertimeBalanceDto.ModeLedger,
        Date = DayString(result.Date),
        BalanceMs = result.BalanceMs,
        ReferenceDayMs = result.ReferenceDayMs,
        StartDate = DayString(result.StartDate),
        StartBalanceMs = result.StartBalanceMs,
        CorrectionsMs = result.CorrectionsMs,
        OpenEntryDates = result.OpenEntryDates.Select(DayString).ToList(),
        Months = result.Months
            .Select(m => new OvertimeBalanceMonthDto(m.Month, m.OvertimeMs, m.CorrectionsMs, m.EndBalanceMs))
            .ToList(),
        LastUpdated = null,
    };

    /// <summary>Antwort von <c>GET /api/overtime/balance</c> im Modus <c>legacy</c> (gespeicherter Saldo).</summary>
    public static OvertimeBalanceDto ToLegacyBalanceDto(OvertimeDto legacy, DateOnly date) => new()
    {
        Mode = OvertimeBalanceDto.ModeLegacy,
        Date = DayString(date),
        BalanceMs = legacy.Minutes * MinuteMs,
        ReferenceDayMs = 0,
        StartDate = null,
        StartBalanceMs = null,
        CorrectionsMs = 0,
        LastUpdated = legacy.LastUpdated,
    };

    /// <summary>
    /// <c>GET /api/overtime</c> nach der Umstellung (Plan 1.3, F9): Saldo kaufmännisch auf Minuten, <c>lastUpdated</c> =
    /// spätestes <c>workEnd</c> der gezählten Arbeitseinträge, sonst der Zeitpunkt der Umstellung.
    /// </summary>
    public static OvertimeDto ToOvertimeDto(Domain.OvertimeBalanceResult result, DateTimeOffset activatedAt) => new()
    {
        Minutes = (int)Math.Round((decimal)result.BalanceMs / MinuteMs, MidpointRounding.AwayFromZero),
        LastUpdated = result.LastCountedWorkEnd ?? activatedAt,
    };

    /// <summary>
    /// Steuerdokument <c>server_config/overtime_ledger</c> (Plan 0.1) aus den Rohfeldern. Fehlt es (<c>null</c>), gilt
    /// <see cref="Domain.OvertimeLedgerConfig.Disabled"/>. <c>enabled</c> zählt nur als Bool <c>true</c>; <c>testerUids</c>
    /// nur als Liste (Nicht-Strings und leere Einträge werden ignoriert); <c>activeFrom</c> nur als <c>yyyy-MM-dd</c>
    /// (sonst, auch als Timestamp, nicht gesetzt: niemand stellt über den Stichtag um).
    /// </summary>
    public static Domain.OvertimeLedgerConfig ToOvertimeLedgerConfig(IDictionary<string, object>? fields)
    {
        if (fields is null) return Domain.OvertimeLedgerConfig.Disabled;
        var enabled = fields.TryGetValue("enabled", out var e) && e is true;
        var testers = new HashSet<string>(StringComparer.Ordinal);
        if (fields.TryGetValue("testerUids", out var t) && t is System.Collections.IEnumerable list && t is not string)
        {
            foreach (var item in list)
            {
                if (item is string uid && uid.Trim().Length > 0) testers.Add(uid.Trim());
            }
        }
        var activeFrom = fields.TryGetValue("activeFrom", out var a) && a is string s ? ParseDay(s.Trim()) : null;
        return new Domain.OvertimeLedgerConfig(enabled, testers, activeFrom);
    }

    // ── Settings ────────────────────────────────────────────────────────────

    public static SettingsDto ToDto(SettingsDocument doc) => new()
    {
        WeeklyTargetHours = doc.WeeklyTargetHours,
        Workdays = ResolveWorkdays(doc),
        NotificationsEnabled = doc.NotificationsEnabled,
        NotificationTime = doc.NotificationTime,
        NotificationDays = doc.NotificationDays,
        NotifyWorkStart = doc.NotifyWorkStart,
        NotifyWorkEnd = doc.NotifyWorkEnd,
        NotifyBreaks = doc.NotifyBreaks,
        VacationDaysPerYear = doc.VacationDaysPerYear ?? SettingsDto.DefaultVacationDaysPerYear,
        Bundesland = IsValidBundesland(doc.Bundesland) ? NullIfEmpty(doc.Bundesland) : null,
        ShowWorkLocationOnDashboard = doc.ShowWorkLocationOnDashboard ?? SettingsDto.DefaultShowWorkLocationOnDashboard,
        ShowHomeOfficeOnDashboard = doc.ShowHomeOfficeOnDashboard ?? SettingsDto.DefaultShowHomeOfficeOnDashboard,
    };

    public static SettingsDocument ToDocument(SettingsDto dto) => new()
    {
        WeeklyTargetHours = dto.WeeklyTargetHours,
        Workdays = dto.Workdays.ToList(),
        NotificationsEnabled = dto.NotificationsEnabled,
        NotificationTime = dto.NotificationTime,
        NotificationDays = dto.NotificationDays.ToList(),
        NotifyWorkStart = dto.NotifyWorkStart,
        NotifyWorkEnd = dto.NotifyWorkEnd,
        NotifyBreaks = dto.NotifyBreaks,
        VacationDaysPerYear = dto.VacationDaysPerYear,
        Bundesland = NullIfEmpty(dto.Bundesland),
        ShowWorkLocationOnDashboard = dto.ShowWorkLocationOnDashboard,
        ShowHomeOfficeOnDashboard = dto.ShowHomeOfficeOnDashboard,
    };

    /// <summary>
    /// Felder für den Merge-Schreibvorgang. Ist <c>vacationDaysPerYear</c> nicht gesetzt (alter
    /// Client), wird das Feld ausgelassen, damit ein gespeicherter Wert nicht überschrieben wird
    /// (MergeAll würde sonst <c>null</c> schreiben). Siehe #278.
    /// </summary>
    public static string[] SettingsMergeFields(SettingsDto dto)
    {
        var fields = new List<string>
        {
            "weeklyTargetHours", "workdays", "notificationsEnabled", "notificationTime",
            "notificationDays", "notifyWorkStart", "notifyWorkEnd", "notifyBreaks",
        };
        if (dto.VacationDaysPerYear is not null) fields.Add("vacationDaysPerYear");
        if (dto.Bundesland is not null) fields.Add("bundesland"); // "" = löschen (siehe IsBundeslandDelete)
        if (dto.ShowWorkLocationOnDashboard is not null) fields.Add("showWorkLocationOnDashboard");
        if (dto.ShowHomeOfficeOnDashboard is not null) fields.Add("showHomeOfficeOnDashboard");
        return fields.ToArray();
    }

    /// <summary>
    /// Firestore-Felder eines Teil-Updates (<c>PATCH /api/settings</c>, #597): nur die gesetzten
    /// Felder, mit ihren Firestore-Namen. <c>bundesland: ""</c> wird zu <see cref="FieldValue.Delete"/>.
    /// Wird mit <c>SetOptions.MergeAll</c> geschrieben, damit alle anderen Felder unberührt bleiben.
    /// <c>effectiveDate</c> gehört nicht in die Einstellungen (nur Soll-Historie im Ledger, #536).
    /// </summary>
    public static Dictionary<string, object> SettingsPatchFields(SettingsPatchDto patch)
    {
        var fields = new Dictionary<string, object>(StringComparer.Ordinal);
        if (patch.WeeklyTargetHours is { } hours) fields["weeklyTargetHours"] = hours;
        if (patch.Workdays is { } workdays) fields["workdays"] = workdays.ToList();
        if (patch.NotificationsEnabled is { } enabled) fields["notificationsEnabled"] = enabled;
        if (patch.NotificationTime is { } time) fields["notificationTime"] = time;
        if (patch.NotificationDays is { } days) fields["notificationDays"] = days.ToList();
        if (patch.NotifyWorkStart is { } start) fields["notifyWorkStart"] = start;
        if (patch.NotifyWorkEnd is { } end) fields["notifyWorkEnd"] = end;
        if (patch.NotifyBreaks is { } breaks) fields["notifyBreaks"] = breaks;
        if (patch.VacationDaysPerYear is { } vacation) fields["vacationDaysPerYear"] = vacation;
        if (patch.Bundesland is { } land) fields["bundesland"] = land.Length == 0 ? FieldValue.Delete : land;
        if (patch.ShowWorkLocationOnDashboard is { } location) fields["showWorkLocationOnDashboard"] = location;
        if (patch.ShowHomeOfficeOnDashboard is { } homeOffice) fields["showHomeOfficeOnDashboard"] = homeOffice;
        return fields;
    }

    /// <summary>Gültige Wochenstunden: 0-168 (endlich).</summary>
    public static bool IsValidWeeklyTargetHours(double value) =>
        double.IsFinite(value) && value is >= 0 and <= 168;

    /// <summary>Gültige Arbeitstage: mindestens einer, nur ISO-Wochentage 1-7, ohne Duplikate.</summary>
    public static bool IsValidWorkdays(IReadOnlyList<int> days) =>
        days.Count > 0 && IsValidIsoWeekdays(days);

    /// <summary>Gültige Benachrichtigungstage: ISO-Wochentage 1-7 ohne Duplikate (leer erlaubt).</summary>
    public static bool IsValidNotificationDays(IReadOnlyList<int> days) => IsValidIsoWeekdays(days);

    /// <summary>Gültige Benachrichtigungszeit: genau <c>HH:mm</c>, 00:00-23:59.</summary>
    public static bool IsValidNotificationTime(string value) =>
        value.Length == 5 && value[2] == ':'
        && char.IsAsciiDigit(value[0]) && char.IsAsciiDigit(value[1])
        && char.IsAsciiDigit(value[3]) && char.IsAsciiDigit(value[4])
        && (value[0] - '0') * 10 + (value[1] - '0') <= 23
        && (value[3] - '0') * 10 + (value[4] - '0') <= 59;

    /// <summary>Gültiger Bezugstag: genau <c>yyyy-MM-dd</c>, existierender Kalendertag, Jahr 2000-2100.</summary>
    public static bool IsValidEffectiveDate(string value) =>
        DateOnly.TryParseExact(value, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date)
        && date.Year is >= 2000 and <= 2100;

    private static bool IsValidIsoWeekdays(IReadOnlyList<int> days) =>
        days.All(d => d is >= 1 and <= 7) && days.Distinct().Count() == days.Count;

    /// <summary>Gültiger Urlaubsanspruch: nicht gesetzt oder 0-366.</summary>
    public static bool IsValidVacationDays(int? value) => value is null or >= 0 and <= 366;

    /// <summary>Die 16 gültigen Bundesland-Werte (Dart-Enum-Namen aus <c>bundesland.dart</c>, #279).</summary>
    public static readonly IReadOnlySet<string> Bundeslaender = new HashSet<string>(StringComparer.Ordinal)
    {
        "badenWuerttemberg", "bayern", "berlin", "brandenburg", "bremen", "hamburg", "hessen",
        "mecklenburgVorpommern", "niedersachsen", "nordrheinWestfalen", "rheinlandPfalz",
        "saarland", "sachsen", "sachsenAnhalt", "schleswigHolstein", "thueringen",
    };

    /// <summary>Gültiges Bundesland: <c>null</c>, <c>""</c> (löschen) oder einer der 16 Namen (exakte Schreibweise).</summary>
    public static bool IsValidBundesland(string? value) =>
        string.IsNullOrEmpty(value) || Bundeslaender.Contains(value);

    /// <summary>PUT mit <c>bundesland: ""</c> = gespeichertes Feld entfernen (#279).</summary>
    public static bool IsBundeslandDelete(SettingsDto dto) => dto.Bundesland is "";

    private static string? NullIfEmpty(string? value) => string.IsNullOrEmpty(value) ? null : value;

    /// <summary>
    /// Migriert das alte <c>workdaysPerWeek</c>-Feld (Anzahl) in konkrete ISO-Wochentage
    /// (erste N Tage ab Montag), damit bestehende Nutzer ihr bisheriges Verhalten behalten.
    /// Siehe #217.
    /// </summary>
    private static IReadOnlyList<int> ResolveWorkdays(SettingsDocument doc)
    {
        if (doc.Workdays is { Count: > 0 }) return doc.Workdays;
        if (doc.WorkdaysPerWeek is { } count)
        {
            var clamped = Math.Clamp(count, 0, 7);
            return Enumerable.Range(1, clamped).ToList();
        }
        return new[] { 1, 2, 3, 4, 5 };
    }

    // ── Helpers ─────────────────────────────────────────────────────────────

    private static Timestamp? ToTimestamp(DateTimeOffset? value) =>
        value is null ? null : Timestamp.FromDateTimeOffset(value.Value.ToUniversalTime());

    /// <summary>Tages-Schlüssel innerhalb der days-Map ("5", ohne führende Null — Flutter-Format).</summary>
    public static string DayKey(DateTimeOffset date) =>
        date.Day.ToString(CultureInfo.InvariantCulture);

    /// <summary>Eintrags-ID im Format <c>yyyy-MM-dd</c>.</summary>
    public static string EntryId(int year, int month, int day) =>
        $"{year:D4}-{month:D2}-{day:D2}";

    /// <summary>Monats-Dokument-ID im Format <c>yyyy-MM</c>.</summary>
    public static string MonthId(int year, int month) =>
        $"{year:D4}-{month:D2}";
}

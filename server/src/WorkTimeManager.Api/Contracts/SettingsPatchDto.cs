namespace WorkTimeManager.Api.Contracts;

/// <summary>
/// Teil-Update der Einstellungen für <c>PATCH /api/settings</c> (#597). Jedes Feld ist optional:
/// <c>null</c> bzw. fehlend lässt den gespeicherten Wert unangetastet, nur gesetzte Felder werden
/// gemergt. Bedeutung und Wertebereich der Felder wie in <see cref="SettingsDto"/>.
/// </summary>
public sealed record SettingsPatchDto
{
    /// <summary>Wochenstunden, 0-168.</summary>
    public double? WeeklyTargetHours { get; init; }

    /// <summary>ISO-Wochentage 1-7 ohne Duplikate, mindestens einer.</summary>
    public IReadOnlyList<int>? Workdays { get; init; }

    public bool? NotificationsEnabled { get; init; }

    /// <summary>Uhrzeit <c>HH:mm</c> (00:00-23:59).</summary>
    public string? NotificationTime { get; init; }

    /// <summary>ISO-Wochentage 1-7 ohne Duplikate (leer erlaubt).</summary>
    public IReadOnlyList<int>? NotificationDays { get; init; }

    public bool? NotifyWorkStart { get; init; }
    public bool? NotifyWorkEnd { get; init; }
    public bool? NotifyBreaks { get; init; }

    /// <summary>Urlaubsanspruch 0-366 (#278).</summary>
    public int? VacationDaysPerYear { get; init; }

    /// <summary>Bundesland (#279): einer der 16 Namen; <c>""</c> löscht das gespeicherte Feld.</summary>
    public string? Bundesland { get; init; }

    public bool? ShowWorkLocationOnDashboard { get; init; }
    public bool? ShowHomeOfficeOnDashboard { get; init; }

    /// <summary>
    /// Bezugstag des Clients (<c>yyyy-MM-dd</c>, 2000-2100), ab dem eine Soll-Änderung gelten soll
    /// (Soll-Historie, #536). Nicht in <c>settings/current</c> gespeichert; wirkt nur bei einem umgestellten
    /// Profil, wenn der Patch <c>weeklyTargetHours</c> oder <c>workdays</c> enthält (fehlt: heute in
    /// Europe/Berlin). Zählt nicht als Einstellungsfeld (nur <c>effectiveDate</c> = leerer Patch).
    /// </summary>
    public string? EffectiveDate { get; init; }
}

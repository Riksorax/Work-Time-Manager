using Google.Cloud.Firestore;

namespace WorkTimeManager.Api.Firestore.Documents;

/// <summary>
/// Firestore-Dokument <c>users/{uid}[/profiles/{id}]/overtime/ledger</c> (#536, Plan 1.1): Umstellung, Startwert,
/// Stichtag, Korrekturen und Soll-Historie des Gleitzeit-Saldos. Schreibt nur das Backend; existiert es, ist das Profil
/// umgestellt (Plan 1.2).
/// </summary>
[FirestoreData]
public sealed class OvertimeLedgerDocument
{
    public const int CurrentVersion = 1;

    [FirestoreProperty("version")]
    public int Version { get; set; } = CurrentVersion;

    /// <summary>Stichtag <c>yyyy-MM-dd</c> (Bezugstag des Clients bei der Umstellung).</summary>
    [FirestoreProperty("startDate")]
    public string StartDate { get; set; } = "";

    /// <summary>Startwert in Minuten (darf negativ sein).</summary>
    [FirestoreProperty("startMinutes")]
    public int StartMinutes { get; set; }

    [FirestoreProperty("activatedAt")]
    public Timestamp ActivatedAt { get; set; }

    /// <summary>Saldo aus <c>overtime/balance</c> bei der Umstellung (fehlt das Dokument: 0), nur als Nachweis.</summary>
    [FirestoreProperty("legacyMinutes")]
    public int LegacyMinutes { get; set; }

    [FirestoreProperty("legacyLastUpdated")]
    public Timestamp? LegacyLastUpdated { get; set; }

    /// <summary><c>startMinutes − legacyMinutes</c> (Abzug des schon enthaltenen Stichtag-Anteils, Plan 2.4).</summary>
    [FirestoreProperty("startAdjustmentMinutes")]
    public int StartAdjustmentMinutes { get; set; }

    /// <summary><c>tester</c> oder <c>rollout</c> (wodurch berechtigt).</summary>
    [FirestoreProperty("source")]
    public string Source { get; set; } = "";

    /// <summary>Korrekturbuchungen je vom Backend erzeugter ID (<c>Guid</c> ohne Bindestriche, Teil A4).</summary>
    [FirestoreProperty("corrections")]
    public Dictionary<string, OvertimeCorrectionData> Corrections { get; set; } = new();

    /// <summary>Soll-Historie für den Saldo (Plan 1.5), erster Eintrag = Einstellungen bei der Umstellung.</summary>
    [FirestoreProperty("targetHistory")]
    public List<TargetPeriodData> TargetHistory { get; set; } = new();

    /// <summary>
    /// Letzter Schreibzeitpunkt des Dokuments laut Firestore (beim Lesen gesetzt, nie geschrieben). Bedingung für das
    /// Buchen und Löschen von Korrekturen (Teil A4): geschrieben wird nur, wenn sich das Ledger seit dem Lesen nicht
    /// geändert hat.
    /// </summary>
    [FirestoreDocumentUpdateTimestamp]
    public Timestamp? UpdateTime { get; set; }
}

/// <summary>Korrekturbuchung in <c>overtime/ledger.corrections</c>.</summary>
[FirestoreData]
public sealed class OvertimeCorrectionData
{
    /// <summary>Kalendertag <c>yyyy-MM-dd</c>.</summary>
    [FirestoreProperty("date")]
    public string Date { get; set; } = "";

    [FirestoreProperty("minutes")]
    public int Minutes { get; set; }

    [FirestoreProperty("note")]
    public string? Note { get; set; }

    [FirestoreProperty("createdAt")]
    public Timestamp CreatedAt { get; set; }
}

/// <summary>Eintrag der Soll-Historie in <c>overtime/ledger.targetHistory</c>.</summary>
[FirestoreData]
public sealed class TargetPeriodData
{
    /// <summary>Gilt ab diesem Kalendertag (<c>yyyy-MM-dd</c>).</summary>
    [FirestoreProperty("from")]
    public string From { get; set; } = "";

    [FirestoreProperty("weeklyTargetHours")]
    public double WeeklyTargetHours { get; set; }

    [FirestoreProperty("workdays")]
    public List<int> Workdays { get; set; } = new();
}

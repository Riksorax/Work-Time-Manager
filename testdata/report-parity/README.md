# Gemeinsame Report-Testfälle (#535, Saldo #536)

`cases.json` enthält Testfälle für Tages-, Wochen- und Monatsbericht und seit #536 für den Gleitzeit-Saldo, die alle
Plattformen gegen ihre Rechnung prüfen. Ziel: Backend, Web und Mobile rechnen nachweisbar gleich.

| Plattform | Test | Eingebunden über |
|---|---|---|
| Backend | `server/tests/WorkTimeManager.Api.Tests/ReportParityTests.cs` | Link im Test-`csproj` (`report-parity/*.json` im Ausgabeordner) |
| Web | `web/src/app/domain/services/report-calculator.parity.tz.spec.ts`, Saldo: `overtime-balance-calculator.parity.tz.spec.ts` | JSON-Import; läuft in CI auch unter `TZ=America/Los_Angeles` und `Pacific/Auckland` |
| Mobile | `mobile/test/domain/utils/report_calculator_parity_tz_test.dart` | Datei aus der Repo-Wurzel; Einträge über die echte Lesegrenze |

Den Saldo (`ledger`, `balanceCases`, `activation`) prüfen das Backend und der Web-Gast-Port
(`overtime-balance-calculator.ts`, #536 W2); der Mobile-Port folgt (M2). Die Berichtstests der Clients lesen nur `cases` und
ignorieren die neuen Felder.

## Format

```jsonc
{
  "cases": [
    {
      "name": "normale-woche",              // eindeutig, kebab-case
      "description": "…",                   // was der Fall abdeckt
      "settings": { "weeklyTargetHours": 40, "workdays": [1, 2, 3, 4, 5] },   // ISO-Wochentage 1 = Mo … 7 = So
      "storedOvertimeMs": 0,                // gespeicherter Saldo (Eingabe für den Monatsbericht, = totalOvertimeMs)
      "referenceDate": "2026-06-03",        // Bezugstag (yyyy-MM-dd)
      "entries": [ /* WorkEntryDto wie die API: id yyyy-MM-dd, date (UTC-Mitternacht), workStart, workEnd,
                      type, manualOvertimeMinutes, breaks [{ id, name, isAutomatic, start, end }] */ ],
      "ledger": { /* optional, siehe „Saldo“ */ },
      "expected": {
        "daily":   { /* DailyStatDto */ },
        "weekly":  { /* WeeklyReportDto */ },
        "monthly": { /* MonthlyReportDto */ },
        "balance": { /* nur mit ledger, siehe „Saldo“ */ }
      }
    }
  ],
  "balanceCases": [ /* nur Saldo, siehe unten */ ],
  "activation":   [ /* Startwert bei der Umstellung, siehe unten */ ]
}
```

Eingaben je Bericht (wie die Endpunkte):

- **Tag** und **Monat** bekommen nur die Einträge, deren `id` im Monat des Bezugstags liegt.
- **Woche** bekommt alle Einträge des Falls (die Rechnung filtert selbst auf die ISO-Woche des Bezugstags).

`totalOvertimeMs` des Monatsberichts ist der gespeicherte Saldo (`storedOvertimeMs`, #535) und Teil der erwarteten Werte.

**Zeitzonen:** Zeitpunkte (`workStart`, `workEnd`, Pausen) sind UTC-Instants auf volle Minuten, der Kalendertag kommt
aus der `id`. Berichtstage (`start`, `end`, `month`, `days[].date`) liefert das Backend als UTC-Mitternacht; die Clients
vergleichen sie als Kalendertag. Dadurch hängt kein Fall von der Zeitzone des Testlaufs ab.

## Saldo (#536)

Rechnung: `OvertimeBalanceCalculator` im Backend (Regel in `server/CLAUDE.md`, „Rechenlogik“, Abschnitt „Gleitzeit-Saldo“).
Alle drei Abschnitte sind optional; eine ältere Datei ohne sie bleibt gültig.

**`ledger`** (in `cases` und `balanceCases`) hat das Format der fachlichen Felder von `overtime/ledger` (Minuten, Kalendertage
`yyyy-MM-dd`):

```jsonc
"ledger": {
  "startDate": "2027-01-20",       // Stichtag
  "startMinutes": 120,             // Startwert, darf negativ sein
  "corrections": [                 // optional
    { "id": "k1", "date": "2027-01-20", "minutes": -45, "note": "…" }   // note optional
  ],
  "targetHistory": [               // optional; leer/fehlt = die settings des Falls gelten für alle Tage
    { "from": "2027-01-20", "weeklyTargetHours": 40, "workdays": [1, 2, 3, 4, 5] }
  ]
}
```

Eingaben wie der Endpunkt: **alle** Einträge des Falls, Bezugstag = `referenceDate`, `settings` nur ohne `targetHistory`.
**`expected.balance`** = `OvertimeBalanceDto` ohne `mode`/`lastUpdated`:

```jsonc
{ "date": "2027-01-22", "balanceMs": 7200000, "referenceDayMs": -1800000, "startDate": "2027-01-20",
  "startBalanceMs": 7200000, "correctionsMs": 0, "openEntryDates": ["2027-01-21"],
  "months": [ { "month": "2027-01", "overtimeMs": 0, "correctionsMs": 0, "endBalanceMs": 7200000 } ] }
```

Fälle in `cases` ohne `ledger` haben kein `expected.balance`.

**`balanceCases`**: Fälle nur für den Saldo, gleiches Format wie `cases` (immer mit `ledger`), `expected` enthält nur
`balance`. Sie stehen getrennt, weil sie Daten enthalten dürfen, die die Berichtstests der Clients nicht lesen können:
`saldo-zwei-abwesenheiten-am-selben-tag` hat **zwei Einträge mit derselben `id`** (im Firestore-Format unmöglich, nur
rechnerisch; der Tag zählt einmal). Clients dürfen die Einträge dafür nicht nach `id` zusammenfassen.

**`activation`**: Startwert bei der Umstellung (Plan 2.4, Schutz gegen Doppelzählung am Umstellungstag):

```jsonc
{
  "name": "activation", "description": "…",
  "settings": { "weeklyTargetHours": 40, "workdays": [1, 2, 3, 4, 5] },   // Einstellungen bei der Umstellung
  "activationDate": "2027-01-20",              // Bezugstag des Clients = Stichtag
  "tz": "Europe/Berlin",                       // IANA-Zone für den Kalendertag von legacyLastUpdated
  "legacyMinutes": 754,                        // overtime/balance.minutes, null = Dokument fehlt (0)
  "legacyLastUpdated": "2027-01-20T17:05:00Z", // overtime/balance.lastUpdated oder null
  "entries": [ /* wie oben */ ],
  "expected": {
    "startDate": "2027-01-20", "startMinutes": 694, "startAdjustmentMinutes": -60,
    "referenceDayIncluded": true,              // der alte Saldo enthielt den Tag schon
    "balanceMs": 45240000                      // Saldo am Umstellungstag mit diesem Startwert (ohne Korrekturen)
  }
}
```

Ist `referenceDayIncluded` wahr, muss `balanceMs` (bis auf die Minutenrundung) `legacyMinutes × 60 000` sein; das prüft der
Backend-Test zusätzlich.

## Fall ergänzen

1. Fall in `cases.json` ohne `expected` anlegen (Name eindeutig, Daten fest, nie „heute“).
2. Erwartete Werte **aus dem Backend** erzeugen (schreibt `expected` aller Fälle aller drei Abschnitte neu):

   ```bash
   cd server
   REPORT_PARITY_UPDATE=1 dotnet test WorkTimeManager.slnx --filter "FullyQualifiedName~ReportParity"
   ```

3. Die neuen Werte von Hand auf Plausibilität prüfen und den Diff von `cases.json` ansehen: Bestehende Fälle dürfen
   sich nur ändern, wenn die Rechenregel im Backend bewusst geändert wurde.
4. Backend- und Web-Tests laufen lassen. Weicht das Web ab, ist das ein Befund (Backend ist kanonisch), kein Grund,
   die erwarteten Werte anzupassen.

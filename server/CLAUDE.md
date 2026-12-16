# CLAUDE.md — Backend (.NET API)

Ergänzt die Root-`CLAUDE.md` (Firestore-Datenpfade, Key Rules).
Arbeitsablauf, Branches und Commits: `CONTRIBUTING.md` im Repo-Root.

## Commands (aus `server/`)

```bash
dotnet restore WorkTimeManager.slnx
dotnet build WorkTimeManager.slnx -c Release          # wie CI
dotnet test WorkTimeManager.slnx -c Release           # Unit- + Integrationstests
dotnet test WorkTimeManager.slnx --filter "FullyQualifiedName~ReportCalculator"   # Auswahl
dotnet run --project src/WorkTimeManager.Api          # lokal, Swagger unter /swagger
```

In Cloud-Sessions installiert der SessionStart-Hook das .NET-10-SDK
(`.claude/hooks/session-start.sh`). Docker gibt es dort nicht, deshalb werden die
Firestore-Integrationstests übersprungen (`SkippableFact`) — das ist erwartet.

## Aufbau (`src/WorkTimeManager.Api/`)

| Ordner | Inhalt | Regel |
|---|---|---|
| `Contracts/` | API-DTOs (JSON, ISO-8601) | Öffentlicher Vertrag mit Web und Flutter — Änderungen abwärtskompatibel halten |
| `Firestore/Documents/` | `[FirestoreData]`-POCOs | Spiegeln das Flutter-kanonische Firestore-Format |
| `Firestore/FirestoreMappings.cs` | POCO ↔ DTO | **Einziger** Ort für Mapping; days-Map-Keys ohne führende Null (`"5"`) |
| `Firestore/*Repository.cs` | Firestore-Zugriff | Pfade immer über `ProfileScope.Collection(...)` |
| `Firestore/OvertimeBalanceService.cs` | Gleitzeit-Saldo (#536): Umstellung, Rechnung, alte Endpunkte, Soll-Historie, Korrekturbuchungen | Datenzugriff nur über `IOvertimeBalanceStore`/`IOvertimeLedgerConfigSource` (im Test gefälscht) |
| `Domain/` | `BreakCalculator`, `ReportCalculator`, `HomeOfficeCalculator`, `InsightsCalculator`, `OvertimeBalanceCalculator` | Pure, ohne DI/Firestore; kanonische Rechenlogik für alle Clients |
| `Endpoints/` | Minimal-API-Gruppen je Ressource | UID nur aus dem Token (`user.GetUid()`), nie aus Route/Body |
| `Program.cs` | Auth, CORS, Swagger, Mapping | Neue Gruppen unter `api` (erfordert Auth) registrieren |

## Endpunkte (alle unter `/api`, authentifiziert; UID kommt aus dem Token)

| Methode | Route | Zweck |
|---|---|---|
| GET | `/api/me` | UID des Tokens |
| GET | `/api/work-entries/{year}/{month}` | Einträge eines Monats |
| GET | `/api/work-entries/{year}/{month}/{day}` | Einzeleintrag (404 wenn fehlt) |
| PUT | `/api/work-entries` | Eintrag speichern (merge in days-Map, `isHomeOffice` und `workLocations` nur wenn gesetzt; ungültige Orte = 400, #526) |
| DELETE | `/api/work-entries/{year}/{month}/{day}` | Tag löschen |
| GET / PUT | `/api/overtime` | Gleitzeit-Saldo lesen/speichern (`minutes`, PUT optional `keepLastUpdated`, #406); nach der Umstellung (#536) GET neu gerechnet, PUT angenommen, aber nicht angewendet |
| GET | `/api/overtime/balance?date=yyyy-MM-dd&tz=<IANA>` | Saldo mit Stand und Verlauf (#536, `OvertimeBalanceDto`, Modus `legacy`/`ledger`); `date` Pflicht (2000–2100), `tz` optional (Standard Europe/Berlin), ungültig = 400 (`code` `invalid_date`/`invalid_tz`); einzige Stelle, die ein Profil umstellt |
| GET | `/api/overtime/corrections` | Korrekturbuchungen des Saldos (#536, `OvertimeCorrectionDto[]`, absteigend nach `date`, dann `createdAt`); nicht umgestelltes Profil = 409 `ledger_inactive` |
| POST | `/api/overtime/corrections` | Korrektur buchen (#536): `{ date, amountMs \| targetBalanceMs, note? }`, 201 `{ correction, balance }`; „Saldo anpassen“ mit Differenz 0 = 200 mit `correction: null`; Fehler siehe „Korrekturbuchungen“ |
| DELETE | `/api/overtime/corrections/{id}` | Korrektur löschen (#536): 204, unbekannt = 404 `not_found`, nicht umgestellt = 409 `ledger_inactive` |
| GET / PUT | `/api/settings` | Einstellungen lesen/speichern (umgestelltes Profil: Soll-Historie, #536) |
| PATCH | `/api/settings` | Einstellungen teilweise speichern (#597): nur gesetzte Felder werden gemergt, Antwort wie GET; ungültig/leer/unbekanntes Feld = 400 (Problem-Details mit `code`, `field`) |
| GET | `/api/profile` | Premium-Status |
| GET | `/api/reports/daily/{year}/{month}/{day}` | Tagesstatistik |
| GET | `/api/reports/weekly/{year}/{month}/{day}` | Wochenbericht |
| GET | `/api/reports/monthly/{year}/{month}?date=yyyy-MM-dd` | Monatsbericht; `date` optional (Bezugstag des Clients für `totalOvertimeMs` eines umgestellten Profils, #536), ungültig = 400 `invalid_date` |
| GET | `/api/reports/yearly/{year}` | Jahresauswertung Urlaub/Krank (#278): `{year, vacationDaysPerYear, vacationDaysTaken, vacationDaysRemaining, sickDays, months[12]{month, vacationDays, sickDays}, vacationPeriods[], sickPeriods[]{start, end, days}}` (#284, additiv); Rest kann negativ sein, `holiday` zählt nicht, Jahr 2000–2100 |
| GET | `/api/reports/trend/{year}/{month}/{day}?granularity=week\|month` | Trend (#531): 12 Wochen bzw. 12 Monate bis zum Bezugstag + Wochen-Trend + Überstunden-Prognose (#532); `granularity` Pflicht (sonst 400), Jahr 2000–2100 |
| GET | `/api/reports/yearly-comparison/{year}?until=MM-dd` | Jahresvergleich mit dem Vorjahr (#530): `{until, current, previous, delta}`; `until` optional (ungültig = 400), Jahr 2001–2100 |
| GET | `/api/reports/home-office/{year}` | Home-Office-Jahresauswertung (#537): `{year, homeOfficeDays, officeDays, totalDays, homeOfficeRatio, months[12], homeOfficeDates[]}`; Jahr 2000–2100 |
| GET | `/api/reports/insights/{year}/{month}/{day}?tz=<IANA>` | Insights (#537): Wochentags-Durchschnitte, Überstunden-Serie, Startzeit-Heatmap über 3 Kalendermonate bis zum Bezugsmonat; `tz` Pflicht (sonst 400), Jahr 2000–2100 |
| GET | `/api/work-profiles` | Zusätzliche Arbeitszeit-Profile auflisten (ohne Standard-Profil, siehe #138/#239) |
| POST | `/api/work-profiles` | Neues Profil anlegen (`{ name }`) |
| DELETE | `/api/work-profiles/{profileId}` | Profil inkl. aller Daten löschen |

**Gleitzeit ohne `lastUpdated` (#406):** `PUT /api/overtime` nimmt im JSON-Body optional `keepLastUpdated` (`bool?`, camelCase, neben `minutes`). Fehlt es, ist es `null` oder `false` (alte Clients/App-Versionen), gilt das bisherige Verhalten: `minutes` und `lastUpdated = jetzt (UTC)` werden geschrieben. Bei `true` wird nur `minutes` gemergt (`SetOptions.MergeAll`); ein vorhandenes `lastUpdated` bleibt unverändert. Existiert das Dokument noch nicht, wird es nur mit `minutes` angelegt, `lastUpdated` fehlt dann und `GET` liefert `lastUpdated: null` (wie bei einem nie gespeicherten Saldo). Gilt auch mit `?profileId=...`. Die Antwort (aktueller Saldo per `GET`-Form) bleibt gleich. Body statt Query, weil der Body bereits die Nutzdaten (`minutes`) trägt und der Query-Parameter dem Profil-Scope vorbehalten ist. Zweck: nachträgliches Beenden eines offenen Eintrags vor heute darf die „lastUpdated ist heute"-Heuristik der Dashboards nicht auslösen. Deploy-Reihenfolge: API vor Clients (ein älterer API-Stand ignoriert das Feld und setzt `lastUpdated` weiterhin).

**Urlaubs-/Krank-Auswertung (#284):** `GET /api/reports/yearly/{year}` liefert zusätzlich `months` (immer 12 Einträge, gleiche Zählregel wie die Summen) und `vacationPeriods`/`sickPeriods` (`{start, end, days}`, `start`/`end` als `yyyy-MM-dd`-Kalendertag). Zeitraum-Regel (`ReportCalculator.BuildLeavePeriods`): Tage gehören zusammen, wenn sie kalendarisch direkt aufeinander folgen; ein Tag ohne Eintrag (auch ein Wochenende) beendet den Zeitraum, ein Monatswechsel nicht. Es zählen nur Tage des angefragten Jahres (Urlaub über den Jahreswechsel wird am 01.01. bzw. 31.12. abgeschnitten), aufsteigend nach `start`, Urlaub und Krank getrennt. `days` = Zahl der gezählten Einträge (bei mehreren Einträgen am selben Tag zählt jeder, die Summen bleiben unverändert). Invarianten: Summe der Zeitraum-`days` und Summe der Monatswerte = `vacationDaysTaken` bzw. `sickDays`. Die bisherigen fünf Felder bleiben unverändert. Kein Premium-Check im Backend.

**Urlaubsanspruch (#278):** `SettingsDto.vacationDaysPerYear` (0–366, sonst 400; fehlt im Dokument: 30). Im `PUT /api/settings` optional: fehlt das Feld (alte Clients), bleibt der gespeicherte Wert erhalten (`SettingsMergeFields` lässt es aus dem Merge aus).

**Bundesland (#279):** `SettingsDto.bundesland` (`string?`, Dart-Enum-Name der 16 Bundesländer, z. B. `nordrheinWestfalen`; Whitelist in `FirestoreMappings.Bundeslaender`, exakte Schreibweise). Gilt je Profil in `settings/current`, kein neuer Pfad. GET: Wert oder `null` (nicht ausgewählt). PUT: `null`/fehlend lässt den gespeicherten Wert unangetastet (alte Clients), `""` löscht das Feld (`FieldValue.Delete`), ungültiger Wert ergibt 400. Das Backend kennt keine Feiertagslogik.

**Home-Office (#277):** `WorkEntryDto.isHomeOffice` (`bool?`) ↔ `days.{d}.isHomeOffice` (bool, Root und `profiles/{id}`, kein neuer Pfad, keine Rules/Migration). GET liefert immer `true`/`false` (fehlendes Feld = `false`). PUT: `true`/`false` wird geschrieben (`false` überschreibt ein gespeichertes `true`), `null`/fehlend (alte Clients) lässt den gespeicherten Wert unangetastet: `WorkEntryRepository.SaveAsync` schreibt per `SetOptions.MergeFields(FirestoreMappings.DayMergeFields(...))` statt `MergeAll`, die Feldliste enthält `days.{d}.isHomeOffice` nur bei gesetztem Flag. Neue `DayData`-Felder müssen in `DayMergeFields` ergänzt werden (Drift-Test). Der Server validiert nicht nach Typ; Clients ignorieren das Flag bei `vacation/sick/holiday`. Keine Report-/Rechenlogik-Änderung. Deploy-Reihenfolge: API vor Clients.

**Arbeitsorte (#526):** `WorkEntryDto.workLocations` (`string[]?`) ↔ `days.{d}.workLocations` (Array von Strings, Root und `profiles/{id}`, kein neuer Pfad, keine Rules/Migration; Altdokumente bleiben feldfrei, solange kein Client das Feld sendet). GET liefert immer eine Liste (fehlendes Feld = `[]`, nie `null`). PUT: `null`/fehlend (alte Clients, Schnelleintrag, Batch) lässt die gespeicherten Orte unangetastet (`DayMergeFields` nimmt den Pfad nur bei gesetztem Feld auf), `[]` entfernt das Feld (`WorkEntryRepository.SaveAsync`: Batch aus `Set` mit `MergeFields` und `Update` mit `FieldValue.Delete` auf `days.{d}.workLocations`, analog `bundesland`), eine Liste ersetzt die gespeicherte (Reihenfolge bleibt). Das Backend trimmt und verwirft Duplikate (ohne Beachtung der Groß-/Kleinschreibung, der erste bleibt, `NormalizeWorkLocations`). Validierung `FirestoreMappings.IsValidWorkLocations` nach dem Trimmen: höchstens 5 Einträge (nach Duplikat-Entfernung), keiner leer, keiner länger als 60 Zeichen, sonst 400 aus `PUT /api/work-entries` (einziger Schreib-Endpunkt für Einträge). Einstellungen je Profil in `settings/current`: `SettingsDto.showWorkLocationOnDashboard` (`bool?`, fehlt = `false`) und `showHomeOfficeOnDashboard` (`bool?`, fehlt = `true`); GET liefert immer einen konkreten Wert, PUT mit `null`/fehlend lässt den gespeicherten Wert unangetastet (`SettingsMergeFields`, Muster `vacationDaysPerYear`). Keine Report-/Rechenlogik-Änderung. Deploy-Reihenfolge: API vor Clients.

**Einstellungen per PATCH (#597, Teil A1 der Planung #536/#597/#580):** `PATCH /api/settings?profileId=` mit Body
`SettingsPatchDto` (alle Felder optional, Namen und Bedeutung wie `SettingsDto`, plus `effectiveDate`). Nur gesetzte Felder
werden in `settings/current` (bzw. `profiles/{id}/settings/current`) geschrieben, in **einem** Schreibvorgang ohne vorheriges
Lesen (`SettingsRepository.PatchAsync`: `SetAsync` mit `SetOptions.MergeAll` auf das Wörterbuch aus
`FirestoreMappings.SettingsPatchFields`); alle anderen Felder bleiben unverändert, ein fehlendes Dokument wird mit den gesetzten
Feldern angelegt. Zwei Patches verschiedener Felder überschreiben sich nicht; gleiches Feld: letzter Schreiber gewinnt. `null`
gilt als nicht gesetzt, `false`/`0` sind Werte. `bundesland: ""` löscht das Feld (`FieldValue.Delete` im selben Merge).
Prüfung je Feld (`SettingsPatchRequest`, Regeln in `FirestoreMappings.IsValid*`): `weeklyTargetHours` 0–168, `workdays`
mindestens ein ISO-Wochentag 1–7 ohne Duplikate (leer = 400, weil Clients und `ResolveWorkdays` leer als Mo–Fr lesen),
`notificationTime` genau `HH:mm` 00:00–23:59, `notificationDays` 1–7 ohne Duplikate (leer erlaubt), `vacationDaysPerYear`
0–366, `bundesland` Whitelist oder `""`, `effectiveDate` `yyyy-MM-dd` 2000–2100. Feldnamen ohne Beachtung der
Groß-/Kleinschreibung (wie PUT). Fehler → 400 als Problem-Details mit `code` (`invalid_json`: kein JSON-Objekt/leerer Body,
`unknown_field`, `invalid_value`: Typ oder Bereich, `empty_patch`: kein Einstellungsfeld gesetzt, auch nur `effectiveDate`) und
`field` (oder `null`); ein ungültiges Feld verwirft den ganzen Patch (nichts wird geschrieben). Antwort 200: vollständiges
`SettingsDto` nach dem Merge (wie GET). `effectiveDate` (Bezugstag des Clients) wird nicht in `settings/current` gespeichert;
es bestimmt nur bei einem umgestellten Profil den Tag der Soll-Historie (#536, siehe „Gleitzeit-Saldo im Backend“). Neue `SettingsDto`-Felder müssen in `SettingsPatchDto` und
`SettingsPatchFields` ergänzt werden (Drift-Test `KnownFields_CoverAllSettingsDtoFieldsPlusEffectiveDate`). `PUT /api/settings`
bleibt für ältere Clients bestehen. Deploy-Reihenfolge: API vor Clients.

**Gleitzeit-Saldo im Backend (#536, Teil A3, Plan `server/thoughts/536-plan.md` Abschnitte 0.1, 1, 2.4, 2.5):**
`OvertimeBalanceService` entscheidet über die Umstellung und rechnet den Saldo über `OvertimeBalanceCalculator` (Rechenregel siehe
„Rechenlogik“). **Ohne `server_config/overtime_ledger` ist alles wie vor #536** (Prod-sicher; getestet in
`OvertimeBalanceServiceTests`, `WithoutServerConfig_*`).
- **Steuerung** `server_config/overtime_ledger` (`enabled` bool, `testerUids` Liste, `activeFrom` `yyyy-MM-dd`), nur das Backend
  liest es (`ServerConfigRepository`, Cache 5 min auch für „fehlt“, Lesefehler nicht gemerkt), gepflegt in der Firebase-Konsole.
  `enabled` zählt nur als Bool `true`; `activeFrom` in anderem Format (auch Timestamp) gilt als nicht gesetzt (Warn-Log).
  Berechtigt: `enabled` und (UID in `testerUids` → `source: tester`, sonst Bezugstag des Clients ≥ `activeFrom` → `rollout`).
- **Status:** umgestellt = `…/overtime/ledger` existiert (je Nutzer und Profil). Die Berechtigung wird nur beim Umstellen
  geprüft; eine spätere Änderung der Steuerung stellt niemanden zurück. Rückweg für ein Profil: `ledger` löschen.
- **Umstellung** nur in `GET /api/overtime/balance` (nur 1.10-Clients rufen ihn auf): berechtigt und kein Ledger → Startwert nach
  Plan 2.4 (`Activate` mit dem Bezugstag und `tz`), erster Eintrag der Soll-Historie = Einstellungen in diesem Moment, angelegt per
  `CreateAsync` (`OvertimeLedgerRepository.TryCreateAsync`). Paralleler Abruf eines zweiten Geräts: `AlreadyExists` → das Backend
  liest das vorhandene Ledger und rechnet damit. Nicht berechtigt: Modus `legacy` mit `balanceMs = minutes × 60 000` aus
  `overtime/balance`, `referenceDayMs` 0, `lastUpdated` aus `overtime/balance`, Ledger-Felder leer.
- **Rechnung** (Modus `ledger`): bei jedem Abruf vollständig, ohne Cache: Ledger, Einstellungen und alle Monatsdokumente vom
  Stichtag bis zum Bezugstag (`GetRangeAsync`, parallel); Log `Information` mit Monatszahl und Dauer (Messpunkt, Folge-Issue ab
  36 Monaten, Plan 2.5).
- **Alte Endpunkte** (Entscheidung 4, F9): `GET /api/overtime` eines umgestellten Profils liefert den neu gerechneten Saldo zum
  heutigen Tag in Europe/Berlin (`minutes` kaufmännisch gerundet, `lastUpdated` = spätestes `workEnd` der gezählten
  Arbeitseinträge, sonst `activatedAt`), damit die „lastUpdated ist heute“-Heuristik alter Clients nicht doppelt zählt.
  `PUT /api/overtime` antwortet 200 in derselben Form und schreibt nichts (Log `Information`). Nicht umgestellt: unverändert.
- **Soll-Historie** (F3): `PUT /api/settings` und `PATCH /api/settings` eines umgestellten Profils schreiben im selben Batch wie die
  Einstellungen `ledger.targetHistory` neu, wenn sich Wochenstunden oder Arbeitstage ändern (`OvertimeLedgerRules.ApplyTargetChange`:
  gilt ab `effectiveDate` bzw. beim PUT ab heute in Europe/Berlin, vor dem Stichtag ab dem Stichtag; Einträge ab diesem Tag fallen
  weg, gleiche Werte wie davor ergeben keinen Eintrag; Arbeitstage sortiert). Fehlt im PATCH eines der beiden Felder, kommt es aus
  den gespeicherten Einstellungen (Lesen vor dem Batch, letzter Schreiber gewinnt). PATCH ohne die beiden Felder: unverändert ein
  Merge ohne Lesen; nicht umgestellt: kein Ledger-Schreiben (nur ein Lesezugriff auf `ledger`).
- **Rules** (`web/firestore.rules`): `overtime/ledger` für den Nutzer lesbar und löschbar (Mobile löscht ein Zusatzprofil
  clientseitig mit allen `overtime`-Dokumenten), nie anlegbar oder änderbar; `server_config` ohne Regel (für Clients gesperrt).
  Geprüft von `Integration/FirestoreRulesTests` (lädt die Regeln selbst in den Emulator, REST mit unsignierten Emulator-Tokens).
  Rules werden manuell deployt, **vor** dem Anlegen von `server_config/overtime_ledger` (`CONTRIBUTING.md`, „Deployment“).
- **Tests:** `OvertimeBalanceServiceTests` (Fälschungen `OvertimeBalanceFakes.cs`, feste Uhr), `OvertimeLedgerRulesTests`,
  `OvertimeLedgerMappingTests` (inkl. Cache), `OvertimeBalanceValidationEndpointTests`, Emulator: `OvertimeBalanceEmulatorTests`,
  `FirestoreRulesTests`; `EndpointAuthTests`.

**Korrekturbuchungen (#536, Teil A4, Plan 1.3, Entscheidung 2, F8):** `GET/POST /api/overtime/corrections` und
`DELETE /api/overtime/corrections/{id}`, je mit `?profileId=`, kein Premium-Check. Nur für umgestellte Profile (`overtime/ledger`
existiert), sonst 409 `ledger_inactive`; die Endpunkte stellen nie um (das bleibt `GET /api/overtime/balance`). Gespeichert in
`ledger.corrections.<id>` (`date`, `minutes`, `note`, `createdAt`; ID `Guid` ohne Bindestriche), Mapping in `FirestoreMappings`
(`ToCorrectionDtos`, `ToCorrectionData`). Clients können das Ledger laut Rules nicht schreiben.
- **POST-Body** (`OvertimeCorrectionRequest`, geprüft vor jedem Firestore-Zugriff): JSON-Objekt, Feldnamen ohne Beachtung der
  Groß-/Kleinschreibung, unbekanntes Feld = 400 `unknown_field`. `date` Pflicht (`yyyy-MM-dd`, 2000–2100, sonst `invalid_date`);
  die Clients senden ihr „heute“ (F8), das Backend kennt keine Server-Uhr dafür. **Genau eins** von `amountMs`/`targetBalanceMs`
  (`null` = nicht gesetzt), ganze Minuten (Vielfaches von 60 000), |Wert| ≤ 100 000 min, `amountMs` ≠ 0, sonst `invalid_amount`
  (`field` = das Feld bzw. `null`, wenn beide oder keins). `note` Text oder `null`, getrimmt höchstens 200 Zeichen (UTF-16), leer =
  ohne Notiz, sonst `invalid_note`.
- **Gegen das Ledger** (`OvertimeBalanceService.AddCorrectionAsync`): `date` vor dem Stichtag = 400 `before_start`; schon 500
  Korrekturen = 400 `too_many_corrections`. `targetBalanceMs` („Saldo anpassen“): das Backend rechnet den Saldo am Ende von `date`
  (wie `GET /api/overtime/balance`, Korrekturen nach `date` zählen nicht) und bucht `Ziel − Saldo`, kaufmännisch auf ganze Minuten
  (`OvertimeLedgerRules.DifferenceToTarget`); Differenz 0 → 200 `{ correction: null, balance }`, nichts wird geschrieben; Differenz
  über 100 000 min → 400 `invalid_amount` (`field` `targetBalanceMs`). Erfolg: 201 `{ correction, balance }`, `balance` =
  `OvertimeBalanceDto` zum `date` nach der Buchung (ohne erneutes Lesen gerechnet).
- **Parallele Schreiber:** Jede Buchung/Löschung schreibt nur ihr Map-Feld (`UpdateAsync` mit `FieldPath("corrections", id)` bzw.
  `FieldValue.Delete`), andere Korrekturen und die Soll-Historie bleiben unberührt. Zusätzlich gilt die Bedingung
  `Precondition.LastUpdated` mit der `updateTime` des gelesenen Ledgers (`OvertimeLedgerDocument.UpdateTime`,
  `[FirestoreDocumentUpdateTimestamp]`): Hat sich das Ledger seit dem Lesen geändert (andere Korrektur, Soll-Historie, Löschung),
  liest der Dienst neu und rechnet neu, höchstens 5 Versuche (`MaxCorrectionWriteAttempts`), danach 409 `concurrent_update`.
  Begründung statt Transaktion: Die Differenz von „Saldo anpassen“ und die Grenze von 500 beziehen sich so immer auf den Stand,
  auf den geschrieben wird (zweimal gleichzeitig „Saldo anpassen“ bucht nicht doppelt), ohne die Monatsdokumente der Einträge in
  einer Transaktion zu sperren (das würde Schreibzugriffe der Clients auf Einträge blockieren). Eine gleichzeitige Änderung an
  einem Eintrag wird bewusst nicht abgesichert; sie wirkt wie jede spätere Eintragsänderung auf den Saldo.
- **DELETE:** 204; ID nicht im Ledger (auch: schon von einem anderen Gerät gelöscht) = 404 `not_found`.
- **Fehlerform:** Problem-Details mit `code` und `field` (oder `null`); Codes `invalid_json`, `unknown_field`, `invalid_date`,
  `invalid_amount`, `invalid_note`, `before_start`, `too_many_corrections` (400), `not_found` (404), `ledger_inactive`,
  `concurrent_update` (409).
- **Tests:** `OvertimeCorrectionRequestTests`, `OvertimeCorrectionServiceTests` (Fälschungen aus `OvertimeBalanceFakes.cs` mit
  Schreibstand je Ledger), `OvertimeCorrectionValidationEndpointTests`/`OvertimeCorrectionEndpointTests` (Pipeline mit Fälschung,
  ohne Emulator), Emulator: `OvertimeCorrectionEmulatorTests` (Profil, Löschen, fünf parallele POSTs, veraltete `updateTime`);
  `EndpointAuthTests`.

**Multi-Profile (`profileId`, siehe #239):** `work-entries`/`overtime`/`settings`/`reports`-Endpunkte akzeptieren optional `?profileId=...` (Query-Parameter). Fehlt er oder ist er `"default"`, wird der bestehende, nicht migrierte Pfad verwendet — vollständig abwärtskompatibel für bestehende Clients ohne den Parameter.

## Rechenlogik

**Berechnungslogik = Port der _korrigierten_ Web-`*-calculator`-Services** (Stand nach Web-Bugfix
`0ddd15b`, 10.06.2026). Das ist die mathematisch korrekte Variante. `ReportCalculator.GetIsoWeekNumber`
ist gegen `System.Globalization.ISOWeek` getestet.

**Flutter (Stand #535, Teil 3):** Die lokale Tages-, Wochen- und Monatsrechnung
(`mobile/lib/domain/utils/report_calculator.dart`, Gast-Modus und erster Wert vor der API-Antwort) ist ein Port dieser
Logik und besteht die gemeinsamen Testfälle. Behoben sind damit die früheren Abweichungen: doppelte Pausen-Subtraktion
im Wochenbericht, ignorierte Urlaub/Krank/Feiertag-Einträge, Tages-Überstunden = 0, Monats-Gesamtüberstunden =
Monatsüberstunden statt Saldo, abweichende Arbeitstage und Durchschnitte, netto statt brutto in den Tageswerten. Seit
Teil 3 zeigt die Oberfläche (`reports_page.dart`) nur noch die Werte des ViewModels (angemeldet die dieses Backends,
Gesamtarbeitszeit netto) und die Urlaubsbilanz kommt angemeldet von `/reports/yearly/{year}`. Es bleibt: Jahressummen
(`calculateMonthSummary`) rechnen noch eigen (bis #530); lokal rechnet die Woche im Gast-Modus nur mit den Einträgen des
geladenen Monats (über den Monatswechsel unvollständig). Ein heute laufender Eintrag erscheint im Tages-Tab bewusst live
(das Backend zählt ihn mit netto 0). Neue Logik weiterhin hier zuerst, Flutter und Web gleichen sich an.

**Tagessoll (#535):** `Wochenstunden × 3 600 000 ÷ Zahl der Arbeitstage`, auf die volle Minute gerundet;
Rundung wie `roundMsToMinute` im Web (kaufmännisch, .5 von der Null weg, `MidpointRounding.AwayFromZero`):
39 h an 7 Tagen = 334,29 min → 334 min, 37,5 h an 4 Tagen = 562,5 min → 563 min. Ohne Arbeitstage ist das
Soll 0. Bis #535 schnitt das Backend den Millisekundenwert nur ab.

**Soll-Tage, Abwesenheit an freien Tagen (#535):** Das Soll zählt jeden Tag höchstens einmal: Tage mit Arbeitseintrag
mit Start an einem Vertrags-Wochentag und **jeden** Tag mit Urlaub/Krank/Feiertag, auch an einem freien Tag. Ein
Abwesenheits-Eintrag zählt mit dem Tagessoll als geleistet und als Soll und erzeugt so nie Über- oder Minusstunden
(manuelle Überstunden am Eintrag zählen weiter). Tagesbericht ebenso (Soll = geleistet = Tagessoll, auch am freien Tag).
Unverändert: Arbeit an einem freien Tag (kein Soll, alles Überstunden), Tage ohne Eintrag. `WorkDays`
enthielt alle Abwesenheitstage schon vorher. Ohne Arbeitstage (Tagessoll 0) sind Soll und geleistet 0. Gilt über
`SumPeriod` auch für den Trend.

**Offene Einträge und doppelte Abwesenheit in den Berichten (#536 F4, Entscheidung 6):** Dieselbe Regel wie der Saldo
(„Gleitzeit-Saldo“ unten). Ein Arbeitseintrag zählt nur mit Start **und** Ende; ohne Ende (oder ohne Start) zählen weder
Ist noch Soll noch seine Pausen und manuellen Überstunden, er ist kein Arbeitstag (`workDays`), sein Tag steht mit
`workedMs = netWorkedMs = 0` in `days[]` und zählt für `hasData`. Bis F4 zählte bei einem offenen Eintrag mit Start das Soll
(Minusstunden) und abgeschlossene Pausen zogen ab. Mehrere Abwesenheitseinträge am selben Tag zählen einmal mit dem
Tagessoll (bis F4 je Eintrag, also +Tagessoll Überstunden); manuelle Überstunden jedes Eintrags zählen. Gilt in `SumPeriod`
(Woche, Monat, Trend, Prognose, Jahresvergleich) und in `CalculateDailyStat` (dort bleibt das Soll das des Tages, auch ohne
Eintrag). Damit ist die Summe der Monatsüberstunden gleich der Saldo-Änderung (bei gleicher Soll-Historie). Paritätsfall
`eintrag-ohne-ende` geändert; Web (`report-calculator.ts`) und Mobile (`report_calculator.dart`) rechnen identisch.

**Monats-Gesamtüberstunden (#535):** `MonthlyReportDto.TotalOvertimeMs` = aktueller Gleitzeit-Saldo. Der Saldo ist ein
laufender Stand und enthält den laufenden Monat schon; bis #535 wurde `MonthlyOvertimeMs` addiert und der Monat doppelt
gezählt. `MonthlyOvertimeMs` bleibt die Summe des Monats. Quelle seit #536 (Teil A5) `OvertimeBalanceService.GetReportBalanceMsAsync`:
- **Nicht umgestellt** (kein `overtime/ledger`): gespeicherter Saldo `overtime/balance` (Minuten × 60 000) wie bisher; `date` wird
  dann nur geprüft, nicht genutzt.
- **Umgestellt:** neuer Saldo am Ende des Bezugstags (wie `balanceMs` von `GET /api/overtime/balance`). Der Bezugstag kommt aus
  dem optionalen Query `date` (`yyyy-MM-dd`, 2000–2100, sonst 400 Problem-Details mit `code` `invalid_date`); fehlt er (alte
  Clients), gilt heute in Europe/Berlin (wie `GET /api/overtime`). Unabhängig vom angefragten Monat: weiter der **aktuelle**
  Saldo, nicht der Stand am Monatsende (F5; Monatsende ist ein eigenes Issue).
- Die Berichte stellen nie um (auch nicht für Tester; das bleibt `GET /api/overtime/balance`). Tests:
  `OvertimeReportBalanceServiceTests`, `ReportBalanceValidationEndpointTests`, Emulator `ReportBalanceEmulatorTests`.

**Gleitzeit-Saldo (#536, Teil A2, Plan `server/thoughts/536-plan.md` Abschnitt 2):** reine Funktion
`OvertimeBalanceCalculator` (Route, Repository und Service seit A3, siehe „Gleitzeit-Saldo im Backend“). `Calculate(entries, ledger,
referenceDate, currentSettings)` rechnet `Saldo(R) = Startwert + Σ Tagesüberstunden(S ≤ d ≤ R) + Σ Korrekturen(S ≤ Datum ≤ R)`
bei jedem Aufruf vollständig neu (kein fortgeschriebener Wert). Eingaben ohne Firestore: `OvertimeLedger` (Stichtag `S`,
Startwert in ms, `OvertimeCorrection`s, Soll-Historie `TargetPeriod`s). Tagesüberstunden je Kalendertag (Tag aus der `id`,
`EntryDays.Of`, nie aus den Instants):
- **Gezählt** werden Arbeitseinträge mit Start und Ende. Ohne Ende zählt der Eintrag nicht, auch nicht seine Pausen und manuellen
  Überstunden (Entscheidung 6); mit Start steht sein Tag in `OpenEntryDates`. Ohne Start zählt er nicht und ist nicht offen.
- **Abwesenheit** (`vacation`/`sick`/`holiday`): der Tag zählt **einmal** mit Tagessoll als geleistet und als Soll, auch an einem
  freien Tag und auch bei zwei Abwesenheitseinträgen am selben Tag; manuelle Überstunden jedes Eintrags zählen.
- **Arbeit** netto (brutto − abgeschlossene Pausen), je Tag nicht gekappt, plus manuelle Überstunden. **Soll** = Tagessoll bei
  Abwesenheit oder gezählter Arbeit an einem Vertrags-Wochentag, sonst 0; Tage ohne Eintrag kein Soll (Entscheidung 5).
- **Berichte (F4):** `SumPeriod` und `CalculateDailyStat` zählen offene Einträge und doppelte Abwesenheiten nach derselben
  Regel (siehe „Offene Einträge und doppelte Abwesenheit in den Berichten“).
- **Soll-Historie (F3):** Tagessoll (`DailyTargetMs`, #535) mit dem Eintrag, der am Tag gilt (`SettingsAt`: jüngster mit
  `From ≤ d`, vor dem ersten der früheste); ohne Historie gelten `currentSettings`. Die Berichte bleiben bei den heutigen
  Einstellungen.
- **Korrekturen** zählen von `S` bis `R` einschließlich, nicht im Tagesanteil.
- Ergebnis `OvertimeBalanceResult`: `BalanceMs`, `ReferenceDayMs` (Tagesanteil von `R`, Basis fürs Live-Rechnen der Clients),
  `CorrectionsMs`, `OpenEntryDates` (aufsteigend), `Months` (jeder Kalendermonat von `S` bis `R`, auch leere, mit
  `OvertimeMs`, `CorrectionsMs`, laufendem `EndBalanceMs`), `LastCountedWorkEnd` (spätestes `workEnd` der gezählten Einträge,
  für `GET /api/overtime` nach der Umstellung). `R < S`: Saldo = Startwert, keine Monate.
- **Umstellung (2.4):** `Activate(entries, legacyMinutes, legacyLastUpdated, D, tz, settings)` → Stichtag `D`; enthielt der
  alte Saldo den Tag schon (`lastUpdated` liegt in `tz` auf `D`, `D` hat abgeschlossene Arbeit, jedes `workEnd ≤ lastUpdated`,
  Regel `dailyAlreadyStored`), wird der Tagesanteil nach der neuen Regel abgezogen, sonst bleibt der alte Wert; kaufmännisch auf
  ganze Minuten, `StartAdjustmentMinutes = StartMinutes − legacyMinutes`. So ändert sich die Zahl am Umstellungstag nicht.
- **Parität:** `testdata/report-parity/cases.json` (`ledger` + `expected.balance` an Berichtsfällen, `balanceCases`,
  `activation`; Format in der README dort), geprüft von `ReportParityTests`, Unit-Tests `OvertimeBalanceCalculatorTests`.

**Trend (#531):** `GET /api/reports/trend/{y}/{m}/{d}?granularity=week|month` → `TrendReportDto`
(`ReportCalculator.CalculateTrend`). Das Datum ist der Bezugstag des Clients (keine Server-Uhr).
`granularity` ist Pflicht und muss exakt `week` oder `month` sein, sonst 400. `buckets`: immer 12, älteste
zuerst, der letzte enthält den Bezugstag (laufende ISO-Woche bzw. laufender Monat, ggf. unvollständig);
`key` = `yyyy-Www` (ISO-Wochenjahr, `ISOWeek.GetYear`) bzw. `yyyy-MM`, `start`/`end` = UTC-Mitternacht des
ersten/letzten Kalendertags. Jeder Bucket rechnet mit demselben privaten Kern wie Wochen- und Monatsbericht
(`SumPeriod`): `workedMs` ist **netto** (= `TotalWorkedMs − TotalBreaksMs` der Berichte; Urlaub/Krank/Feiertag
mit Tagessoll), `targetMs` = Soll-Tage × Tagessoll (Regel siehe „Soll-Tage“), `overtimeMs` = `OvertimeMs`
des Wochen- bzw. `MonthlyOvertimeMs` des Monatsberichts (inkl. manueller Überstunden). **Kein Saldo:** der
gespeicherte Gleitzeit-Saldo fließt nicht in die Buckets ein (nur in `forecast`, #532), `cumulativeOvertimeMs` ist die laufende Summe ab 0. Buckets ohne
Eintrag: `hasData = false`, Werte 0. `weeklyTrend` (bei beiden Granularitäten): letzte abgeschlossene Woche = ISO-Woche
vor der Woche des Bezugstags, verglichen mit dem Mittel der vier Wochen davor; Wochen ohne Einträge zählen nicht,
Mittel kaufmännisch auf ganze ms gerundet (`AwayFromZero`), `deltaMs = lastWeekWorkedMs − averageWorkedMs`;
`null`, wenn die letzte Woche leer ist oder weniger als zwei Vergleichswochen Einträge haben. Es gelten die heutigen
Einstellungen für den ganzen Zeitraum. Daten über `WorkEntryRepository.GetRangeAsync` (alle berührten
Monatsdokumente parallel). Kein Premium-Check im Backend.

**Überstunden-Prognose (#532):** `TrendReportDto.forecast` (`OvertimeForecastDto`, additiv,
`ReportCalculator.CalculateOvertimeForecast`, aufgerufen aus `CalculateTrend`) bei **beiden** Granularitäten identisch:
`{targetDate, currentBalanceMs, averageWeeklyOvertimeMs, weeksUsed, remainingWeeks, projectedBalanceMs}`. Mittel = Summe der
Wochen-Überstunden (`SumPeriod`, = `OvertimeMs` des Wochenberichts inkl. manueller Überstunden, Abwesenheit wie #535) der
Wochen mit Einträgen unter den **acht abgeschlossenen ISO-Wochen vor der Woche des Bezugstags** ÷ deren Zahl (`weeksUsed`);
die laufende Woche und Wochen ohne Einträge zählen nicht. Weniger als **vier** Wochen mit Einträgen → `forecast: null`.
`targetDate` = 31.12. des Jahres des Bezugstags (`yyyy-MM-dd`). `remainingWeeks` = Kalendertage nach dem Bezugstag bis
einschließlich 31.12. ÷ 7, nicht gerundet (am 31.12. 0). `currentBalanceMs` = aktueller Saldo über
`OvertimeBalanceService.GetReportBalanceMsAsync` (parallel zu Einträgen und Einstellungen geladen): nicht umgestellt der
gespeicherte Saldo (Minuten × 60 000) wie bisher, umgestellt (#536 Teil A5) der neue Saldo am Ende des Bezugstags aus der Route
(wie `GET /api/overtime/balance`, stellt nie um). Nachträgliche Änderungen ändern damit auch die Prognose (Plan R10, gewollt). `projectedBalanceMs` = Saldo + **ungerundetes** Mittel ×
`remainingWeeks`, erst dann kaufmännisch auf ganze ms gerundet (`decimal`, `AwayFromZero`); `averageWeeklyOvertimeMs` ist
das ebenso gerundete Mittel, nur zur Anzeige. Künftiger Urlaub und Feiertage werden nicht berücksichtigt (das sagen die
Clients). `TrendRange` deckt das Acht-Wochen-Fenster ab. Kein Premium-Check im Backend.

**Jahresvergleich (#530):** `GET /api/reports/yearly-comparison/{year}?until=MM-dd` → `YearlyComparisonDto`
(`ReportCalculator.CalculateYearlySummary` je Jahr, dann `CalculateYearlyComparison`). Der bestehende
`/reports/yearly/{year}` (Urlaubsbilanz) bleibt unverändert. `year` 2001–2100 (das Vorjahr muss in 2000–2100 liegen),
sonst 400. `until` optional, genau `MM-dd` (ASCII-Ziffern, `TryParseUntil`); Tage, die es auch im Schaltjahr nicht
gibt (`02-30`, `13-01`), und jede andere Form ergeben 400. `02-29` ist gültig und gilt in einem Nicht-Schaltjahr als
`02-28`. In **beiden** Jahren zählen nur Einträge bis einschließlich des Stichtags; ohne `until` das ganze Jahr. Der
Client sendet `until` nur für das laufende Jahr, das Backend nutzt keine Server-Uhr. `until` in der Antwort = der
übergebene Wert oder `null`. `current`/`previous` (`YearlySummaryDto`): jeder der 12 `months` rechnet mit `SumPeriod`
wie der Monatsbericht, die Jahreswerte sind die Summen der Monate. `totalWorkedMs` und `months[].workedMs` sind
**netto** (= `TotalWorkedMs − TotalBreaksMs` des Monatsberichts; Urlaub/Krank/Feiertag mit Tagessoll), `totalBreaksMs`
die Pausen, `overtimeMs` = `MonthlyOvertimeMs` (inkl. manueller Überstunden) bzw. deren Jahressumme, `workDays` wie im
Monatsbericht. **Kein Saldo:** der gespeicherte Gleitzeit-Saldo fließt nirgends ein. Monate nach dem Stichtag sind 0.
`vacationDays`/`sickDays`/`holidayDays`: ein Eintrag = ein Tag, auch am Wochenende (Regel wie `CalculateYearlyLeave`,
`holiday` analog), bis zum Stichtag. `hasData = false`, wenn im abgeschnittenen Jahr kein Eintrag existiert. `delta` =
`current − previous` je Feld (`workedMs`, `overtimeMs`, `workDays`, `vacationDays`, `sickDays`, `holidayDays`), `null`,
wenn `previous.hasData` `false` ist. `workedPercent` = `delta.workedMs ÷ previous.totalWorkedMs × 100`, kaufmännisch auf
eine Nachkommastelle (`decimal`, `AwayFromZero`: +12,35 → 12,4, −12,35 → −12,4), `null`, wenn
`previous.totalWorkedMs` 0 ist (z. B. nur offene Einträge). **Für beide Jahre gelten die heutigen Einstellungen**
(Wochenstunden, Arbeitstage), weil frühere nicht gespeichert sind. Daten: beide Jahre parallel über `GetRangeAsync`
(1.1. bis Stichtag, höchstens 24 Monatsdokumente). Kein Premium-Check im Backend (nur in den Clients).

**Netto je Tag und Woche (#551, Teil 1 Backend):** `ReportDayDto` (`days[]` in Wochen- und Monatsbericht) und `ReportWeekDto`
(`weeks[]` im Monatsbericht) haben zusätzlich `netWorkedMs` (hinten angefügt, rein additiv). `workedMs`/`totalWorkedMs` bleiben
**brutto** (Start→Ende, Urlaub/Krank/Feiertag mit Tagessoll), `netWorkedMs` = brutto − abgeschlossene Pausen des Tages bzw. der
Woche (Regel wie `TotalBreaksMs`, offene Pausen zählen nicht; Abwesenheit = Tagessoll). Je Tag **nicht bei 0 gekappt**: ein abgeschlossener
Eintrag mit längerer Pause als Arbeitszeit ergibt netto negativ (ein Eintrag ohne Ende zählt seit #536 F4 nicht, netto 0). `weeks[].netWorkedMs` summiert nur Tage des Monats.
Invarianten: Summe `days[].netWorkedMs` = `totalWorkedMs − totalBreaksMs` (Woche und Monat), Summe `weeks[].netWorkedMs` = derselbe
Wert, je Tag `netWorkedMs ≤ workedMs`. Trend, Jahresvergleich und `CalculateDailyStat` unverändert. Web/Mobile nutzen die Felder
noch nicht (die Paritätstests ignorieren sie bis #551 Web/Mobile). Deploy-Reihenfolge: API vor Clients.

**Home-Office und Insights (#537, Teil 1 Backend):** Beide Regeln sind **1:1 aus Mobile** übernommen (Entscheidung
26.11.2026: keine Zahl ändert sich), nicht aus `ReportCalculator`; Web und Mobile stellen danach nur dar. Kalendertag eines
Eintrags = `EntryDays.Of` (wie Mobile `entryDay`/Web `entryDayKey`: aus der `id` `yyyy-MM-dd`, sonst UTC-Felder von `date`).
Daten über `GetRangeAsync`, Einstellungen je Profil (`profileId`), kein Premium-Check.
- `GET /api/reports/home-office/{year}` → `HomeOfficeReportDto` (`HomeOfficeCalculator`, Quelle die frühere Mobile-Rechnung `calculateHomeOfficeStats`, seit #598 entfernt):
  gezählt werden Kalendertage mit `type == work` und `workStart` (offene Einträge zählen, leere nicht); Urlaub/Krank/Feiertag
  nie, auch mit Flag. Mehrere Einträge am Tag zählen einmal, Home-Office, wenn irgendeiner das Flag trägt; Wochenenden zählen.
  `homeOfficeRatio` = `homeOfficeDays ÷ totalDays` (Double, ungerundet), `null` ohne Bezugstage; `months` immer 12 (je Monat
  dieselben Felder, Summen = Jahreswerte), `homeOfficeDates` aufsteigend als `yyyy-MM-dd`. Jahr 2000–2100 (wie `/yearly`).
- `GET /api/reports/insights/{y}/{m}/{d}?tz=Europe/Berlin` → `InsightsReportDto` (`InsightsCalculator`, Quelle
  die frühere Mobile-Rechnung `insights_utils.dart`, seit #598 entfernt). Fenster `from`..`to` = 1. des Monats zwei Monate vor dem Bezugsmonat bis
  Monatsletzter des Bezugsmonats (ganze Monate, auch Tage nach dem Bezugstag). `tz` Pflicht, IANA-Name
  (`TryParseTimeZone`: `TimeZoneInfo.TryFindSystemTimeZoneById` + `HasIanaId`, kein `localtime`/`..`), sonst 400; keine
  Server-Uhr/-Zone. Tagessoll `dailyTargetMs` = `DailyTargetMs` (#535). Zeitpunkte werden wie an der Mobile-Lesegrenze
  (`roundToMinute`) auf die volle Minute **abgeschnitten**; effektiv = Ende − Start − abgeschlossene Pausen, nur mit Start und
  Ende, nie negativ. Gerechnet in µs, Mittel ganzzahlig zur Null hin geteilt, Ausgabe in ms zur Null hin abgeschnitten (Dart
  `~/`, `inMilliseconds`). `weekdayAverages`: nur `work` mit Start und Ende, je Eintrag ein Wert, Wochentag aus dem
  Kalendertag, nur Wochentage mit Daten; `deviationMs` = Mittel des Wochentags − Mittel aller Einträge. `overtimeStreak`:
  Zeitraum erster bis letzter Tag mit `work`-Eintrag (auch ohne Start); ein Vertragstag zählt, wenn **ein einzelner**
  Eintrag effektiv > Tagessoll ist (nicht summiert); Vertragstag ohne das (auch Urlaub/Krank/Feiertag, Tag ohne Eintrag)
  setzt auf 0, freie Wochentage unterbrechen nicht; `currentStreak` am Ende des Zeitraums, `isWarning` ab 5
  (`warningThresholdDays`); ohne Einträge oder Arbeitstage 0/0. `startTimeHeatmap`: `work` mit Start (offene mit effektiv 0,
  also −Soll), Stunde des Starts in `tz`, Wert effektiv − Soll, nur Stunden mit ≥ 2 Einträgen, aufsteigend.
- **Gemeinsame Testfälle:** `testdata/insights-parity/` und `testdata/home-office-parity/` (Backend `AnalyticsParityTests`,
  Mobile `analytics_backend_parity_tz_test.dart`, Lesegrenze der Antworten; erwartete Werte per `ANALYTICS_PARITY_UPDATE=1`).
- **Clients:** Web (#590) und Mobile (#537 Teil 3) nutzen beide Endpunkte für angemeldete Nutzer (Mobile: Insights-Tab und
  Home-Office-PDF für Monat/Jahr, `tz` = Systemzeitzone des Geräts; Details `mobile/CLAUDE.md`, „Home-Office und Insights vom
  Backend (#537)“). Mobile prüft in `analytics_backend_parity_tz_test.dart`, dass die erwarteten Antworten über die
  Lesegrenze unverändert ankommen (die lokale Gast-Rechnung ist seit #598 entfernt).
- **Laufzeit:** Die Zeitzonen kommen aus der tzdata des Containers (`aspnet:10.0`, `InvariantGlobalization` stört IANA-Namen
  nicht). Fehlt tzdata im Image, antwortet der Endpunkt für jede Zone mit 400.

**Gemeinsame Testfälle (#535):** `testdata/report-parity/cases.json` (Repo-Wurzel) prüft Backend
(`ReportParityTests`), Web (`report-calculator.parity.tz.spec.ts`) und Mobile
(`report_calculator_parity_tz_test.dart`) mit denselben Fällen. Die erwarteten
Werte erzeugt das Backend (`REPORT_PARITY_UPDATE=1`, siehe `testdata/report-parity/README.md`).

## Regeln

- **Auth:** Jeder fachliche Endpunkt liegt in der `/api`-Gruppe mit `RequireAuthorization()`.
  Ausnahme ist nur `/health`. Neue Endpunkte in `EndpointAuthTests` aufnehmen (401 ohne Token).
- **Arbeitszeit-Profile (#239):** Endpunkte für profil-gebundene Daten nehmen `string? profileId`
  als Query-Parameter. `null` oder `"default"` = bisheriger Pfad `users/{uid}/...`.
- **Abwärtskompatibel:** Die App-Versionen im Play Store rufen ältere Vertragsformen auf.
  Felder nur hinzufügen, nicht umbenennen oder entfernen. Neue Pflichtfelder brauchen
  einen Default.
- **Rechenlogik:** Backend = kanonisch. Änderungen in `Domain/` im Web
  (`web/src/app/domain/services/`) nachziehen und im PR vermerken.
- **Firestore-Security-Rules:** Das Backend nutzt einen Service-Account und umgeht die Rules.
  Clients lesen aber direkt per `onSnapshot` — neue Pfade brauchen trotzdem eine Regel in
  `web/firestore.rules` (manuelles Deploy, siehe `CONTRIBUTING.md`).
- **Keine Secrets im Repo.** Credentials kommen aus `FIREBASE_SERVICE_ACCOUNT_BASE64`
  (Prod) bzw. `FIRESTORE_EMULATOR_HOST` (Tests), sonst Application Default Credentials.

## Tests

- Unit-Tests für `Domain/` und `FirestoreMappings` ohne Firestore.
- Endpunkt-Tests mit `WebApplicationFactory<Program>`.
- Repository-Tests gegen den Firestore-Emulator (`Integration/`, Testcontainers) als
  `[SkippableFact]`.
- Tests dürfen nicht vom aktuellen Datum abhängen.

## Deployment

Push auf `main` → `.github/workflows/deploy-api.yml` baut, pusht das Image
`riksorax/work-time-manager-api` und deployt auf Hetzner. Health-Check:
`https://api.work-time-manager.app/health`. Rollback: `CONTRIBUTING.md`.

## Fehler-Tracking

Sentry (`Sentry.AspNetCore`) fängt unbehandelte Exceptions im Request-Pipeline automatisch ab —
kein Code pro Endpunkt nötig. Aktiv nur, wenn `Sentry:Dsn` konfiguriert ist (Secret `SENTRY_DSN_API`,
siehe `CONTRIBUTING.md`); lokal/CI bleibt es aus. Neue Fehler landen über die Sentry-GitHub-Integration
automatisch als Issue mit Label `bug` (siehe Root-`CLAUDE.md`, „Fehler-Monitoring") und werden von
`/auto-bugfix` aufgegriffen.

**Sentry-Filter (#438–#440):** `SentryClientCancellationFilter` (`SetBeforeSend` in `Program.cs`) verwirft Events, deren Exception-Kette eine `OperationCanceledException` oder `RpcException(Cancelled)` enthält — der Client hat den Request abgebrochen, das ist kein Serverfehler.

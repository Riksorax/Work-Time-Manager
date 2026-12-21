# Technische Planung #536, #597, #580 (Release 1.10 „Aerith“)

Stand 04.12.2026, `cross-platform-coordinator`. Grundlage: Issue-Texte #536 (Entscheidungen 1–8 des Repo-Inhabers,
verbindlich), #597, #580, Vorgabe vom 04.12.2026 (jetzt umsetzen, in Play Closed Testing vor dem Produktions-Rollout
testen; Entscheidung 8 gilt weiter). Kein Feature-Code; dieser Plan ist der Vertrag für die Teil-PRs. Wo er nicht trägt,
hält der umsetzende Agent an und meldet es (`koordination.md`, „Schaltzentrale“).

Kurzform:

- **Rollout:** Es gibt nur die Produktions-API. Die Backend-Teile gehen **inaktiv** nach Produktion. Das neue Modell
  schaltet das Backend **je Nutzer und Profil** ein, gesteuert über ein nur serverseitig lesbares Dokument
  `server_config/overtime_ledger` (Tester-Liste, Stichtag für alle). Die Umstellung wird beim ersten Saldo-Abruf eines
  1.10-Clients festgeschrieben und gilt dann für alle Clients dieses Nutzers (auch alte App-Versionen und alte Web-Tabs).
- **Reihenfolge:** #597 (Einstellungen) vor den #536-Clients; Backend → Web → Mobile; #580 zuletzt in Mobile.

---

## 0. Ist-Befund: Wie kommt das Backend zu den Testern?

| Befund | Quelle |
|---|---|
| Es gibt **eine** API (`https://api.work-time-manager.app`) und **ein** Firebase-Projekt (`worktime-56c7a`). Keine Staging-Umgebung. | `server/docker-compose.yml`, `CONTRIBUTING.md` „Deployment“ |
| Closed-Testing-Builds nutzen die Produktions-API: `--dart-define=API_URL="https://api.work-time-manager.app"`. | `.github/workflows/flutter-production.yml` |
| Der AAB-Upload in den geschlossenen Track passiert **nur** beim Push auf `main` (`workflow_dispatch` baut ohne Upload). | `flutter-production.yml` |
| Derselbe Push auf `main` deployt **API und Web** sofort für alle (`deploy-api.yml`, `deploy-angular.yml`, beide `on: push: main`, kein Pfadfilter). | `.github/workflows/deploy-*.yml` |
| Der Produktions-Rollout der App ist eine manuelle Freigabe des Tracks in der Play Console. | `CONTRIBUTING.md` „Release“ |

**Folge:** Sobald 1.10.0 im Dezember nach `main` geht, damit die Tester die App bekommen, laufen API **und Web 1.10 für
alle Nutzer**. Eine Steuerung über „die neue App-Version aktiviert das neue Modell“ reicht deshalb nicht: Web 1.10 würde
alle Web-Nutzer vor dem Jahreswechsel umstellen (Verstoß gegen Entscheidung 8). Die Steuerung muss im Backend liegen und
je Nutzer gelten. Daraus folgt auch: **Web und Mobile 1.10 müssen beide Wege können** („legacy“ = heutiges Verhalten,
„ledger“ = neues Modell); welcher gilt, sagt die Antwort des Backends. Der Legacy-Weg wird nach dem vollständigen Rollout
und `force_update` in einem Folge-Issue (1.11) entfernt.

### 0.1 Vorschlag: serverseitiger Schalter je Nutzer (empfohlen)

- Dokument **`server_config/overtime_ledger`** (nur Backend liest es; Clients haben keinen Zugriff, siehe Rules):
  ```jsonc
  {
    "enabled": true,                 // Not-Aus: false = keine NEUEN Umstellungen (bestehende bleiben)
    "testerUids": ["<uid>", "…"],    // dürfen sofort umstellen
    "activeFrom": "2027-01-20"       // yyyy-MM-dd oder null/fehlend: ab diesem Bezugstag dürfen alle umstellen
  }
  ```
  Fehlt das Dokument oder ist `enabled` nicht `true`, stellt niemand um. Das Backend liest es mit 5 Minuten Cache.
  Bewusst **nicht** `app_config/` (öffentlich lesbar, Tester-UIDs wären für jeden sichtbar) und **nicht** `users/{uid}`
  (der Nutzer darf dort selbst schreiben).
- **Berechtigt** ist ein Abruf, wenn `enabled == true` und (`uid ∈ testerUids` oder Bezugstag des Clients `≥ activeFrom`).
- **Umstellung** (einmalig je Nutzer und Profil) passiert nur in `GET /api/overtime/balance` (neuer Endpunkt, den nur
  1.10-Clients aufrufen), wenn berechtigt und noch nicht umgestellt: Startwert und Stichtag werden in
  `overtime/ledger` festgeschrieben (Abschnitt 1.2, 2.4). Ab dann gilt das neue Modell für **alle** Endpunkte dieses
  Profils, unabhängig davon, welcher Client fragt. Damit ist Entscheidung 4 je Nutzer konsistent: altes
  `PUT /api/overtime` wird für ein umgestelltes Profil angenommen und nicht angewendet, egal ob es von der alten App, einem
  alten Web-Tab oder einem 1.10-Client im Legacy-Weg kommt.
- **Nicht umgestellte** Nutzer (alle außer Testern bis `activeFrom`): Backend verhält sich exakt wie heute; 1.10-Clients
  bekommen `mode: "legacy"` und rechnen/schreiben wie bisher.
- **Gast-Modus** (kein Server): fester Umstellungstag im Client `2027-01-01` (Konstante in Web und Mobile). Er liegt
  nach dem 31.12. und vor dem Produktions-Rollout, Tester können den Gast-Weg im Januar noch im Closed Testing prüfen.

**Ablauf für den Repo-Inhaber:**

1. Dezember: Release 1.10.0 nach `main` (Closed Testing). API und Web laufen, niemand ist umgestellt.
2. `web/firestore.rules` manuell deployen (Abschnitt 1.4).
3. In der Firebase-Konsole `server_config/overtime_ledger` anlegen: `enabled: true`, `testerUids: [...]`, kein
   `activeFrom`. Tester öffnen App 1.10 oder Web, das Profil wird umgestellt.
4. Januar (nach dem 01.01.): `activeFrom` auf den Tag des Play-Rollouts setzen und den Track in Produktion freigeben.
   Ab dann stellt jeder Nutzer beim ersten Öffnen von App 1.10 oder Web um.
5. Nach dem Rollout `app_config/version`: `min_version: 1.10.0`, `force_update: true` (Entscheidung 4).
6. Not-Aus: `enabled: false` stoppt neue Umstellungen sofort (≤ 5 min). Rückweg für ein einzelnes Profil:
   `overtime/ledger` löschen; dann gilt wieder der eingefrorene `overtime/balance`-Wert (Abweichungen seit der
   Umstellung von Hand per altem „Saldo anpassen“ nachziehen).

### 0.2 Alternativen (kurz)

| Alternative | Warum nicht |
|---|---|
| Die neue App-Version selbst stellt ihren Nutzer um | Web 1.10 geht im Dezember für alle live; Web-Nutzer würden vor dem 31.12. umgestellt. Nur mit zusätzlichem Web-Schalter möglich, dann ist der Server-Schalter einfacher. |
| Flag in `app_config` (öffentlich, von Clients gelesen) | Clients müssten über den Modus entscheiden; ein alter Client kennt das Flag nicht, Entscheidung 4 wäre nicht je Nutzer konsistent. Tester-UIDs öffentlich. |
| Staging-API mit eigenem Firebase-Projekt | Viel Infrastruktur (zweiter Container, zweites Projekt, Secrets, Build-Variante); Tester hätten nicht ihre echten Daten. |
| 1.10 erst im Januar nach `main` | Kein Closed Testing vor dem Rollout (Vorgabe vom 04.12. verfehlt). |
| Schalter als Feld im Nutzerdokument `users/{uid}` | Der Nutzer kann es per Rules selbst schreiben. |

### 0.3 Startwert für Tester vor Neujahr und der 31.12.

- Ein Tester, der am Tag D im Dezember umstellt, bekommt als Startwert seinen gespeicherten Saldo von D (Entscheidung 3,
  genaue Regel 2.4). Die Zahl ändert sich an D nicht.
- Sein Saldo zum 31.12. ist dann **bereits der des neuen Modells**: Startwert + Überstunden der Einträge D … 31.12. +
  Korrekturen. Unterschiede zum alten Modell entstehen nur aus den gewollten Korrekturen (nachträgliche Änderungen wirken,
  offene Einträge zählen nicht, gleiches Ergebnis auf jedem Gerät). Der Wert zum 31.12. ist ab dann nachvollziehbar
  (`months[].endBalanceMs` für 2026-12).
- Für alle anderen Nutzer: Umstellung frühestens an `activeFrom` (Januar). Ihr Startwert ist der gespeicherte Saldo, der
  den 31.12. schon enthält (wie bisher von den alten Clients fortgeschrieben). Einträge vor dem Stichtag (also auch
  Dezember-Einträge, die im Januar noch geändert werden) wirken nicht mehr auf den Saldo, genau wie heute.
- Wer als Tester den 31.12. im alten Modell abschließen will, steht nicht in `testerUids` und testet ab dem 01.01.
  (Frage F2).

---

## 1. Vertrag

### 1.1 Firestore-Pfade (Flutter-kanonisches Format, Profilbezug wie gehabt)

Standard-Profil unter `users/{uid}/…`, Zusatzprofile unter `users/{uid}/profiles/{profileId}/…` (`ProfileScope`).
Alles Neue liegt in der **bestehenden** Collection `overtime`; damit greifen Profil-Löschung
(`WorkProfileRepository.DeleteAsync` löscht `work_entries`, `overtime`, `settings`) und Konto-Löschung
(`onUserDeleted`, rekursiv) ohne Änderung.

| Daten | Pfad | Felder | Schreibt |
|---|---|---|---|
| Saldo alt (unverändert) | `…/overtime/balance` | `minutes` (int), `lastUpdated` (Timestamp) | Legacy-Clients; nach der Umstellung niemand mehr (eingefroren) |
| **Umstellung, Startwert, Stichtag, Korrekturen, Soll-Historie** | `…/overtime/ledger` | siehe unten | **nur Backend** |
| **Steuerung** | `server_config/overtime_ledger` | `enabled`, `testerUids`, `activeFrom` | Repo-Inhaber in der Konsole |

`overtime/ledger`:

```jsonc
{
  "version": 1,
  "startDate": "2027-01-20",          // Stichtag yyyy-MM-dd (lokaler Kalendertag des Clients bei der Umstellung)
  "startMinutes": 754,                // Startwert in Minuten (int, darf negativ sein)
  "activatedAt": Timestamp,           // Zeitpunkt der Umstellung
  "legacyMinutes": 812,               // Saldo aus overtime/balance zum Zeitpunkt der Umstellung (Nachweis)
  "legacyLastUpdated": Timestamp|null,
  "startAdjustmentMinutes": -58,      // startMinutes − legacyMinutes (Abzug des schon enthaltenen Stichtag-Anteils, 2.4)
  "source": "tester" | "rollout",     // wodurch berechtigt (Auswertung)
  "corrections": {                    // Map statt Subcollection: wenige Einträge, ein Lesezugriff, von Löschungen erfasst
    "<id>": { "date": "2027-02-03", "minutes": 90, "note": "Abgleich Zeiterfassung", "createdAt": Timestamp }
  },
  "targetHistory": [                  // Soll-Historie für den Saldo (Frage F3; erster Eintrag = Einstellungen bei der Umstellung)
    { "from": "2027-01-20", "weeklyTargetHours": 40, "workdays": [1,2,3,4,5] }
  ]
}
```

- `corrections`-Schlüssel: vom Backend erzeugte ID (`Guid.NewGuid().ToString("N")`). Grenze: höchstens 500 Korrekturen je
  Profil (400 darüber), weit unter dem 1-MiB-Dokumentlimit.
- Map-Updates einzeln (`Update("corrections.<id>", …)` bzw. `FieldValue.Delete`), Umstellung per `CreateAsync`
  (schlägt bei paralleler Umstellung von zwei Geräten fehl → das Backend liest den Gewinner und rechnet damit).
- Mapping ausschließlich über `FirestoreMappings` (neues POCO `OvertimeLedgerDocument`).
- Keine Migration von Bestandsdaten: fehlt `ledger`, ist das Profil „legacy“.

### 1.2 Umstellungs-Status

Ein Profil ist **umgestellt**, wenn `…/overtime/ledger` existiert. Sonst „legacy“. Es gibt keinen weiteren Status. Die
Berechtigung (0.1) wird nur im Moment der Umstellung geprüft; eine spätere Änderung der Tester-Liste stellt niemanden
zurück.

### 1.3 Endpunkte (alle unter `/api`, authentifiziert, UID aus dem Token, optional `?profileId=`)

Alle neuen Endpunkte in `EndpointAuthTests` (401 ohne Token). Kein Premium-Check (der Saldo ist Free). Dauern in ms,
Kalendertage als `yyyy-MM-dd` (Entscheidungen „API-Verträge“). Bezugstag kommt vom Client.

**#597**

| Methode | Route | Verhalten |
|---|---|---|
| PATCH | `/api/settings?profileId=` | Body `SettingsPatchDto`: alle Felder optional (`weeklyTargetHours`, `workdays`, `notification*`, `notify*`, `vacationDaysPerYear`, `bundesland`, `showWorkLocationOnDashboard`, `showHomeOfficeOnDashboard`) plus optional `effectiveDate` (`yyyy-MM-dd`, nur für die Soll-Historie, 1.5). Gemergt werden **nur gesetzte Felder** (`SetOptions.MergeFields`), kein Lesen vorher. Validierung wie PUT (Urlaub 0–366, Bundesland-Whitelist bzw. `""` = löschen) plus `weeklyTargetHours` 0–168, `workdays` nur 1–7 ohne Duplikate, sonst 400. Leerer Body = 400. Antwort: vollständiges `SettingsDto` (Form wie GET). |
| PUT | `/api/settings` | unverändert (alte Clients). Schreibt zusätzlich die Soll-Historie, wenn das Profil umgestellt ist und sich Wochenstunden/Arbeitstage ändern (Datum = Bezugstag Europe/Berlin, alte Clients senden keins). |

**#536**

| Methode | Route | Verhalten |
|---|---|---|
| GET | `/api/overtime/balance?date=yyyy-MM-dd&tz=<IANA>&profileId=` | Saldo mit Stand und Verlauf. `date` Pflicht (fehlt/ungültig/außerhalb 2000–2100 → 400). `tz` optional (Standard `Europe/Berlin`, ungültig → 400), wird nur bei der Umstellung gebraucht (2.4). Stellt bei Berechtigung um (einzige Stelle). Antwort `OvertimeBalanceDto` (unten). |
| GET | `/api/overtime/corrections?profileId=` | Liste `OvertimeCorrectionDto[]`, absteigend nach `date`, dann `createdAt`. Legacy-Profil → 409 `ledger_inactive`. |
| POST | `/api/overtime/corrections?profileId=` | Body `{ date, amountMs?, targetBalanceMs?, note? }`, **genau eins** von `amountMs`/`targetBalanceMs` (sonst 400). `targetBalanceMs` = „Saldo anpassen“: das Backend bucht die Differenz zum Saldo am Ende von `date` (Entscheidung 2, Rechnung im Backend, kein veralteter Client-Wert). Beträge ganze Minuten (Vielfaches von 60 000, sonst 400), Betrag ≠ 0 bei `amountMs`, \|Betrag\| ≤ 100 000 min. `date` ≥ `startDate` (sonst 400 `before_start`), 2000–2100. `note` ≤ 200 Zeichen, getrimmt, leer = ohne. Differenz 0 bei `targetBalanceMs` → 200 mit `{ correction: null, balance }`, sonst 201 mit `{ correction, balance }` (`balance` = `OvertimeBalanceDto` zum `date`). Legacy-Profil → 409 `ledger_inactive`. |
| DELETE | `/api/overtime/corrections/{id}?profileId=` | 204; unbekannte ID → 404; Legacy-Profil → 409. |
| GET | `/api/overtime` | **Legacy-Profil:** unverändert. **Umgestellt:** `{ minutes, lastUpdated }` aus der neuen Rechnung zum Bezugstag Europe/Berlin (alte Clients senden keinen Tag): `minutes` = Saldo kaufmännisch auf Minuten, `lastUpdated` = spätestes `workEnd` der gezählten Arbeitseinträge (sonst `activatedAt`). Damit funktioniert die „lastUpdated ist heute“-Heuristik alter Clients ohne Doppelzählung (heute abgeschlossen → heute; heute offen/leer → früher). |
| PUT | `/api/overtime` | **Legacy-Profil:** unverändert (inkl. `keepLastUpdated`, #406). **Umgestellt:** 200, **nichts wird geschrieben**, Antwort wie GET oben (Entscheidung 4). |
| GET | `/api/reports/monthly/{y}/{m}` | additiv `?date=` (optional). Umgestellt: `totalOvertimeMs` = neuer Saldo zum `date` (fehlt: Bezugstag Europe/Berlin). Legacy: wie heute. Bedeutung „aktueller Saldo“ (#535) bleibt (Frage F5). |
| GET | `/api/reports/trend/…` | Umgestellt: `forecast.currentBalanceMs` = neuer Saldo zum Bezugstag; Prognose sonst unverändert (#532). |

`OvertimeBalanceDto`:

```jsonc
{
  "mode": "ledger",                 // "legacy" | "ledger"
  "date": "2027-02-03",             // Bezugstag (Echo)
  "balanceMs": 45240000,            // Saldo am Ende des Bezugstags: Startwert + abgeschlossene Tage ≤ date + Korrekturen ≤ date
  "referenceDayMs": 1800000,        // davon Beitrag des Bezugstags (0: kein oder offener Eintrag); Basis fürs Live-Rechnen
  "startDate": "2027-01-20",        // ledger: Stichtag; legacy: null
  "startBalanceMs": 45240000,       // ledger: Startwert; legacy: null
  "correctionsMs": 5400000,         // Summe der Korrekturen ≤ date (legacy 0)
  "openEntryDates": ["2027-02-01"], // offene Arbeitseinträge ab Stichtag bis date, zählen (noch) nicht (#404); legacy []
  "months": [                       // ledger: Stichtag-Monat … Monat von date, aufsteigend; legacy []
    { "month": "2027-01", "overtimeMs": 3600000, "correctionsMs": 0, "endBalanceMs": 48840000 }
  ],
  "lastUpdated": null               // nur legacy: lastUpdated aus overtime/balance (spart den zweiten Aufruf, #596 K2)
}
```

Im Legacy-Modus ist `balanceMs` = `minutes × 60 000` aus `overtime/balance` und `referenceDayMs` 0; die 1.10-Clients rechnen
dann wie heute (Heuristik mit `lastUpdated`). Felder nur hinzufügen, nie umdeuten.

Fehlerfälle gesammelt: 400 (Datum, tz, Beträge, Notiz, `before_start`, beide/keins von `amountMs`/`targetBalanceMs`,
PATCH leer oder ungültig), 401 (ohne Token), 404 (Korrektur unbekannt), 409 `ledger_inactive` (Korrekturen auf
Legacy-Profil). Problem-Details mit `code`, damit Clients unterscheiden können.

### 1.4 `web/firestore.rules`

Clients lesen den Saldo nur über die API. Trotzdem darf kein Client `overtime/ledger` schreiben (sonst ließe sich der
Startwert direkt verbiegen). Änderung an beiden `overtime`-Blöcken (Root und `profiles/{profileId}`):

```
match /overtime/{doc} {
  allow read: if isOwner(userId);
  allow write: if isOwner(userId) && doc != 'ledger';
}
```

`server_config/{doc}` bekommt keine Regel (Standard: verweigert); ein Kommentar in der Datei erklärt das. **Manuelles
Deploy** (`firebase deploy --only firestore:rules --project worktime-56c7a`) vor dem Anlegen von
`server_config/overtime_ledger`. Rules-Test (Emulator) in `web/` ergänzen, falls vorhanden, sonst im PR als manueller
Prüfschritt.

### 1.5 Soll-Historie (abhängig von Frage F3, Empfehlung: ja)

Heute rechnen alle Auswertungen mit den **heutigen** Einstellungen. Für einen Saldo, der bei jedem Abruf neu gerechnet
wird, hieße das: Wer im Juni von 40 auf 30 Wochenstunden wechselt, verändert den Saldo für alle Tage seit dem Stichtag.
Das alte Modell hat vergangene Tage eingefroren. Vorschlag: Das Backend führt im `ledger` eine Soll-Historie
(`targetHistory`), nur für den Saldo:

- Erster Eintrag bei der Umstellung = Einstellungen in diesem Moment, `from` = Stichtag.
- Jeder Schreibvorgang auf `settings` (PATCH, PUT) eines umgestellten Profils, der `weeklyTargetHours` oder `workdays`
  ändert, hängt `{ from: effectiveDate, … }` an (gleiches `from` ersetzt; `effectiveDate` vom Client = sein „heute“,
  alte Clients: Europe/Berlin). Schreiben in einem Batch mit dem Settings-Update.
- Der Saldo rechnet jeden Tag mit dem Eintrag, der an diesem Tag gilt. Berichte (Monat, Woche, Trend, Jahresvergleich)
  bleiben bei den heutigen Einstellungen (keine Änderung ihrer Bedeutung). Folge: Nach einer Soll-Änderung passt die
  Summe der Monatsüberstunden im Bericht nicht mehr exakt zum Saldo-Verlauf; im Bericht steht das schon heute
  („rechnet mit den heutigen Einstellungen“).
- Gast-Modus: dieselbe Historie lokal.

Ohne Soll-Historie (F3 = nein) entfällt `targetHistory` und `effectiveDate`; dann im Release-Text und in den Einstellungen
darauf hinweisen, dass eine Soll-Änderung rückwirkend ab Stichtag wirkt.

---

## 2. Rechenregel (Backend kanonisch, `server/src/WorkTimeManager.Api/Domain/`)

### 2.1 Neue reine Funktion

`OvertimeBalanceCalculator.Calculate(entries, ledger, referenceDate, settingsAt) → OvertimeBalanceResult` (neue Datei in
`Domain/`, ohne DI/Firestore). `entries` = alle Einträge von `startDate` bis `referenceDate` (`GetRangeAsync`).

```
balance(R) = startMs
           + Σ dayOvertime(d)   für Stichtag S ≤ d ≤ R
           + Σ correction.ms     für S ≤ correction.date ≤ R
```

`dayOvertime(d)` je Kalendertag (Tag aus der `id` bzw. dem days-Map-Schlüssel, nie aus Zeitzonen):

1. **Offene Arbeitseinträge zählen nicht** (Entscheidung 6): `type == work` mit `workEnd == null` wird für den Tag ganz
   ignoriert, auch seine Pausen und manuellen Überstunden. Er erscheint in `openEntryDates`.
2. **Abwesenheit** (`vacation`, `sick`, `holiday`): Gibt es am Tag mindestens einen Abwesenheitseintrag, zählt der Tag
   **einmal** mit Tagessoll als geleistet und als Soll (Entscheidung 6, #535). Manuelle Überstunden jedes Eintrags zählen.
3. **Arbeit**: Summe netto (brutto − abgeschlossene Pausen) der abgeschlossenen Arbeitseinträge, je Tag nicht gekappt
   (wie `SumPeriod`), plus manuelle Überstunden.
4. **Soll**: Tagessoll, wenn der Tag eine Abwesenheit hat oder (abgeschlossene Arbeit und Wochentag ∈ Arbeitstage).
   Sonst 0. Tage ohne Eintrag: kein Soll (Entscheidung 5). Tagessoll wie `DailyTargetMs` (#535), mit der an `d` gültigen
   Soll-Historie (1.5).
5. `dayOvertime = (Abwesenheit ? Tagessoll : 0) + Arbeit netto − Soll + manuell`.

`referenceDayMs = dayOvertime(R)` (0, wenn R < S). `months[]` = dieselben Summen je Kalendermonat, `endBalanceMs` laufend.

Im Firestore-Format gibt es je Profil und Tag nur einen Eintrag (days-Map); „zwei Abwesenheiten am selben Tag“ entsteht
heute nur rechnerisch, wenn die Eingabeliste zwei Einträge desselben Tages enthält (`SumPeriod` addiert dann zweimal
das Tagessoll als geleistet, aber nur einmal als Soll → +Tagessoll Überstunden). Die neue Regel fasst je Tag zusammen;
ein Paritätsfall mit zwei Einträgen desselben Tags sichert das ab.

### 2.2 Unterschiede zur heutigen Rechnung

| Stelle | Heute | Neu (Saldo) |
|---|---|---|
| `ReportCalculator.SumPeriod` (Woche, Monat, Trend, Prognose, Jahresvergleich) | Offener Eintrag: Start gesetzt → Tag kommt in `WorkDays` → **Soll zählt**, abgeschlossene Pausen ziehen ab (Fall `eintrag-ohne-ende`: Minusstunden) | zählt nicht |
| `SumPeriod`, zwei Abwesenheiten am selben Tag | geleistet 2× Tagessoll, Soll 1× → +Tagessoll | einmal |
| `CalculateDailyStat` | Netto je Eintrag bei 0 gekappt (`NetWorkMs`), `SumPeriod` nicht | wie `SumPeriod` (nicht gekappt) |
| Altes Modell (Clients) | Saldo ändert sich nur, wenn ein Dashboard den Tag abschließt; Änderungen in den Berichten, Schnelleintrag, Batch, Löschen wirken nicht; abhängig vom Gerät; Heuristik `lastUpdated == heute` (#372/#379/#385/#406) | jede Änderung ab Stichtag wirkt beim nächsten Abruf |
| Web-Dashboard (`dashboard.service.ts`) | Tagessoll über `getEffectiveDailyTarget` (nur Arbeitstage, keine Abwesenheitsregel #535); Abwesenheitseintrag hat keinen `workStart` → Tagesanteil 0, manuelle Überstunden der Abwesenheit fehlen; **laufende** Pause zählt bis „jetzt“ bzw. `workEnd` | Live-Anteil weiter lokal (Sekundentakt), aber Basis kommt vom Backend; nach dem Stoppen ersetzt der Backend-Wert den lokalen |
| Mobile-Dashboard (`dashboard_view_model.dart`, `overtime_utils.dart`) | laut `mobile/CLAUDE.md` (#538) wie Web: `Netto − Soll + manuell`, Soll über `_getEffectiveTargetDailyHours`; Abwesenheit im Dashboard im Mobile-PR prüfen | wie Web |
| Mobile/Web lokale Berichtsrechnung (Gast) | Port von `ReportCalculator`, Parität über `cases.json` | bekommt die Saldo-Funktion als Port dazu (2.6) |

**Frage F4:** Soll Entscheidung 6 auch in `SumPeriod` (Berichte) gelten? Empfehlung **ja**: Dann ist die Summe der
Monatsüberstunden gleich der Saldo-Änderung (bei gleicher Soll-Historie), und es gibt nur eine Regel. Folge: Der
Paritätsfall `eintrag-ohne-ende` ändert sich (keine Minusstunden mehr für einen offenen Tag), `netWorkedMs` eines offenen
Tages wird 0 statt negativ (#551 dokumentiert das bisher als gewollt). Wenn nein: neue Regel nur im Saldo.

### 2.3 Laufender Tag und Live-Rechnung in den Clients

- Das Backend zählt den Bezugstag mit, sobald sein Eintrag abgeschlossen ist; ein laufender Eintrag zählt 0.
- **Dashboard (ledger):** `basis = balanceMs − (Tag des angezeigten Eintrags == date ? referenceDayMs : 0)`,
  `gesamt = basis + liveTagesanteil` (lokal im Sekundentakt wie heute: Netto bis jetzt − Tagessoll + manuell). Ersetzt die
  Heuristiken `lastUpdated == heute`, `dailyAlreadyStored`, `keepLastUpdated` und das Rück-Delta beim nachträglichen
  Beenden (`CloseOpenWorkEntry`, `open-entry-close.ts`): im Ledger-Modus schreibt kein Client einen Saldo.
- Nach jeder Aktion, die einen Eintrag abschließt oder ändert: Eintrag speichern, dann `GET /api/overtime/balance`
  neu laden (optimistisch vorher `basis + lokaler Tagesanteil` zeigen). Fehler beim Nachladen: Wert bleibt optimistisch,
  Kennzeichnung wie #573.
- **Tageswechsel (#372 Web, #379 Mobile):** neuer Bezugstag → Saldo neu laden. Ein laufender Eintrag über Mitternacht
  gehört zum Vortag, ist offen, zählt im Backend 0; der Client rechnet ihn live mit dem Soll seines Eintragstags
  (unverändert). `referenceDayMs` des neuen Tags ist 0.
- **Fortsetzen eines offenen Vortags (#385):** offen → zählt 0; Basis = `balanceMs`, live wie oben.
- **Offene Einträge (#404):** zählen nicht, bis sie beendet sind; das Banner für offene Einträge bleibt. `openEntryDates`
  steht zur Verfügung, eine zusätzliche Anzeige ist nicht Teil dieses Plans (Dashboard schlank).
- **Einstellungen / Berichte:** zeigen `balanceMs` (ohne Live-Anteil), wie heute den gespeicherten Saldo.
- **Wochenend-/Zusatztag:** Soll 0, alles Überstunden, unverändert.

### 2.4 Startwert bei der Umstellung (Entscheidung 3)

Umstellung an Bezugstag D (vom Client), Zeitzone `tz`:

- `B` = `overtime/balance.minutes` (fehlt das Dokument: 0), `L` = `lastUpdated`.
- Stichtag `S = D`.
- Hat der alte Saldo den Tag D schon enthalten — `L` liegt in `tz` auf D **und** der Arbeitseintrag von D ist
  abgeschlossen mit `workEnd ≤ L` (dieselbe Regel wie `dailyAlreadyStored` im Web) —, dann
  `startMs = B − dayOvertime(D)` (mit der neuen Regel gerechnet), sonst `startMs = B`.
- Damit gilt am Umstellungstag `balance(D) = startMs + dayOvertime(D) + 0 = B` im ersten Fall exakt; die Zahl ändert sich
  nicht. Im zweiten Fall (D offen oder leer) ist `balance(D) = B`, der Tag kommt beim Abschließen dazu wie bisher.
- Nur wenn D abgeschlossen ist, aber nicht im alten Saldo steckt (z. B. auf einem Gerät beendet, das den Saldo nicht
  geschrieben hat), ändert sich die Zahl um genau diesen Tag. Das ist die Korrektur eines alten Fehlers.
- `startMinutes` ist ganzzahlig; `dayOvertime(D)` ist bei minutengenauen Zeiten ein Vielfaches von 60 000 ms, sonst
  kaufmännisch runden und `startAdjustmentMinutes` speichern.
- Neues Konto ohne `balance`-Dokument: Startwert 0, Stichtag D. Gast-Daten, die `DataSyncService` **vor** der Umstellung
  per Legacy-`PUT` überträgt, stecken im Startwert. Deshalb: Die Clients rufen `GET /api/overtime/balance` nach einer
  Anmeldung erst auf, wenn die Datenübernahme fertig ist (Risiko R6).

### 2.5 Leistung: vollständig rechnen (Empfehlung) statt Monats-Cache

- Je Abruf: `ledger` + `settings` + ein Monatsdokument je Monat seit dem Stichtag, parallel (`GetRangeAsync`). Der
  Stichtag liegt für alle im Januar 2027 oder später: 2027 sind es 1–12 Monatsdokumente, Ende 2028 24.
- Ein Monats-Cache müsste bei jeder Änderung eines Eintrags, einer Einstellung (Soll-Historie) und jeder Korrektur
  invalidiert werden, über alle Schreibwege (API, direkte Firestore-Schreiber in alten Clients). Fehlerquelle und mehr
  Code, für 2027 kein Nutzen.
- **Empfehlung:** vollständig rechnen, ohne Cache. Messpunkt: Dauer und Monatszahl je Aufruf als Log (`Information`).
  Folge-Issue erst, wenn die Monatszahl 36 übersteigt: „Jahresabschluss“ (Startwert und Stichtag jährlich fortschreiben,
  wie eine neue Umstellung ohne Zahlenänderung).
- Prognose/Trend und Monatsbericht rechnen den Saldo über denselben Dienst (`OvertimeBalanceService` in `Firestore/` bzw.
  `Endpoints/`, der `OvertimeBalanceCalculator` aufruft); kein zweiter Rechenweg.

### 2.6 Paritätsfälle (`testdata/report-parity/`) und Gast-Modus (Entscheidung 7)

- `cases.json` bekommt je Fall optional `ledger` (`startDate`, `startMinutes`, `corrections[]`, `targetHistory[]`) und
  `expected.balance` (Felder von `OvertimeBalanceDto` ohne `mode`/`lastUpdated`). Fälle ohne `ledger` prüfen den Saldo
  nicht. README um das Format ergänzen; erwartete Werte erzeugt das Backend (`REPORT_PARITY_UPDATE=1`).
- Neue Fälle: Stichtag mitten im Monat (Einträge davor zählen nicht), offener Eintrag am Bezugstag und an einem Vortag,
  zwei Einträge desselben Tags (Abwesenheit), Korrektur vor/an/nach dem Bezugstag, Korrektur mit negativem Betrag,
  Monatswechsel und Jahreswechsel 2026/2027 im Verlauf, Abwesenheit mit manuellen Überstunden, Soll-Änderung mitten im
  Zeitraum (Soll-Historie), Arbeitstage Mo–So, keine Arbeitstage, leerer Zeitraum, Startwert negativ, Umstellungsregel
  2.4 (eigener Abschnitt `activation` mit `legacyMinutes`, `legacyLastUpdated`, `tz`, erwartetem `startMinutes`).
- Gast-Port: Web `domain/services/overtime-balance-calculator.ts`, Mobile `domain/utils/overtime_balance_calculator.dart`,
  je ein Paritätstest `*.parity.tz.spec.ts` bzw. `*_parity_tz_test.dart` (Einträge über die echte Lesegrenze, #418).
  Lokale Ablage Gast: Web `localStorage['overtime_ledger']`, Mobile `local_overtime_ledger` (Gast-Schlüssel, bleibt bei
  Kontolöschung wie die anderen Gast-Schlüssel). Umstellung Gast am ersten Start ab `2027-01-01` mit Regel 2.4
  (lokales `lastUpdated`). „Saldo anpassen“ als Gast = lokale Korrektur.

---

## 3. #597 Einstellungen verlässlich speichern

### 3.1 Backend
`PATCH /api/settings` (1.3): nur gesetzte Felder mergen, kein Lesen-Ändern-Schreiben im Client mehr. Zwei Änderungen
verschiedener Felder können sich nicht mehr gegenseitig überschreiben. Gleiche Felder: letzter Schreiber gewinnt
(gewollt).

### 3.2 Mobile (`SettingsRepositoryImpl`, `ApiDataSource.saveSettings`)

- **Warteschlange:** ungespeicherte Änderungen je Nutzer und Profil in SharedPreferences
  `pending_settings_<uid>[_<profil>]` (JSON-Map Feld → Wert, je Feld nur der letzte Wert). Neuer Präfix in
  `LocalUserDataRepositoryImpl.userScopedKeyPrefixes` und in der Schlüsseltabelle in `mobile/CLAUDE.md`.
- **Schreiben:** `setX` speichert lokal, trägt in die Warteschlange ein und stößt `flush()` an. `flush()` läuft
  serialisiert (ein Lauf zur Zeit, danach erneut, wenn inzwischen etwas dazukam), sendet die ganze Warteschlange als ein
  `PATCH` (mit `effectiveDate` = `todayProvider`) und entfernt danach nur die Felder, deren Wert sich seit dem Senden nicht
  geändert hat (vergleichen, dann entfernen).
- **Fehler:** erwartbare Fehler (`isExpectedLoadFailure`) → `logger.i`, Eintrag bleibt; andere → `logger.e` mit
  `errorLabel`, Eintrag bleibt. 4xx-Validierungsfehler: Eintrag verwerfen und lokal den Serverwert übernehmen (sonst
  Endlosschleife), `logger.e`.
- **Nachholen:** beim Start (vor `syncFromFirestore`), bei `AppLifecycleState.resumed`, nach jedem erfolgreichen
  API-Aufruf, wenn die Warteschlange nicht leer ist (gemeinsamer Erreichbarkeits-Hinweis mit #580, 4.4), nach Profil- und
  Nutzerwechsel für das jeweilige Profil.
- **Start:** `syncFromFirestore` übernimmt den Serverstand nur für Felder **ohne** Eintrag in der Warteschlange; danach
  `flush()`. Damit gewinnt eine ungesicherte lokale Änderung.
- **Fenster nach dem Speichern:** `SettingsRepository.whenSynced({timeout: 5 s})` und ein Ereignis „Einstellungen
  gespeichert“ (`settingsRevisionProvider`, Zähler). `ReportsViewModel`, `LeaveBalanceViewModel`, Insights, Trend und der
  Saldo (#536) warten vor dem API-Aufruf auf `whenSynced` (nach Ablauf trotzdem laden) und laden neu, wenn sich die
  Revision ändert. Der Sonderweg in `LeaveBalanceViewModel` (lokaler Anspruch gewinnt) kann danach entfallen.
- Keine sichtbare Oberflächenänderung → keine Screenshots.

### 3.3 Web (`core/services/settings.ts`, `features/settings/settings.service.ts`, `api-client.ts`)

- **Gleicher Fehler im Web:** Jede Aktion sendet `{ ...current, feld }` mit `current` aus dem `onSnapshot`-Signal. Zwei
  schnelle Änderungen: die zweite trägt den alten Wert der ersten zurück (verlorenes Update). Fix: `ApiClient.patchSettings`
  mit nur dem geänderten Feld (+ `effectiveDate` aus `TodayService`), Aufrufe in `SettingsService` serialisieren.
- Kein Offline-Speicher im Web (bewusst); Fehler wie heute an die Oberfläche.
- **Berichte neu laden:** Die API-Berichte in `reports.service.ts` (`_apiDaily`/`_apiWeekly`/`_apiMonthly`) hängen nur an
  Datum, Nutzer, Premium und Profil. Sie bekommen zusätzlich den Settings-Snapshot als Auslöser (er kommt erst, wenn der
  Schreibvorgang am Server liegt, also nach dem Speichern) und für #536 den Monats-Einträge-Snapshot (entprellt, 300 ms).
  Gleiches für Saldo, Urlaubsbilanz und Trend.

---

## 4. #580 Arbeitseinträge offline lesen (Mobile)

### 4.1 Ort
Neuer Dekorator `CachingWorkRepository` im angemeldeten Zweig von `HybridWorkRepositoryImpl` (umhüllt das API-gestützte
Repository; Gast-Zweig unverändert). Kein Cache im ViewModel. Lesegrenze bleibt `ApiClient._entryFromJson` (#418): Der
Cache speichert das JSON der API-Antwort und liest es über denselben Mapper.

### 4.2 Inhalt und Invalidierung
- Schlüssel `work_entries_cache_<uid>[_<profil>]` (SharedPreferences, ein JSON-Objekt `{ "yyyy-MM": { fetchedAt, entries[] } }`),
  höchstens drei Monate (zuletzt gelesen, mindestens aktueller und Vormonat), ältere fliegen raus.
- **Lesen online:** immer API, Ergebnis in den Cache, Frische `current`. **Lesen ohne Netz**
  (`isExpectedLoadFailure`, nicht `NotSignedInException`): Cache-Monat zurückgeben, Frische `cached` mit `fetchedAt`;
  ohne Cache-Monat weiterwerfen (heutiger Fehlerzustand #573).
- **Schreiben:** nach erfolgreichem API-Schreiben/Löschen den Monat im Cache nachziehen (Write-through). Kein TTL nötig,
  weil der Cache nur ohne Netz gelesen wird.
- Frische als `WorkRepository.entriesFreshness` (vorhandenes Enum `OvertimeFreshness` wiederverwenden, ggf. allgemein
  umbenennen in einem eigenen Commit).

### 4.3 Trennung und Aufräumen
- Schlüssel enthält uid und Profil; ein anderer Nutzer/ein anderes Profil sieht nie fremde Einträge.
- **Kontolöschung (#581):** Präfix `work_entries_cache_` (und `last_known_balance_`, 4.6) in
  `LocalUserDataRepositoryImpl.userScopedKeyPrefixes`, Zeile in der Tabelle in `mobile/CLAUDE.md`,
  `local_user_data_repository_test` deckt ihn über das echte Repository ab.
- **Abmelden:** Empfehlung: Eintrags-Cache beim Abmelden löschen (Einträge sind persönlicher als ein Saldo; ohne Netz
  ist keine erneute Anmeldung möglich, es geht also nichts Nützliches verloren). Der gemerkte Saldo bleibt wie in #573
  entschieden. Frage F6.

### 4.4 Automatisch neu laden
Keine neue Abhängigkeit (`connectivity_plus` fehlt). Auslöser im Offline-Zustand von Dashboard und Berichten:
`AppLifecycleState.resumed`, Tageswechsel (`todayProvider`), ein Backoff-Timer (15 s, 30 s, 60 s, … höchstens 5 min,
nur solange die Seite sichtbar und der Zustand offline ist) und ein Erreichbarkeits-Signal aus `ApiClient` (erster
erfolgreicher Aufruf nach einem Netzwerkfehler). Dasselbe Signal stößt den Settings-`flush()` (#597) an. Alternative
`connectivity_plus`: liefert nur „Netz da“, nicht „API erreichbar“; nicht nötig.

### 4.5 Anzeige
Vorhandene Bausteine aus #573: `LoadFailureNotice` (nur noch, wenn auch kein Cache da ist) und ein Hinweis „Offline –
Stand vom …“ analog `OvertimeFreshnessHint` für Dashboard (heutiger Eintrag aus dem Cache) und Berichte (Kalender
und Einträge des Monats aus dem Cache). Die Kennzahlen der Berichte rechnet angemeldet weiter nur das Backend
(Entscheidung „kein Offline-Fallback“ für Backend-Werte): ohne Netz „—“ mit Hinweis, keine lokale Rechnung aus dem
Cache. Schreibaktionen im Dashboard bleiben ohne Netz gesperrt wie in #573. Oberfläche
ändert sich → Screenshots (offline mit Cache, offline ohne Cache, de/en, hell/dunkel, 320/360 px).

### 4.6 Zusammenspiel mit dem neuen Saldo
- Ledger-Modus: Das Repository merkt die letzte `OvertimeBalanceDto`-Antwort je Nutzer/Profil
  (`last_known_balance_<uid>[_<profil>]`, JSON mit `fetchedAt`). Ohne Netz zeigt das Dashboard wie in #573 nur diesen
  Stand (`balanceMs`, ohne Live-Anteil, ohne Writes), gekennzeichnet `cached`. Legacy-Modus: bestehende
  `last_known_overtime_*` bleiben.
- Der gemerkte Saldo kann ältere Tage nicht enthalten als `fetchedAt`; der Hinweis nennt deshalb das Datum.

### 4.7 Schreiben ohne Netz
**Nicht in 1.10**, eigenes Issue (Empfehlung, Frage F7): Ein-/Ausstempeln offline braucht eine Warteschlange für
Einträge, Konfliktregeln mit Web und anderen Geräten (gleicher Tag zweimal bearbeitet), Timer-Aktionen von außen
(Benachrichtigung, Widget, Assistant) und Saldo-Nachladen. Das ist ein eigener Umbau mit eigenem Risiko. 1.10 liefert
Lesen.

---

## 5. Abgrenzung zu #596 (Startzeit)

- #596 Teil 1 (Messpunkte) ist gemergt (`startup_timer.dart`, Marken `dash_start`, `dash_entry`, `dash_overtime`,
  `dash_last_update`, `dash_data`). #536 und #580 ändern genau diesen Ladepfad:
  - Ledger **und** Legacy (1.10): ein `GET /api/overtime/balance` statt `GET /overtime` zweimal (Saldo und `lastUpdated`)
    → das ist Kandidat K2 aus `mobile/thoughts/596-research.md` (teilweise). Marke `dash_last_update` entfällt, neu
    `dash_balance`. Die Messzeile ändert damit ihre Form; die Auswertung muss das wissen.
  - #580: Aus dem Cache kann das Dashboard früher etwas zeigen. „Dashboard zeigt Daten“ (`finish('dashboard')`) muss
    weiter **frische** Daten meinen; eine eigene Marke `dash_cached` kennzeichnet die frühere Cache-Anzeige.
  - #597: `flush()` beim Start erzeugt einen zusätzlichen Aufruf parallel zum Dashboard (nur wenn etwas wartet).
- **Empfehlung:** Den Gerätetest aus `596-research.md` Abschnitt 4 (Grundmessung) **vor** dem Merge von M3 machen, damit es
  einen Vergleich gibt. #596 Teil 2 (K2/K4/K5) nicht parallel an `dashboard_view_model.dart` umsetzen, sondern nach M3,
  sonst Konflikte in derselben Datei. K5 (Saldo in den Einstellungen nicht doppelt laden) wird in M3 mit erledigt, wenn
  die Einstellungen den neuen Endpunkt nutzen.

---

## 6. Schnitt in PRs

Alle PRs gegen `develop`, ein Issue-Teil = ein Branch = ein PR. Commits nach `konventionen.md`. „Prod-sicher“ = kann
ohne Risiko nach Produktion, weil additiv und ohne `server_config` inaktiv.

### Backend

| # | Branch | Inhalt | Tests | Doku | UI | Prod-sicher |
|---|---|---|---|---|---|---|
| A1 | `feature/597-settings-patch-api` | `PATCH /api/settings` (`SettingsPatchDto`, Merge nur gesetzter Felder, Validierung, `effectiveDate` angenommen und vorerst ignoriert bis A3), `profileId` | Mappings (Merge-Felder je Kombination), Endpunkt (Teil-Update lässt andere Felder stehen, zwei PATCHes verschiedener Felder, Validierung 400, Profil), `EndpointAuthTests` | `server/CLAUDE.md` Endpunkt-Tabelle + Abschnitt | nein | ja |
| A2 | `feature/536-balance-domain-api` | `OvertimeBalanceCalculator` (rein), Regel 2.1/2.4, ggf. F4 in `SumPeriod`; `cases.json`-Erweiterung + README; `ReportParityTests` prüft `expected.balance` | Unit-Tests je Regel, Parität (Werte aus dem Backend erzeugt) | `server/CLAUDE.md` „Rechenlogik“ (Saldo), `testdata/report-parity/README.md` | nein | ja (keine Route) |
| A3 | `feature/536-balance-api` | `OvertimeLedgerDocument` + Mappings, `ServerConfigRepository` (Cache 5 min), `OvertimeBalanceService` (Berechtigung, Umstellung per `CreateAsync`, Rechnung), `GET /api/overtime/balance`, `GET/PUT /api/overtime` nach Umstellung, Soll-Historie bei PUT/PATCH (F3), `web/firestore.rules` | Domain wie A2; Service-Tests mit Fakes (Berechtigung Tester/`activeFrom`/`enabled`, Umstellung 2.4 inkl. „heute schon enthalten“, parallele Umstellung, Legacy unverändert, PUT nach Umstellung schreibt nichts, GET-alt liefert `lastUpdated` = letztes `workEnd`); Integration (`[SkippableFact]`) für `ledger` und Rules; Auth | `server/CLAUDE.md`, Root-`CLAUDE.md` Pfadtabelle (`overtime/ledger`, `server_config`), `entscheidungen.md` „Es gibt keine Historie“ und „Monats-Gesamtüberstunden“ anpassen (nach Freigabe F-Fragen), `CONTRIBUTING.md` Deploy-Hinweise (Rules, `server_config`) | nein | **ja, solange `server_config/overtime_ledger` fehlt** |
| A4 | `feature/536-corrections-api` | `GET/POST/DELETE /api/overtime/corrections` | Validierung, `targetBalanceMs`-Differenz (inkl. 0), `before_start`, 409 legacy, 404, Profil, Auth | `server/CLAUDE.md` | nein | ja |
| A5 | `feature/536-reports-balance-api` | Monatsbericht `?date=` und `totalOvertimeMs`, Prognose `currentBalanceMs` aus dem neuen Saldo (nur umgestellt) | Legacy unverändert (bestehende Tests grün), umgestellt neuer Wert | `server/CLAUDE.md` #535/#532-Absätze | nein | ja |

Parallel: A1 ∥ A2 (keine gemeinsamen Dateien außer `server/CLAUDE.md` → getrennte Abschnitte, zweiter PR mergt
`develop`). A3 baut auf A2, A4 und A5 auf A3 (Kette, `koordination.md` „Ketten“).

### Web

| # | Branch | Inhalt | Tests | Doku | UI |
|---|---|---|---|---|---|
| W1 | `feature/597-settings-web` | `ApiClient.patchSettings`, `SettingsService` sendet nur das geänderte Feld + `effectiveDate`, serialisiert; Berichte laden bei Settings-Snapshot neu | Spec: zwei schnelle Änderungen, Fehler, Profil; Reports-Service lädt nach Settings-Änderung neu | `web/CLAUDE.md` | nein |
| W2 | `feature/536-balance-domain-web` | Gast-Port `overtime-balance-calculator.ts` + Paritätsspec (TZ-Läufe) | Parität `cases.json` | `web/CLAUDE.md` | nein |
| W3 | `feature/536-balance-web` | `ApiClient.getOvertimeBalance`, `OvertimeService` mit Modus; Dashboard Ledger-Weg (2.3), `open-entry-close.ts` ohne Rück-Delta im Ledger, `data-sync.ts` überträgt im Ledger keinen Saldo und ruft den Saldo erst nach der Übernahme ab; Gast-Umstellung ab 2027-01-01; Berichte/Trend nachladen bei Einträge-Snapshot; Monatsbericht mit `date` | Dashboard beide Modi (Basis-Formel, Tageswechsel #372, Fortsetzen #385, Stop lädt Saldo neu, kein PUT im Ledger), Gast-Umstellung, Data-Sync | `web/CLAUDE.md` | Werte, kein Layout → Screenshots Dashboard vorher/nachher als Nachweis (gleiches Bild) |
| W4 | `feature/536-corrections-web` | „Saldo anpassen“ bucht `targetBalanceMs`; Liste der Korrekturen mit Löschen in den Einstellungen (Umfang nach F8); i18n de/en | Dialog, Liste, Löschen, Fehler, legacy (Dialog wie heute) | `web/CLAUDE.md` | **ja** → Screenshots (leer/gefüllt/Fehler, hell/dunkel, de/en, Handybreite) |

### Mobile

| # | Branch | Inhalt | Tests | Doku | UI |
|---|---|---|---|---|---|
| M1 | `feature/597-settings-mobile` | Warteschlange, `ApiDataSource.patchSettings`, `flush`, Startregel, `whenSynced`/Revision, Neuladen der Berichte | Fehlschlag + Nachholen beim Neustart (neuer Container), Wettlauf zweier Felder, lokale Änderung gewinnt beim Start, Profile, 4xx verwerfen, erwartbarer Fehler nur `logger.i`, `local_user_data_repository_test` | `mobile/CLAUDE.md` (Abschnitt Einstellungen, Schlüsseltabelle) | nein |
| M2 | `feature/536-balance-domain-mobile` | Gast-Port `overtime_balance_calculator.dart` + Paritätstest (`*_tz_test.dart`) | Parität unter Berlin/LA/Auckland | `mobile/CLAUDE.md` | nein |
| M3 | `feature/536-balance-mobile` | `ApiClient`/`ApiDataSource` Saldo-Endpunkt, `OvertimeRepository` mit Modus (alle Varianten: Hybrid, Firebase, Local, `ApiDataSource`), Dashboard Ledger-Weg (2.3), `CloseOpenWorkEntry`, `SettingsViewModel` (Anzeige), `DataSyncService`, gemerkter Saldo `last_known_balance_*`, Gast-Umstellung, Startzeit-Marke `dash_balance` | wie W3 plus Tageswechsel #379, Offline #573 im Ledger, Hybrid angemeldet/abgemeldet, Standard- und Zusatzprofil, erwartbare Fehler | `mobile/CLAUDE.md` (Key Domain Concepts, Tageswechsel, #573, Schlüsseltabelle) | Werte, kein Layout → Widget-Bild Dashboard als Nachweis |
| M4 | `feature/536-corrections-mobile` | „Saldo anpassen“ als Korrektur, Korrekturliste mit Löschen, ARB de/en | Widget-Tests de/en, Fehler, legacy | `mobile/CLAUDE.md` | **ja** → Widget-Test-Bilder (Gerätebild offen vermerken) |
| M5 | `feature/580-offline-read-mobile` | `CachingWorkRepository`, Frische, Auto-Reload (4.4), Hinweise, Aufräumen (Abmelden nach F6, Kontolöschung) | Offline mit/ohne Cache, Nutzer-/Profilwechsel, Write-through, Abmelden/Löschen, Backoff, Reload nach Erreichbarkeit, #418-Zonentest | `mobile/CLAUDE.md` (#573-Abschnitt, Schlüsseltabelle) | **ja** → Bilder offline mit/ohne Cache |

### Reihenfolge und Abhängigkeiten

```
A1 ─────────────┬─> W1 ──┐            ┌─> W4
                └─> M1 ──┼────────────┼─> M3 ─> M4 ─> M5
A2 ─> A3 ─> A4 ─> A5 ────┼─> W2 ─> W3 ┘
                         └─> M2 ──────┘
```

- Start: **A1 und A2 parallel**. Dann A3 → A4 → A5 (Kette).
- W1/M1 brauchen nur A1 (dürfen also vor dem Rest laufen; #597 vor den #536-Clients).
- W2/M2 brauchen A2 (Paritätsdaten), keine Route.
- W3 braucht A3 + A5 und W1; M3 braucht A3 + A5, M1 und M2. W4/M4 brauchen A4.
- Web- und Mobile-Spur laufen parallel (keine gemeinsamen Dateien außer `testdata/`, das nur A2 ändert).
- M5 nach M3 (beide in `dashboard_view_model.dart`, Saldo-Cache baut auf M3).
- Ziel: alles in `develop` vor dem Release-Branch 1.10.0; Release im Dezember nach `main` (Closed Testing), Aktivierung
  nur für Tester (0.1).

### Deploy-Hinweise für `/release` 1.10.0

1. `web/firestore.rules` manuell deployen (A3).
2. `server_config/overtime_ledger` erst **nach** dem Deploy anlegen, zunächst nur `testerUids`.
3. Im Januar `activeFrom` setzen, Track freigeben, danach `app_config/version` (`min_version: 1.10.0`, `force_update`).
4. Keine neuen Secrets. Keine Migration.
5. Folge-Issue 1.11: Legacy-Weg in Web und Mobile entfernen (nach `force_update` und wenn alle aktiven Profile
   umgestellt sind; Auswertung über `ledger.source`/Anzahl `ledger`-Dokumente).

---

## 7. Paritätstabelle und Risiken

### 7.1 Parität

| Aspekt | Backend | Web | Mobile | Gast (Web/Mobile) |
|---|---|---|---|---|
| Datenpfad | `overtime/ledger`, `server_config/overtime_ledger` | nur API | nur API | `overtime_ledger` / `local_overtime_ledger` |
| Endpunkt | `GET /overtime/balance`, Korrekturen, `PATCH /settings` | `ApiClient` | `ApiClient`/`ApiDataSource` | – |
| Rechenregel | `OvertimeBalanceCalculator` (kanonisch) | nur Live-Anteil heute | nur Live-Anteil heute | Port, Parität `cases.json` |
| Umstellung | Server-Schalter je Nutzer/Profil | folgt `mode` | folgt `mode` | fest ab 2027-01-01 |
| Startwert-Regel 2.4 | ja | – | – | ja (Port) |
| Soll-Historie (F3) | ja | sendet `effectiveDate` | sendet `effectiveDate` | lokal |
| Korrekturen | anlegen/listen/löschen | Dialog + Liste | Dialog + Liste | lokal |
| Offene Einträge | zählen nicht | live nur im Dashboard | live nur im Dashboard | zählen nicht |
| Feature-Gate | keins | Free | Free | Free |
| Texte de/en | – | `public/i18n/*.json` | ARB | wie Plattform |
| Profilbezug | `?profileId=` | `activeProfileIdForApi` | `profileId` durchreichen | nur Standard-Profil |
| Offline | – | kein Offline-Speicher | #580 Cache + gemerkter Saldo | lokal |
| Einstellungen speichern | `PATCH`, Merge | Feld-Patch, serialisiert | Warteschlange + Patch | lokal |

### 7.2 Risiken

| # | Risiko | Gegenmaßnahme |
|---|---|---|
| R1 | **Doppelzählung am Umstellungstag** (heutiger Tag im alten Saldo und in der neuen Rechnung) | Regel 2.4, Paritätsfall `activation` |
| R2 | **Doppelzählung live** (Client addiert den heutigen Tag, Backend hat ihn schon) | `referenceDayMs` abziehen (2.3); nach dem Stoppen Backend-Wert übernehmen |
| R3 | **Datenverlust durch ignoriertes `PUT`**: ein Tester nutzt parallel eine alte App und passt dort den Saldo an | Entscheidung 4 gewollt; Testern sagen, nur 1.10 zu nutzen; nach Rollout `force_update` |
| R4 | **Rückwirkende Soll-Änderung** verschiebt den ganzen Saldo | Soll-Historie (F3) |
| R5 | **Alte Einträge vor dem Stichtag** ändern den Saldo nicht mehr (wie heute, aber jetzt sichtbar anders als neue Tage) | in Release-Text und Hilfe erwähnen; Korrekturbuchung als Weg |
| R6 | **Datenübernahme nach Anmeldung** (`DataSyncService`, `data-sync.ts`): Gast-Saldo nach der Umstellung wird nicht übernommen; Gast-Einträge vor dem Stichtag zählen nicht | Saldo erst nach der Übernahme abrufen (Umstellung danach, Gast-Saldo steckt im Startwert); bei schon umgestelltem Konto zählen übernommene Einträge ab Stichtag automatisch, kein Saldo-Push |
| R7 | **Zeitzonen**: Bezugstag kommt vom Client; `lastUpdated` → lokaler Tag nur bei der Umstellung (`tz`) | Kalendertage als `yyyy-MM-dd`, Tag aus der Eintrags-`id`; Zonentests (`*_tz_test.dart`, `*.tz.spec.ts`) unter LA/Auckland |
| R8 | **Tageswechsel** (#372/#379/#385): laufender Eintrag über Mitternacht | offen = 0 im Backend, live am Eintragstag; Saldo beim Tageswechsel neu laden; Tests aus #379/#372 im Ledger-Modus wiederholen |
| R9 | **Offene Einträge** (#404) bleiben dauerhaft offen und zählen nie | Banner bleibt; `openEntryDates` für spätere Anzeige; Entscheidung 6 gewollt |
| R10 | **Prognose #532** springt beim Umstellen nicht, ändert sich aber danach durch nachträgliche Änderungen | gewollt; Prognose nutzt denselben Dienst |
| R11 | **Monats-Gesamtüberstunden #535** = aktueller Saldo, nicht Monatsende | bleibt (F5) |
| R12 | Alte Web-Tabs/Apps lesen nach der Umstellung den neuen Wert und zeigen kurz eigene Live-Werte | `GET /overtime` liefert `lastUpdated` = letztes `workEnd`, damit die alte Heuristik stimmt |
| R13 | Parallele Umstellung von zwei Geräten | `CreateAsync`, Verlierer liest Gewinner |
| R14 | Lange Historien | vollständig rechnen, Messlog, Folge-Issue ab 36 Monaten |
| R15 | Client mit falscher Uhr stellt vor `activeFrom` um | vernachlässigbar (nur Rollout-Teilnehmer, Zahl bleibt gleich) |
| R16 | #596-Messung verliert den Vergleich | Grundmessung vor M3 (Abschnitt 5) |
| R17 | Web 1.10 geht im Dezember für alle live | Legacy-Weg unverändert lassen, Tests für beide Modi in W3 |

---

## 8. Offene Fragen an den Repo-Inhaber (je mit Empfehlung)

| # | Frage | Empfehlung |
|---|---|---|
| F1 | Rollout-Steuerung über das Server-Dokument `server_config/overtime_ledger` (Tester-UIDs sofort, alle ab `activeFrom`), umgestellt beim ersten Saldo-Abruf von App 1.10 oder Web? | **Ja.** Einzige Variante, die Web 1.10 im Dezember für Nicht-Tester im alten Modell lässt und Entscheidung 4 je Nutzer konsistent hält. |
| F2 | Dürfen Tester schon im Dezember umstellen (ihr Saldo zum 31.12. ist dann der des neuen Modells, ab ihrem Umstellungstag), oder erst ab 01.01.? | **Dezember**, nur für dich und bewusst gewählte Tester; wer den 31.12. im alten Modell braucht, kommt nicht auf die Liste. |
| F3 | Soll-Historie: Soll eine Änderung von Wochenstunden/Arbeitstagen nur ab dem Änderungstag auf den Saldo wirken? | **Ja.** Sonst verschiebt jede Soll-Änderung den Saldo rückwirkend bis zum Stichtag. Berichte bleiben bei den heutigen Einstellungen. |
| F4 | Gilt Entscheidung 6 (offener Eintrag zählt nicht, zwei Abwesenheiten einmal) auch für die Berichte (Monat, Woche, Trend, Jahresvergleich)? | **Ja**, eine Regel für alles; Folge: ein offener Tag zeigt im Bericht keine Minusstunden mehr. |
| F5 | Monats-Gesamtüberstunden: weiter „aktueller Saldo“ (#535) oder Saldo am Monatsende (jetzt möglich)? | **Aktueller Saldo** in 1.10, Monatsende als eigenes Issue. |
| F6 | Eintrags-Cache (#580) beim Abmelden löschen? | **Ja** (Einträge sind persönlich, ohne Netz keine Neuanmeldung); gemerkter Saldo bleibt wie #573. |
| F7 | Schreiben ohne Netz (Ein-/Ausstempeln offline) in 1.10? | **Nein**, eigenes Issue (Warteschlange, Konflikte mit Web, Timer-Aktionen). |
| F8 | Umfang Oberfläche: Korrekturliste mit Löschen in den Einstellungen in 1.10; Verlauf (Monatsenden) erst später? Korrektur immer mit Datum „heute“ und optionaler Notiz? | **Ja / ja / ja.** Endpunkt liefert den Verlauf schon; Anzeige in den Berichten als eigenes Issue. |
| F9 | Alte App-Versionen lesen nach der Umstellung den neu gerechneten Saldo (`GET /api/overtime`) statt des eingefrorenen Werts? | **Ja**, dann zeigen alle Geräte denselben Saldo; ihr `PUT` bleibt wirkungslos (Entscheidung 4). |
| F10 | Gast-Modus stellt fest ab 01.01.2027 um (ohne Server-Schalter)? | **Ja**; Gäste haben keinen Server, der Tag liegt nach dem 31.12. und vor dem Rollout. |

---

## Umsetzungsstand

- [x] **A2** (`feature/536-balance-domain-api`): `OvertimeBalanceCalculator` (2.1, 2.4, Soll-Historie 1.5), Paritätsfälle
  (`ledger` an Berichtsfällen, `balanceCases`, `activation`), README, `server/CLAUDE.md`. F4 in den Berichten (`SumPeriod`) ist
  nicht Teil des A2-Branches: er ändert den Paritätsfall `eintrag-ohne-ende`, den Web und Mobile prüfen (Stand im Bericht an die
  Hauptsession).
- [x] **A2/F4** (`feature/536-balance-domain-api-f4`, eigener Commit auf A2): F4 in `SumPeriod` und `CalculateDailyStat`;
  ändert `eintrag-ohne-ende` (Woche, Monat). Web (`report-calculator.ts`) und Mobile (`report_calculator.dart`) müssen die
  Regel im selben Zug nachziehen, sonst schlagen ihre Paritätstests fehl.
- [x] **A2/F4 Web/Mobile** (gleicher Branch): `report-calculator.ts` und `report_calculator.dart` zählen offene Einträge
  und doppelte Abwesenheiten wie `SumPeriod`/`CalculateDailyStat`; Paritätstests auf allen drei Plattformen grün, neue
  Unit-Tests je Plattform. Sichtbar nur in der lokalen Rechnung (Web: Gast-Tagesbericht; Mobile: Gast/offline/Sofortanzeige,
  lokaler Jahres-Ersatz, PDF aus diesen Werten).
- [x] **A3** (`feature/536-balance-api`, Kette auf A2): `OvertimeLedgerDocument` + Mappings, `ServerConfigRepository` (Cache 5 min),
  `OvertimeBalanceService` (Berechtigung, Umstellung per `CreateAsync`, Rechnung), `GET /api/overtime/balance`, `GET/PUT /api/overtime`
  nach der Umstellung, Soll-Historie bei PUT/PATCH der Einstellungen, `web/firestore.rules`, Doku. **Abweichung von 1.4:** Die Rules
  erlauben dem Nutzer, `overtime/ledger` zu **löschen** (nur anlegen/ändern ist gesperrt), weil Mobile ein Zusatzprofil clientseitig
  samt aller `overtime`-Dokumente in einem Batch löscht (`FirestoreDataSourceImpl.deleteWorkProfile`, auch ausgelieferte Versionen);
  mit `write` gesperrt schlüge das Löschen eines umgestellten Profils fehl. Löschen entspricht dem dokumentierten Rückweg (0.1).
- [x] **A4** (`feature/536-corrections-api`, Kette auf A3): `GET/POST/DELETE /api/overtime/corrections` (`?profileId=`), Prüfung
  des Bodys (`OvertimeCorrectionRequest`), `targetBalanceMs` als Differenz zum Saldo am Ende von `date` (0 → 200 mit
  `correction: null`), `before_start`, Grenze 500, 409 `ledger_inactive`, 404 `not_found`. **Ergänzt gegenüber 1.3:** parallele
  Schreiber über Map-Feld-Update plus `Precondition.LastUpdated` auf das Ledger (neu lesen und rechnen, höchstens 5 Versuche,
  danach 409 `concurrent_update`); Differenz zu `targetBalanceMs` kaufmännisch auf ganze Minuten; Differenz über 100 000 min →
  400 `invalid_amount`; Problem-Details mit `code` und `field` (Codes in `server/CLAUDE.md`, „Korrekturbuchungen“).
- [x] **A5** (`feature/536-reports-balance-api`, Kette auf A4): `OvertimeBalanceService.GetReportBalanceMsAsync` liefert
  `totalOvertimeMs` des Monatsberichts und `forecast.currentBalanceMs` des Trends: nicht umgestellt unverändert der gespeicherte
  Saldo (bestehende Tests unverändert grün), umgestellt der neue Saldo am Ende des Bezugstags (F5: aktueller Saldo, unabhängig vom
  angefragten Monat). Monatsbericht nimmt optional `?date=` (ungültig = 400 `invalid_date`, vor jedem Firestore-Zugriff); **ohne
  `date` gilt bei umgestelltem Profil heute in Europe/Berlin** (wie `GET /api/overtime`). Trend: Bezugstag aus der Route. Die
  Berichte stellen nie um. `ReportCalculator` unverändert (F4 läuft getrennt).
- [x] **W3** (`feature/536-balance-web`): `ApiClient.getOvertimeBalance`, `OvertimeService.getBalance` mit Modus legacy/ledger
  (404/405-Rückfall auf den alten Weg), Dashboard-Ledger (Basis `balanceMs − referenceDayMs` + Live-Anteil, kein Saldo-PUT,
  Neuladen nach Aktionen, Tageswechsel und Fortsetzen), `open-entry-close.ts` ohne Saldo im Ledger, R6-Sperre bei der Anmeldung
  (`holdBalance`), Data-Sync ohne Saldo im Ledger, Gast-Umstellung ab 2027-01-01 (Token `GUEST_LEDGER_START`, Soll-Historie bei
  Gast-Einstellungen), Berichte und Trend laden bei geänderten Einträgen neu, Monatsbericht mit `date`, `web/CLAUDE.md`.
  „Saldo anpassen“ ist im Ledger in Dashboard und Einstellungen gesperrt, bis W4 die Korrektur-UI bringt. Ist der Konto-Modus bei
  der Anmeldung unbekannt, geht der Gast-Saldo weiter per Legacy-PUT (das Backend ignoriert ihn bei umgestellten Profilen).
- [x] **M3** (`feature/536-balance-mobile`): `ApiClient.getOvertimeBalance` (404/405 → alter Weg, legacy), `OvertimeRepository`
  mit `loadBalance`/`knownMode` in Hybrid, Firebase, Local und `ApiDataSource`; Dashboard Ledger-Weg (Basis =
  `balanceMs − referenceDayMs` am angezeigten Tag, kein Saldo-Write, nach Aktionen mit Ende Saldo neu laden, Tageswechsel mit
  laufendem Timer lädt nur die Basis); `CloseOpenWorkEntry` ohne Saldo-Delta im Ledger; Einstellungen: „Saldo anpassen“ im
  Ledger aus (bis M4); `DataSyncService` (R6: kein Saldo-Push im Ledger, Sperre `OvertimeBalanceGate` während Login und
  Übernahme); gemerkter Stand `last_known_balance_*`; Gast-Ledger `local_overtime_ledger` ab 2027-01-01 inkl. Soll-Historie;
  Monatsbericht sendet `date`; Startmarke `dash_balance`. **Offen:** Offline-Hinweis nennt das Datum des gemerkten Stands noch
  nicht (`fetchedAt` wird gespeichert); Berichte laden bei Eintragsänderungen nicht neu.
- [x] **W4** (`feature/536-corrections-web`): `ApiClient` `getOvertimeCorrections`/`addOvertimeCorrection`/`deleteOvertimeCorrection`,
  `OvertimeService` `getCorrections`/`addCorrection`/`deleteCorrection` (eingeloggt API, Fehler als `OvertimeCorrectionError` nach
  `code`; Gast im Ledger lokal im Gast-Ledger mit den Prüfungen und der Differenzregel des Backends, Port `differenceToTarget`).
  „Saldo anpassen“ im Ledger wieder aktiv (Dashboard und Einstellungen): Dialog mit Zielwert und optionaler Notiz bucht
  `targetBalanceMs` mit Datum heute, Saldo der Antwort wird übernommen, Differenz 0 → Hinweis „Saldo unverändert“; Fehler am Feld
  (`invalid_amount`, `invalid_note`), im Dialog (`concurrent_update`, `before_start`, `too_many_corrections`, `invalid_date`), als
  Snackbar (offline, sonstige), `ledger_inactive` lädt den Saldo neu. Korrekturliste mit Löschen (Bestätigung) in den Einstellungen,
  legacy unverändert ohne Liste, i18n de/en, `web/CLAUDE.md`, E2E `e2e/overtime-corrections.spec.ts` (Gast im Ledger). Vorschlagswert
  im Dashboard bei laufendem Eintrag: Saldo ohne Live-Anteil (das Backend zählt den offenen Eintrag nicht).
- [x] **M4** (`feature/536-corrections-mobile`, auf M3): `ApiClient`/`ApiDataSource` Korrekturen GET/POST/DELETE (`code`/`field`),
  `OvertimeRepository.loadCorrections`/`adjustBalanceTo`/`deleteCorrection` in Hybrid, Firebase (4xx mit `code` →
  `OvertimeCorrectionException`, Saldo der Antwort gemerkt) und Local (Gast-Ledger mit denselben Regeln, `differenceToTarget`);
  „Saldo anpassen“ im Ledger wieder aktiv: Zielwert + Notiz, Datum heute, Saldo der Antwort in Einstellungen und Dashboard;
  Korrekturliste mit Löschen (Bestätigung) in den Einstellungen; Fehler nach `code` (Feld, im Dialog, `errorSnackBar`);
  legacy unverändert; ARB de/en; `mobile/CLAUDE.md`. **Offen:** Gerätebild (nur Widget-Test-Bilder); Dashboard stellt bei
  `ledger_inactive` erst beim nächsten Laden auf legacy um.
- [x] **M5** (`feature/580-offline-read-mobile`, auf M4): `CachingWorkRepository` um `WorkRepositoryImpl` (im Hybrid-Layer,
  Schlüssel `work_entries_cache_<uid>[_<profil>]`, je Monat, höchstens 3 Monate, aktueller und Vormonat bleiben), online immer
  API und Write-through, offline (`isTransientNetworkError`) gemerkter Stand mit `entriesFreshness`/`entriesFetchedAt`;
  `ApiReachability` im HTTP-Client (Signal „wieder erreichbar“); `OfflineAutoReload` (15 s Backoff verdoppelt bis 5 min, nur
  sichtbar und im Vordergrund, Rückkehr in die App, Erreichbarkeit, Tageswechsel bei den Berichten); Dashboard zeigt den
  gemerkten Tag nur lesend mit Datum, Berichte (Tages-Tab) die gemerkten Einträge nur lesend, Kennzahlen „—“; Datum des
  gemerkten Saldos im Hinweis (`overtimeStaleHintAt`); Abmelden entfernt den Eintrags-Speicher (F6, der gemerkte Saldo bleibt),
  Kontolöschung über `userScopedKeyPrefixes`; ausstehende Einstellungen werden bei wiederkehrender Erreichbarkeit gesendet.
  Kein Schreiben offline (F7). **Abweichungen:** Das Speicherformat hat zusätzlich `days` (einzeln gelesene Tage) und `readAt`
  (für die Verdrängung); Startmarke `finish('dashboard_cached')` statt `finish('dashboard')`, damit `dashboard` frische Daten
  bleibt. **Offen:** Gerätebild (nur Widget-Test-Bilder); Wochen-/Monats-Tab zeigen offline weiter den Hinweis aus #573
  (ohne Datum des Eintrags-Stands); die Frische wird nach dem Lesen am Repository abgefragt (zwei parallele Lesezugriffe können
  sich die Kennzeichnung überschreiben); das Nachsenden der Einstellungen hängt am lebenden Settings-Repository.

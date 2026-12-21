# CLAUDE.md — Web (Angular)

Ergänzt die Root-`CLAUDE.md` (Firestore-Datenpfade, Rechenregel, Key Rules).
Allgemeine Angular-/TypeScript-Regeln stehen in `AGENTS.md` (auch für andere Tools) und werden
hier importiert:

@AGENTS.md

## Commands (aus `web/`)

```bash
npm ci --legacy-peer-deps                     # Install
npm start                                     # Dev-Server http://localhost:4200
npm test -- --watch=false                     # Unit-Tests (Vitest); ohne --watch=false hängt der Runner
TZ=America/Los_Angeles npm test -- --watch=false --include 'src/**/*.tz.spec.ts'   # nur die Zonen-Regressionstests (#407), analog Pacific/Auckland
npm run build -- --configuration production   # wie CI
npm run e2e                                   # UI-/E2E-Tests (Playwright, #429), startet `ng serve` selbst
npm run e2e:chromium                          # nur Chromium (lokal ist nur dieser Browser vorinstalliert)
```

**UI-/E2E-Tests (`web/e2e/`, #429):** Playwright, Projekte `chromium`, `firefox`, `webkit`, `edge`,
`mobile-chrome`, `mobile-safari` (in CI je ein Matrix-Job). Die App läuft ohne Konto im localStorage-Modus,
es werden weder Firebase noch Backend benötigt. `fixtures.ts` setzt Sprache/Theme vor dem Boot. Geprüft werden
Laden ohne Konsolenfehler (je DE/EN, hell/dunkel), horizontaler Überlauf bei 320–1440 px, axe (WCAG A/AA,
serious/critical, nur Chromium) und Kernabläufe (Timer, Pausen, Navigation, Theme, Sprache). Neue Seiten in
`PAGES` ergänzen. Testdaten: `e2e/seed.ts` schreibt Einträge im `WorkEntryService`-localStorage-Format vor dem App-Start
(`seedEntries`, `workDay`, `openDay`) und friert die Uhr auf einen festen Tag (`freezeTime`, 2026-03-18), damit nichts
vom Ausführungsdatum abhängt. Abgedeckt: Kalender per Tastatur und Mehrfachauswahl (#377), Banner „Offene Einträge" (#385). `e2e/matrix.spec.ts` (#429) deckt den Rest der automatisierbaren Prüfmatrix ab: Textskalierung 200 % (`html { font-size: 200% }`), Querformat 667×375, Touch-Zielgrößen ≥ 24 px (WCAG 2.5.8; bei Material-Eingaben zählt das ganze `mat-form-field`) und den Schnelleintrag-Dialog mit axe, Fokus und Escape. Nicht automatisierbar bleiben Screenreader-Stichproben und Safari auf echten Geräten.
Tests mit Konto (`e2e/account.ts`, `profiles.spec.ts`: Profilwechsel #380/#388, Timer-Dialog, Anlegen/Löschen) laufen nur in
Chromium und nur mit `E2E_EMULATORS=1 npm run e2e:chromium` (Java 21; die Config startet Auth- und Firestore-Emulator über
`npx firebase-tools`, Projekt `demo-e2e`). Die App wird dafür mit `ng serve --configuration e2e` gebaut
(`environment.e2e.ts`: Emulator-Hosts, `apiUrl` `http://localhost:5100`; `app.config.ts` verbindet die Emulatoren nur, wenn
`useEmulators` gesetzt ist, und legt `window.__e2eSignIn` ab). Die .NET-API wird durch ein Fake-Backend (`page.route`) ersetzt,
das in dieselben Firestore-Dokumente schreibt, die die App per `onSnapshot` liest. Jeder Test legt einen eigenen Nutzer an.
Kontrast: Sekundärtext nie per `opacity`, sondern über `--mat-sys-on-surface-variant`.

## Architektur (`web/src/app/`)

The Angular app is a full port of the Flutter app sharing the same Firebase backend.

### Layer Structure

```
core/
├── auth/           AuthService (Firebase Auth, Google Sign-In), AuthGuard
│                   — deleteAccount() via Firebase deleteUser(); die Firestore-Daten unter users/{uid} löscht danach die Cloud Function `onUserDeleted` (#511), nicht der Client
├── services/
│   ├── work-entry.ts      Hybrid — eingeloggt: Reads live via Firestore onSnapshot, Writes über ApiClient (Backend-API); ausgeloggt: localStorage. getAllLocalEntries() für DataSync. Optionales `profileId` (#380) bei `saveEntry(entry, profileId?)` / `getTodayEntry(profileId?)`: `undefined` = aktives Profil, sonst festes Profil (anonym ignoriert). `getEntriesForMonthOnce(year, month, profileId?)` (#385): Einmalabruf eines Monats (eingeloggt `ApiClient.getWorkEntriesForMonth`, ausgeloggt localStorage), Fehler werden geworfen. Feld `isHomeOffice` (#277, Free): Lesen fehlend/`null` = `false`; Schreiben `undefined` = unangetastet (API bekommt `null`, `_localSave` behält das vorhandene Flag; Schnelleintrag/Batch setzen es nie), nur `true`/`false` ändert es. Toggle im Edit-Dialog und Dashboard (`DashboardService.setHomeOffice`, ohne `workStart` nur Zustand, kein Tag ohne Zeiten), Kalender-Icon über `homeOfficeDays`; nur bei Typ Arbeit relevant. Feld `workLocations` (#526, Free, Teil 2 von #526): `string[]`, höchstens 5 Orte à 60 Zeichen; Lesen fehlend = `[]`; Schreiben `undefined` = unangetastet (API bekommt `null`, `_localSave` behält die vorhandenen Orte; Schnelleintrag/Batch setzen es nie), `[]` löscht (API `[]`, lokal fehlt das Feld), eine Liste ersetzt. Der Client bereinigt vor dem Senden und vor dem lokalen Speichern wie das Backend (`normalizeWorkLocations`: trimmen, leere und Duplikate ohne Groß-/Kleinschreibung verwerfen, erster bleibt), weil die PUT-Antwort die gesendete Liste enthält. `EditEntryDialogComponent` baut das Ergebnis neu auf: die Orte müssen im Formular und im Ergebnis stehen (nur bei Typ Arbeit bearbeitbar, sonst Original durchreichen). Vorschläge: `suggestWorkLocations(selected, filter)` aus Einträgen, die der Client ohnehin geladen/gespeichert hat (`WorkLocationHistoryService`, zuletzt 40 Tage je Nutzer und Profil in localStorage `work_location_history_v1`; ohne Konto zusätzlich aus localStorage), kein zusätzlicher Lesezugriff. Dashboard: `DashboardService.setWorkLocations` (Muster `setHomeOffice`), Button/Zeile nur bei `showWorkLocation()`, Home-Office-Schalter nur bei `showHomeOffice()`
│   ├── overtime.ts        Hybrid — eingeloggt komplett über ApiClient (Reads + Writes), sonst localStorage. Optionales `profileId` (#380) bei `getOvertime`/`getLastUpdateDate`/`saveOvertime` (`undefined` = aktives Profil). `saveOvertime(ms, pid, { keepLastUpdated: true })` (#385, Backend ab PR #408) lässt `lastUpdated` unangetastet; das Feld geht nur eingeloggt und nur bei `true` in den Body. `getBalance(date, profileId?)` (#536, W3): Saldo mit Modus legacy/ledger, siehe „Gleitzeit-Saldo mit Modus (#536, W3)“
│   ├── settings.ts        Hybrid — wie work-entry.ts (Reads via Firestore onSnapshot, Writes via ApiClient). Änderungen der Einstellungsseite über `updateSettings(patch)` (#597, nur das geänderte Feld per `PATCH`, serialisiert, siehe „Einstellungen speichern (#597)“); `saveSettings(s)` (ganzes Objekt per `PUT`) nutzen nur noch `DataSyncService` und das von keiner Komponente aufgerufene `SettingsPageService.saveSettings`. Feld `bundesland` (#279): Rohwert über `normalizeBundesland`; `""` ans Backend nur bei expliziter Abwahl (`updateSettings({ bundesland: null })` bzw. `saveSettings(s, { clearBundesland: true })`), sonst `null`/fehlend = unangetastet. `getSettingsOnce(profileId?)` (#385): Einmalabruf mit festem Profil (kein Lag-Fenster), `mergeSettings` wie bei `getSettings()`. Felder `showWorkLocationOnDashboard` (Standard aus) und `showHomeOfficeOnDashboard` (Standard an) (#526): wirken nur auf das Dashboard, Bearbeiten-Dialog und Berichte zeigen Ort und Home-Office immer, Ausschalten löscht nichts; Schalter in Einstellungen, Abschnitt „Dashboard-Anzeige“ (Gast lokal, eingeloggt API/Firestore, fehlend/ungültig = Standard); `DataSyncService` migriert sie nicht (Anzeigepräferenz)
│   ├── api-client.ts      ApiClient — typisierter Client für die .NET-Backend-API (Endpunkte: `server/CLAUDE.md`), Token via authInterceptor
│   ├── work-profile.ts    WorkProfileService — aktives/zusätzliche Arbeitszeit-Profile (siehe #138/#244), profileId für ApiClient + Firestore-Pfade; Guard-Registry `registerSwitchGuard`/`requestSwitch` für interaktive Wechsel (#380)
│   ├── profile.ts         ProfileService — isPremium Signal (Firestore-Flag)
│   ├── today.ts           TodayService — lokaler Tages-Key (Signal `today`), Midnight-Timer, visibilitychange/focus/pageshow, Cleanup via DestroyRef (#372)
│   ├── theme.ts           ThemeService — isDarkMode Signal + localStorage-Persistenz
│   ├── leave-balance.ts   Hybrid — LeaveBalanceService: Jahres-Urlaubsübersicht (eingeloggt `ApiClient.getYearlyLeave`, anonym lokal via `calculateYearlyLeave`), `refresh()` nach Änderungen (#278)
│   ├── data-sync.ts       DataSyncService — localStorage→Firebase-Migration bei Login (Settings inkl. Bundesland: Cloud gewinnt, nie `""`); hält die Saldo-Sperre (`holdBalance`, #536 R6), überträgt im Ledger keinen Saldo
│   └── web-premium.ts     WebPremiumService — RC Billing Paywall + Kauf-Wiederherstellung

domain/
├── models/
│   ├── reports.models.ts  DailyStat, WeeklyReport, MonthlyReport
│   ├── leave.models.ts    YearlyLeaveReport (1:1 Backend-DTO), LeaveMonth, LeavePeriod (#284)
│   ├── trend.models.ts    TrendReport, TrendBucket, WeeklyTrend, OvertimeForecast (#531/#532, 1:1 Backend-DTO ohne `Ms`-Suffix)
│   ├── yearly-comparison.models.ts  YearlyComparison, YearlySummary, YearlyDelta (#530, 1:1 Backend-DTO mit `Ms`-Suffix)
│   ├── home-office.models.ts  HomeOfficeReport, HomeOfficeMonth (#537, 1:1 Backend-DTO)
│   ├── insights.models.ts  InsightsReport, WeekdayAverage, OvertimeStreak, StartTimeBucket (#537, 1:1 Backend-DTO mit `Ms`-Suffix)
│   └── overtime-balance.models.ts  OvertimeLedger, OvertimeCorrection, TargetPeriod, OvertimeBalanceResult, OvertimeActivation, seit W3 `OvertimeBalance`/`OvertimeMode` (Antwort von `GET /api/overtime/balance`) (#536, 1:1 zu den Records des Backend-`OvertimeBalanceCalculator`, Tage als `yyyy-MM-dd`)
├── services/
│   ├── break-calculator.ts   Pure — Pflichtpausen (30min/6h, 45min/9h)
│   ├── report-calculator.ts  Pure — ISO-8601-Wochennummer, DailyStat, Weekly/MonthlyReport; Parität zum Backend über `testdata/report-parity/` (`report-calculator.parity.tz.spec.ts`, #535, seit #551 inkl. `netWorkedMs`). Seit #536 F4 wie das Backend: Arbeitseinträge ohne Start oder Ende zählen nicht (kein Ist, Soll, keine Pausen, keine manuellen Überstunden, kein Arbeitstag; Tag mit 0 in `days`), mehrere Abwesenheiten am selben Tag zählen einmal (`calculateDailyStat`, Wochen- und Monatsbericht). Sichtbar nur im Gast-Tagesbericht (`ReportsService.dailyStat`); Wochen-/Monatsbericht zeigt das Web nur angemeldet mit Premium aus der API
│   ├── overtime-balance-calculator.ts  Pure (#536, Teil W2) — Gast-Port des Backend-`OvertimeBalanceCalculator` (kanonisch, 1:1): `calculateOvertimeBalance` (Saldo = Startwert + Tagesüberstunden + Korrekturen ab Stichtag, Monatsverlauf, `openEntryDates`, `lastCountedWorkEnd`), `activateOvertimeLedger` (Startwert bei der Umstellung, Plan 2.4; Kalendertag von `lastUpdated` per `Intl` in der übergebenen IANA-Zone), `dayOvertimeMs`, `settingsAt` (Soll-Historie). Kalendertage als `yyyy-MM-dd`, Tag eines Eintrags über `entryDayKey`, Einträge nie nach `id` zusammengefasst. Seit W3 von `OvertimeService` für Gäste genutzt (Ablage `localStorage['overtime_ledger']`, `core/services/guest-overtime-ledger.ts`; Soll-Historie über `overtime-ledger-rules.ts` `applyTargetChange`, Port von Backend `OvertimeLedgerRules`). Parität über alle Saldo-Fälle aus `cases.json` (`cases` mit `ledger`, `balanceCases`, `activation`) in `overtime-balance-calculator.parity.tz.spec.ts` (Tag über den echten Mapper, Zeitpunkte sekundengenau aus dem DTO, weil der Mapper auf Minuten abschneidet und ein Fall die Minutenrundung mit :30 s prüft); Ergänzungen in `overtime-balance-calculator.spec.ts`
│   └── leave-calculator.ts   Pure — calculateYearlyLeave (Urlaubs-/Kranktage je Jahr, anonyme Nutzer)
└── utils/
    ├── overtime.utils.ts  Pure — getEffectiveDailyTarget, getWeekEntriesForDate, isSameDay
    └── open-entry.utils.ts  Pure (#385) — Soll-Ende/Vorschlag, gültiges Ende, Saldo-Delta, Tag aus der Eintrags-`id`, Datumsformat

features/
├── dashboard/      DashboardComponent + DashboardService (Timer, Pausen, Überstunden); `OpenEntryService` + `OpenEntryCloseService` + Beenden-Dialog (offene Einträge vor heute, #385)
├── reports/        ReportsComponent + ReportsService (Täglich/Wöchentlich/Monatlich/Jahr/Trend/Insights, Premium-Gate); Trend-Ansicht `components/trend-view/` (#531, siehe „Trend-Ansicht“); Insights `components/insights-view/` (#537, siehe „Insights“); Urlaubs-/Krankheitsauswertung `components/leave-report-print/` (#284, siehe dort); Mehrfachauswahl-Modus im Service: `toggleMultiSelect`, idempotentes `endMultiSelect`, `removeDatesFromSelection`, Modus endet nach erfolgreichem Batch-Speichern (#377)
└── settings/       SettingsComponent + SettingsPageService (Profil, Arbeitszeit, Gleitzeit, Sync, Theme)

shared/
├── components/
│   ├── calendar/               CalendarComponent — Multi-Select + Pointer-Drag, Feiertags-Markierung per `bundesland`-Input (#371), Tastaturbedienung (#377): ARIA `grid > row > gridcell`, Roving tabindex, Pfeile/Home/End/PageUp/PageDown, Enter/Space (Fokus folgt nicht der Auswahl, `event.repeat` ignoriert). Mehrfachauswahl per Tastatur (#377): Toggle-Button im Reports-Kalender-Panel (`ReportsService` besitzt den Modus), Shift+Pfeil/Home/End/PageUp/PageDown wählen einen Bereich ab Anker (Anker/Base im Kalender, `daysDeselected` beim Verkleinern/Umkehren, vorher gewählte Tage bleiben), Escape (`multiSelectEnded`) beendet den Modus, `aria-multiselectable`, im aktiven Modus keine Einzelauswahl-Darstellung; `LiveAnnouncer` (polite) sagt Modus an/aus und nur nach Tastaturaktionen die Anzahl an. Kein Shift+Klick, kein Ctrl+Shift+Home/End
│   ├── edit-entry-dialog/      EditEntryDialogComponent (inkl. Arbeitsorte, #526)
│   ├── work-locations-input/   WorkLocationsInputComponent (#526) — Orte als `mat-chip-set` + `matInput` mit `matAutocomplete`, `model` `locations`, `commitPending()`; bewusst kein `mat-chip-grid` (axe `aria-required-children`)
│   ├── work-locations-dialog/  WorkLocationsDialogComponent (#526) — Dialog des Dashboard-Buttons „Arbeitsort hinzufügen“ (hinzufügen, entfernen, speichern, abbrechen); Vorschlagsliste ist beim Öffnen zu und geht erst bei Tippen, Klick oder Pfeil-Taste auf (`matAutocompleteDisabled` über das Signal `locked`, `reveal()` setzt `autocompleteDisabled` sofort und ruft `openPanel()`), nach Hinzufügen/Auswählen schließt sie wieder. Escape bei offener Liste schließt nur die Liste (Capture-Listener am Host, der das Event stoppt und `closePanel()` ruft: der Autocomplete schließt die Liste im keydown am Feld synchron, danach hielte der Overlay-Dispatcher des Dialogs das Escape für sein eigenes), das zweite bricht den Dialog ab
│   ├── home-office-card/       HomeOfficeCardComponent — Home-Office-Jahresauswertung (#283/#483, Premium im Jahres-Tab), seit #537 vom Backend: `ApiClient.getHomeOfficeReport(year, profileId?)` → `GET /api/reports/home-office/{year}` (Modell `domain/models/home-office.models.ts`, Zählregel nur im Backend). Lädt nur angemeldet + Premium (Muster Jahresvergleich), Jahres- und Profilwechsel laden neu; `loading`/`error` (mit „Erneut versuchen“)/`data`, `totalDays = 0` → Leerzustand. Die frühere lokale Rechnung (`domain/services/home-office-stats.ts`) ist entfallen: die Karte ist Premium, Premium setzt die Anmeldung voraus, einen Gast-Modus gibt es dafür nicht. Unberührt bleibt `ReportsService.homeOfficeDays` (Kalender-Icon aus dem Flag der geladenen Einträge, reine Darstellung, auch für Gäste). Druck: Jahres-Tab ist `.print-area`, Button „Als PDF speichern“ ruft `window.print()` (Premium, sonst Paywall)
│   ├── yearly-comparison-card/ YearlyComparisonCardComponent + YearlyComparisonLockedComponent — Jahresvergleich mit dem Vorjahr (#530, Premium im Jahres-Tab), siehe „Jahresvergleich (#530)“
│   ├── leave-balance-card/     LeaveBalanceCardComponent — reine Darstellung der Urlaubsübersicht (Settings, Reports; bewusst nicht im Dashboard: dort schob sie Start-/Endzeit und den Start-Button unter den sichtbaren Bereich)
│   ├── holiday-banner/         HolidayBannerComponent — „Heute ist Feiertag: …“ (#279), rein informativ
│   ├── open-entry-banner/      OpenEntryBannerComponent — Hinweis auf offenen Eintrag vor heute mit „Beenden“/„Später“ und optional „Fortsetzen“ (#385), rein darstellend
│   ├── charts/                 BarChartComponent, LineChartComponent (#531) — eigene SVG-Diagramme ohne Bibliothek, gemeinsame Basis `ChartBase`, siehe „Trend-Ansicht“
│   ├── time-input/             TimeInputComponent
│   └── work-profile-switcher/  WorkProfileSwitcherComponent + Add-/Manage-Dialoge (siehe #138/#244)
├── utils/
│   ├── german-holidays.util.ts  Pure — gesetzliche Feiertage je Bundesland (#279), Port von Mobile `german_holidays.dart`
│   ├── bundesland.util.ts       Pure — isBundesland / normalizeBundesland
│   ├── work-locations.util.ts   Pure (#526) — `normalizeWorkLocations`, `readWorkLocations`, `addWorkLocation` (Fehler empty/duplicate/tooLong/max), `suggestWorkLocations` (zuletzt verwendet zuerst, höchstens 10, ohne gewählte); Grenzen 5 Orte à 60 Zeichen
│   ├── entry-day.util.ts        Pure (#407) — Kalendertag eines Eintrags: `entryDay(entry)`/`entryDayKey(entry)` (für Verbraucher), `localDateFromEntryId`, `parseEntryId` (gültige `yyyy-MM-dd`-Id oder `null`), `calendarDateFromUtcMidnight` (lokale Mitternacht aus den UTC-Feldern, für Lesegrenzen)
│   ├── chart-scale.util.ts      Pure (#531) — `ChartPoint`/`ChartLabels`, `niceScale` (0 immer enthalten; kleinste „schöne“ Schrittweite mit 4 bis 6 Teilstrichen: 5/10/15/30 min, ab 1 h 1/2/2,5/5/10 × 10ⁿ h, damit die Grenzen nah an den Werten inkl. Soll liegen, z. B. 44 h mit Soll 40 h → 0 bis 50 h; sehr kleine Werte werden auf 4 Teilstriche aufgefüllt), `formatAxisHours`, `axisLabelStep` (Beschriftungen ausdünnen)
│   ├── duration-format.util.ts  Pure (#531) — `formatDurationHm`/`formatSignedDurationHm` (Format der Berichte `HH:MM`/`±HH:MM`, von `ReportsComponent` mitgenutzt)
│   ├── promise-timeout.util.ts  Pure (#426) — `withTimeout(promise, ms)` + `PromiseTimeoutError`, Timer immer mit `clearTimeout`
│   ├── calendar-keyboard.util.ts  Pure — Kalender-Tastenlogik (#377): `isCalendarNavKey`, `nextFocusDate`, `rangeKeys`, `rangeDiff`
│   └── work-profile-path.util.ts  Pure — `profileScopedPath` (Firestore-Pfad je Profil), `profileIdForApi` (Profil-ID → API-Form, `'default'` → `undefined`, #380)
└── models/index.ts        WorkEntry, WorkEntryType, Break, UserSettings, UserProfile, WorkProfile
```

### Key Angular-Regeln

Allgemeine Regeln (Signals, `inject()`, `@if`/`@for`, OnPush, kein `standalone: true`, kein `CommonModule`) stehen in `AGENTS.md`.

- **Kein `color="primary/warn/accent"`** auf Material-Buttons (M3-deprecated)

### Firebase / AngularFire-Regeln (kritisch)

AngularFire 20 bundelt **eigenes Firebase v11** in `node_modules/@angular/fire/node_modules/`. Das Projekt hat separat Firebase v12. Die Typen sind **inkompatibel** — niemals mischen:

```typescript
// ✅ RICHTIG — alles aus @angular/fire/*
import { Firestore, doc, onSnapshot, setDoc } from '@angular/fire/firestore';
import { Auth, authState } from '@angular/fire/auth';

// ❌ FALSCH — firebase/* und @angular/fire/* nie mischen
import { doc } from '@angular/fire/firestore';
import { onSnapshot } from 'firebase/firestore'; // anderes Modul-Bundle!
```

**`runInInjectionContext` für alle Firebase-Calls außerhalb des Constructors:**

```typescript
// Calls in switchMap / async-Callbacks benötigen runInInjectionContext
runInInjectionContext(this.injector, () => {
  unsub = onSnapshot(ref, snap => observer.next(snap.data()), err => observer.error(err));
});
```

**Nie `docData` / `collectionData` verwenden** — rxfire-Bug mit DocumentReference. Stattdessen eigene `new Observable(observer => { runInInjectionContext(...) })`.

### Einstellungen speichern (#597)

Vorher sendete jede Aktion der Einstellungsseite `{ ...current, feld }` per `PUT` (`current` aus dem `onSnapshot`-Signal): bei
zwei schnellen Änderungen trug die zweite den alten Wert der ersten zurück. Jetzt (Teil W1 der Planung `server/thoughts/536-plan.md`):
- **`ApiClient.patchSettings(patch, profileId?)`** → `PATCH /api/settings?profileId=` (Backend A1, Vertrag in `server/CLAUDE.md`),
  Body `SettingsPatchPayload` mit genau den gesetzten Feldern. Fehler (400 Problem Details mit `code`) werden als
  `HttpErrorResponse` geworfen.
- **`SettingsService.updateSettings(patch)`**: eingeloggt ein PATCH je Aufruf, **serialisiert** (Promise-Kette `_patchTail`: ein
  PATCH zur Zeit in Aufrufreihenfolge; ein Fehler erreicht den Aufrufer und bricht die Kette nicht). Profil
  (`activeProfileIdForApi`) und `effectiveDate` werden **beim Aufruf** festgehalten, nicht beim Senden. `effectiveDate` nur bei
  `weeklyTargetHours`/`workdays`: heutiger lokaler Kalendertag `yyyy-MM-dd` (`toDateKey(new Date())`, gleiche Ableitung wie
  `TodayService`, aber frisch, weil das Signal in gedrosselten Tabs nachhinken kann; nie `toISOString`). `bundesland: null` = Abwahl
  → `""`. Gast: wird in den gespeicherten localStorage-Stand gemergt (kein `effectiveDate`), sonst unverändert.
- **`SettingsPageService`**-Setter senden nur ihr Feld (`setTargetHours`, `setWorkdays`, `setVacationDays`, `setBundesland`,
  `setShowWorkLocationOnDashboard`, `setShowHomeOfficeOnDashboard`). Fehler gehen wie bisher an die Oberfläche; kein
  Offline-Speicher im Web (bewusst).
- **Berichte neu laden:** `ReportsService` (`_apiDaily`/`_apiWeekly`/`_apiMonthly`) hängt zusätzlich am Settings-Snapshot
  (`_settingsChanged$`, gemeinsamer Stream mit dem Settings-Signal, `distinctUntilChanged` per Wertvergleich). Der Snapshot kommt erst,
  wenn der PATCH am Server liegt, also laden die Berichte danach mit dem neuen Soll. Geladen wird erst ab dem ersten Snapshot (nicht
  mit dem Default); ein Fehler im Stream fällt auf die Defaults zurück und blockiert nicht. Trend, Insights und Jahresvergleich laden
  bei einer Einstellungsänderung noch nicht neu (offen). Seit #536 W3 laden Berichte und Trend bei geänderten Einträgen neu
  (siehe „Gleitzeit-Saldo mit Modus (#536, W3)“).
- **Tests:** `api-client.settings-patch.spec.ts`, `settings.patch.spec.ts` (nur das Feld, zwei schnelle Änderungen, Fehler, Profil,
  Gast), `settings.patch.tz.spec.ts` (`effectiveDate` um Mitternacht, LA/Auckland), `settings.service.spec.ts`,
  `settings.work-locations.spec.ts`, `reports.service.settings-reload.spec.ts`.
- **Deploy-Reihenfolge:** API (PR #604) vor Web; eine ältere API kennt `PATCH /settings` nicht (405).

### Gleitzeit-Saldo mit Modus (#536, W3)

Teil W3 der Planung `server/thoughts/536-plan.md` (Abschnitte 1.3, 2.3, 2.6). Der Saldo kommt vom Backend, das Dashboard rechnet nur
noch den Live-Anteil des heutigen Tags dazu.
- **Vertrag:** `ApiClient.getOvertimeBalance(date, tz, profileId?)` → `GET /api/overtime/balance?date=&tz=&profileId=` → `OvertimeBalance`
  (`domain/models/overtime-balance.models.ts`: `mode`, `date`, `balanceMs`, `referenceDayMs`, `startDate`, `startBalanceMs`, `correctionsMs`,
  `openEntryDates`, `months`, `lastUpdated`). Unbekannter Modus → legacy, fehlende Listen → `[]`. Im Legacy-Modus ist `balanceMs` = Minuten × 60 000,
  `referenceDayMs` 0. Dieser Aufruf ist die einzige Stelle, die ein Profil umstellt (Backend). `tz` = Gerätezone (`Intl`).
- **`OvertimeService.getBalance(date, profileId?)`:** eingeloggt über die API (404/405 einer älteren API → Rückfall auf `getOvertimeMs`/
  `getOvertimeLastUpdate` als legacy, andere Fehler werden geworfen), Modus je `uid|profil` gemerkt (`getMode`, `knownMode`). Gast: vor dem
  Stichtag (`GUEST_LEDGER_START`, Token, Standard `2027-01-01`, im Test ersetzbar) legacy aus `overtime_value`; ab dem Stichtag einmalige
  Umstellung nach Plan 2.4 (`activateOvertimeLedger`), danach `calculateOvertimeBalance` über die lokalen Einträge. Soll-Änderungen eines
  Gasts schreibt `SettingsService._localSave` in die Soll-Historie (`recordGuestTargetChange`, no-op ohne Ledger). Die alten Methoden
  (`getOvertime`, `saveOvertime`, ...) bleiben für den Legacy-Weg unverändert.
- **Dashboard:** `_initInner` lädt `getBalance(bezugstag, pid)`; Bezugstag = heute bei laufendem Eintrag, sonst der Tag des Eintrags
  (`entryDayKey`). Legacy: unverändert (gespeicherter Wert plus `lastUpdated`-Heuristik, PUT beim Stop). Ledger: Basis =
  `balanceMs − referenceDayMs` (nur wenn der angezeigte Eintrag am Bezugstag liegt) + Live-Anteil, `balanceMode()` = `'ledger'`.
  Kein Saldo-Write (Stop, manuelle Zeiten, Pausen, `updateInitialOvertime`); nach einer Aktion mit `workEnd` wird der Saldo neu geladen
  (`_refreshLedgerBase`, 30-s-Timeout, Fehler oder Überholung behalten den optimistischen Wert). Tageswechsel mit laufendem Timer (#372)
  lädt die Basis für den neuen Tag nach (`_reloadLedgerBase`); Fortsetzen (#385) und `reloadAfterRetroClose` nutzen dieselbe Formel.
- **„Saldo anpassen“:** im Ledger eine Korrekturbuchung, siehe „Korrekturbuchungen (#536, W4)“; `setOvertime`/`updateInitialOvertime`
  schreiben im Ledger weiter nichts.
- **R6 (Anmeldung):** `LoginComponent` hält über `DataSyncService.holdBalance()` die Saldo-Sperre von vor `signIn` bis nach `syncAll`;
  `getBalance` wartet darauf, damit das Konto nicht vor der Übernahme umgestellt wird. `syncAll` überträgt den Gast-Saldo nur, wenn
  der lokale Modus nicht ledger ist (`localTransferMs`), und räumt danach die lokale Ablage (`clearLocal`). Ist der Konto-Modus unbekannt,
  geht der Saldo weiter per Legacy-PUT (ein umgestelltes Profil ignoriert ihn im Backend).
- **Berichte und Trend:** `ReportsService` merkt sich den Einträge-Snapshot des angezeigten Monats; ändert er sich inhaltlich, erhöht er
  `EntriesRevisionService.revision` (`features/reports/entries-revision.ts`), und Tages-, Wochen-, Monatsbericht sowie `TrendViewService`
  laden neu. Der Monatsbericht sendet `date` = heutiger lokaler Kalendertag (`toDateKey(new Date())`, nie `toISOString`).
- **E2E:** Das Fake-Backend (`e2e/account.ts`) beantwortet `/overtime/balance` im Modus legacy aus dem `balance`-Dokument.
- **Tests:** `api-client.overtime-balance.spec.ts`, `overtime.balance.spec.ts` (eingeloggt, Rückfall, Sperre, Gast vor/an/nach dem
  Stichtag), `overtime-ledger-rules.spec.ts`, `dashboard.ledger.spec.ts` (Formel, Stop ohne PUT, Nachladefehler, Tageswechsel, Fortsetzen,
  Gegenprobe legacy), `dashboard.ledger.tz.spec.ts` (Bezugstag über den echten Mapper), `open-entry-close.spec.ts`,
  `data-sync.balance.spec.ts`, `login.spec.ts`, `settings.ledger.spec.ts`, `reports.service.entries-reload.spec.ts`, `trend-view.spec.ts`.
  Bestehende Mocks bekommen `getBalance` über `shared/testing/overtime-balance-fake.ts` (`withLegacyBalance`, `ledgerBalance`, ohne `vi`).

### Korrekturbuchungen (#536, W4)

Teil W4 der Planung `server/thoughts/536-plan.md` (1.3, F8). Im Ledger bucht „Saldo anpassen“ eine Korrektur; legacy bleibt exakt wie vorher.
- **Vertrag** (`server/CLAUDE.md`, „Korrekturbuchungen“): `ApiClient.getOvertimeCorrections(profileId?)` → `OvertimeCorrectionEntry[]`
  (`id`, `date` `yyyy-MM-dd`, `amountMs`, `note` oder `null`, `createdAt`), `addOvertimeCorrection(req, profileId?)` (Body nur mit gesetzten
  Feldern) → `{ correction | null, balance }`, `deleteOvertimeCorrection(id, profileId?)`. Modelle in `overtime-balance.models.ts`.
- **`OvertimeService`:** `getCorrections`/`addCorrection`/`deleteCorrection(…, profileId?)`. Eingeloggt über die API; jeder Fehler wird zu
  `OvertimeCorrectionError` (`core/services/overtime-correction-error.ts`, `code` = Problem-Details-`code`, dazu `network` bei Status 0 und
  `unknown`, `field`); `ledger_inactive` setzt den gemerkten Modus auf legacy, eine Buchung merkt den Modus aus `balance`. **Gast im
  Ledger** (Gast-Ledger aus W3): Korrekturen in `overtime_ledger.corrections` (Minuten), dieselben Prüfungen und Reihenfolge wie das
  Backend (`invalid_date`, `invalid_amount`, `invalid_note`, `before_start`, `too_many_corrections`, `not_found`), Zielwert über
  `differenceToTarget` (Port `OvertimeLedgerRules.DifferenceToTarget`, `domain/services/overtime-ledger-rules.ts`) gegen den lokal gerechneten
  Saldo am Ende des Tages; ohne Gast-Ledger `ledger_inactive`. Die Rechnung kannte Korrekturen schon (`calculateOvertimeBalance`).
- **Dialog** (`AdjustOvertimeDialogComponent`, `mode: 'ledger'`, `profileId`): Zielwert (Vorzeichen, Stunden, Minuten) plus Notiz
  (≤ 200 Zeichen); bucht selbst `targetBalanceMs` mit `date` = heutiger lokaler Kalendertag (`toDateKey(new Date())`), kein Datumsfeld, keine
  Rechnung im Client. Ergebnis `{ ledger: result }` oder `'ledgerInactive'`. Bleibt bei Fehlern offen: `invalid_amount` und |Zielwert| >
  100 000 min am Stundenfeld, `invalid_note` am Notizfeld, `concurrent_update`/`before_start`/`too_many_corrections`/`invalid_date` als
  `role="alert"` im Dialog, offline und sonstige als Snackbar; während der Buchung gesperrt (`disableClose`). „Auf 0 zurücksetzen“ bucht
  Zielwert 0. Legacy (ohne `mode`): unverändert `{ overtimeMs }`/`'reset'`.
- **Dashboard:** Icon im Ledger aktiv (nur bei `isSaving` gesperrt); Vorschlagswert `ledgerAdjustBaseMs` (laufender Eintrag: Basis ohne
  Live-Anteil, sonst der angezeigte Saldo), gebucht wird ins geladene Profil (`loadedProfileId`). `applyLedgerBalance(balance, pid)` übernimmt
  den Saldo der Antwort (gleicher Bezugstag; sonst Nachladen), `refreshLedgerBalance(pid)` lädt neu; beides nur für das geladene Profil im Ledger.
- **Einstellungen:** `SettingsPageService.overtimeMode`, `corrections`/`correctionsStatus` (`idle`/`loading`/`error`/`data`, überholte
  Antworten verworfen), `applyCorrection(result, pid)` (Saldo direkt, Dashboard, Liste neu), `deleteCorrection(id)` (`'deleted'`/`'notFound'`,
  danach Saldo, Liste und Dashboard neu), `onLedgerInactive()`, `retryCorrections()`. Liste `OvertimeCorrectionsListComponent`
  (`components/overtime-corrections-list/`, reine Darstellung) nur im Ledger unter dem Button: Datum per `Intl` in der App-Sprache aus dem
  Kalendertag, Betrag `+h:mm`/`−h:mm`, Notiz, Löschen mit `ConfirmDeleteCorrectionDialogComponent`; leer mit kurzem Text, Fehler mit „Erneut
  versuchen“. Ein `ledger_inactive` beim Laden der Liste schaltet auf legacy (ohne erneutes Laden). Der Verlauf (Monatsenden) wird nicht angezeigt.
- **Texte:** `settings.corrections.*` (de/en, Parität in `core/i18n-corrections.spec.ts`).
- **Tests:** `overtime-ledger-rules.spec.ts`, `api-client.overtime-corrections.spec.ts`, `overtime.corrections.spec.ts` (eingeloggt, Fehler,
  Gast), `adjust-overtime-dialog.spec.ts`, `overtime-corrections-list.spec.ts`, `settings.ledger.spec.ts`, `settings.corrections.spec.ts`,
  `dashboard.ledger.spec.ts` (Korrektur), `dashboard.corrections.spec.ts`; Test-Helfer `correctionEntry` in `shared/testing/overtime-balance-fake.ts`.
  E2E `e2e/overtime-corrections.spec.ts` (Gast im Ledger, Uhr 2027-01-13: buchen, Liste, Dashboard, Differenz 0, löschen, Fehler am Feld mit
  axe; Gegenprobe legacy). Das Fake-Backend der Konto-Tests (`e2e/account.ts`) kennt die Korrektur-Endpunkte nicht (es meldet weiter legacy).

### Netto-Zeilen der Berichte (#551)

Die Zeilen der Berichte zeigen **netto** (ohne Pausen): Tage im Wochen- und Monatsbericht (`day.netWorked`, auch `aria-label`)
und Wochen im Monatsbericht (`week.netWorked`). `worked`/`totalWorked` bleiben brutto im Modell. Die Karte „Gesamtarbeitszeit“ (Wochen- und Monatsbericht) zeigt `totalWorked − totalBreaks` (netto, wie das Backend es definiert), „Gesamtpausen“ steht als eigene Zeile darunter; die Zeilensumme entspricht damit der Gesamtarbeitszeit (Tage mit Netto ≤ 0 zeigen „—“, zählen in der Summe aber mit).
- **Vertrag:** `ReportDayDto.netWorkedMs`/`ReportWeekDto.netWorkedMs` (additiv). `ApiClient` liest `netWorkedMs ?? workedMs`
  (älteres Backend: Rückfall auf brutto, kein 0). Tag-Netto = brutto − abgeschlossene Pausen, **nicht bei 0 gekappt** (nur ein
  abgeschlossener Eintrag mit längerer Pause als Arbeitszeit wird negativ; ein Eintrag ohne Ende zählt seit #536 F4 mit 0).
- **Wochentage:** `ReportsComponent.dayLabel`/`dayAriaLabel` formatieren Wochentag und Datum der Zeilen per `Intl` mit `LanguageService.locale()` (`LOCALE_ID` bleibt fest Deutsch, die `date`-Pipe zeigte in der englischen Ansicht deutsche Wochentage). Andere `date`-Pipes der Berichte (Kopfzeilen, Monatsname) sind weiter an `LOCALE_ID` gebunden.
- **Gäste:** `report-calculator.ts` rechnet dieselben Werte (`dayBreaks`); Parität über `cases.json`.
- **Tests:** `api-client.reports.net.spec.ts`, `reports.net-rows.spec.ts`, `report-calculator.spec.ts`, Parität.

### Trend-Ansicht (#531)

Fünfter Tab „Trend“ in den Berichten (Premium; nicht im Dashboard). Eigener Tab statt Abschnitt im Wochen-/Monats-Tab:
der Trend hat ein eigenes Zeitfenster (12 Wochen/12 Monate bis heute) und hängt nicht an der Wochen-/Monatsnavigation.
- **Gate** in `reports.html` wie Wochen-/Monats-Tab (`!isLoggedIn` → Anmelde-Hinweis, `!isPremium` → gesperrte Karte mit
  `onPresentPaywall()`). Der Tab-Inhalt steht in `<ng-template matTabContent>`: `TrendViewComponent` entsteht erst im
  sichtbaren Tab und nur für Premium.
- **Laden:** `TrendViewService` (von `ReportsComponent` bereitgestellt, nicht root; die Wahl Wochen/Monate bleibt beim
  Tab-Wechsel) lädt nur, solange die Ansicht per `attach()` angehängt ist, und nur angemeldet + Premium
  (`ApiClient.getTrendReport(date, granularity, profileId?)` → `GET /api/reports/trend/{y}/{m}/{d}?granularity=`). Bezugstag =
  `TodayService.today()`; Profil-, Tages- und Granularitätswechsel laden neu. Keine Rechnung, kein Offline-Fallback: Zustände
  `loading`/`error` (mit „Erneut versuchen“)/`data`, leer = alle Buckets `hasData = false`.
- **Datum:** `buckets[].start/end` (UTC-Mitternacht) über `calendarDateFromUtcMidnight` (Zonen-Test `api-client.trend.tz.spec.ts`).
  Beschriftung: Wochen „KW n“ (`reports.calendarWeek`) aus dem Schlüssel, Monate per `Intl.DateTimeFormat(locale)` aus `yyyy-MM`.
- **Inhalt:** Wochen-Trend als Text (`weeklyTrend`, `comparedWeeks` aus der Antwort; `null` → Hinweis „zu wenig Daten“),
  Balken Arbeitszeit netto mit Soll-Marke, Linie „Überstunden im Zeitraum“ (`cumulativeOvertimeMs`, ab 0, ausdrücklich nicht der
  Gleitzeit-Saldo). Der letzte Bucket gilt als laufend.
- **Prognose zum Jahresende (#532):** Karte direkt unter dem Wochen-Trend (nur Trend-Ansicht, nicht im Dashboard), Text ohne Diagramm,
  neutral ohne Wertungsfarbe (Icon trending_up/down/flat nach Vorzeichen von Prognose minus Saldo). `forecast` der Antwort ist bei
  beiden Granularitäten gleich; fehlt es (älteres Backend) oder ist es `null`, steht der Hinweis „Für eine Prognose fehlen noch Daten“.
  `targetDate` (`yyyy-MM-dd`) wird als lokaler Kalendertag zerlegt (Zonen-Test `api-client.trend.tz.spec.ts`), nie über eine Zeitzone gelesen.
  Der Client rechnet nichts: Restwochen nur gerundet angezeigt (`< 1` → „weniger als eine Woche“, `0` → „das Jahr endet heute“ und
  die Prognose entspricht dem Saldo). Urlaub und Feiertage sind nicht berücksichtigt (Hinweis in der Karte). Texte `reports.trendForecast*`.
- **Diagramme (`shared/components/charts/`):** eigene SVG-Komponenten, keine Chart-Bibliothek. Breite per `ResizeObserver` in Pixeln
  (kein `viewBox`, damit die Schrift auf dem Handy nicht schrumpft), Achsenbeschriftungen werden bei schmaler Breite ausgedünnt
  (der jüngste Zeitraum bleibt). Lücke (`hasData = false`): Balken gestrichelte Grundlinie, Linie hohler Punkt; laufender Zeitraum:
  heller, gestrichelt umrandeter Balken bzw. gestricheltes letztes Linienstück; Legende nennt beides. Hover/Klick und Tastatur
  (Roving tabindex: ein Tab-Stopp, Pfeile/Home/End) füllen eine Detailzeile; jede Spalte ist `role="img"` mit `aria-label`, das SVG
  `role="group"`. Textalternative: visuell versteckte Tabelle (`cdk-visually-hidden`) mit denselben Werten. Farben nur über
  `--mat-sys-*`.
- **Tab-Leiste:** die kompakte Tab-Darstellung (4 px Abstand, 13 px) gilt bis 430 px, damit fünf Tabs auf 320–430 px ohne Blättern passen (seit #537 sechs Tabs, siehe „Insights“).
- **Tests:** `api-client.trend*.spec.ts`, `chart-scale.util.spec.ts`, `charts.spec.ts`, `trend-view.spec.ts`, `reports.trend.spec.ts`;
  E2E `e2e/trend.spec.ts` (ohne Konto) und `e2e/trend-account.spec.ts` (Emulatoren; Trend-Endpunkt per `page.route` gemockt,
  Testdaten `e2e/trend-data.ts`).

### Insights (#537)

Sechster Tab „Insights“ in den Berichten (Premium), Port der Mobile-Insights (`reports_page.dart`, `InsightsView`). Alle Werte
vom Backend, der Client formatiert nur.
- **Gate** in `reports.html` wie beim Trend (`!isLoggedIn` → Anmelde-Hinweis, `!isPremium` → gesperrte Karte mit Paywall), Inhalt
  in `<ng-template matTabContent>`.
- **Laden:** `InsightsViewService` (von `ReportsComponent` bereitgestellt, Muster `TrendViewService`): nur angehängt (`attach()`),
  angemeldet und Premium; `ApiClient.getInsightsReport(date, timeZone, profileId?)` → `GET /api/reports/insights/{y}/{m}/{d}?tz=`.
  Bezugstag = `TodayService.today()`, `tz` aus dem Token `BROWSER_TIME_ZONE` (`core/services/time-zone.ts`,
  `Intl.DateTimeFormat().resolvedOptions().timeZone`, im Test ersetzbar). Profil- und Tageswechsel laden neu. `loading`/`error`
  (mit „Erneut versuchen“)/`data`; leer = keine Wochentage und keine Startstunden (wie Mobile `hasNoData`).
- **Darstellung:** Zeitraum aus `from`/`to` (Kalendertage zerlegt, `Intl.formatRange` in der App-Sprache). Hinweis bei
  `overtimeStreak.isWarning` oben (warmer Ton statt Fehlerrot, `role="status"`). Wochentage als Liste: Name, Balken = Durchschnitt
  (relativ zum längsten, `aria-hidden`), „Ø HH:MM h · n Tage“, Abweichung als Chip mit Vorzeichen (0 ohne). Serie: aktuelle und
  längste, Schwelle als Hinweis. Heatmap: Zelle je Startstunde mit Abweichung vom Tagessoll als Text, Anzahl und kleinem Balken;
  Farbe nach Vorzeichen (über Soll `primary-container`, unter Soll `--ins-below` = Orange auf `surface` gemischt, Text on-surface;
  die Palette hat außer `error` keinen warmen Ton), Legende. Alle Werte stehen als Text da; Balken und Farben sind Zusatz.
- **Tab-Leiste:** Sechs Tabs passen auf 320–430 px ohne Blättern: bis 430 px die kompakte Form aus #531, unter 360 px zusätzlich 11 px Schrift und 2 px Abstand (`styles.scss`, Style-Budget von `reports.scss`); geprüft in `e2e/trend.spec.ts` (320/375 px).
- **Tests:** `api-client.insights.spec.ts`, `insights-view.service.spec.ts`, `insights-view.spec.ts`, `insights-view.tz.spec.ts`,
  `reports.insights.spec.ts`; E2E `e2e/insights-account.spec.ts` (Emulatoren, Endpunkt per `page.route` gemockt, Testdaten
  `e2e/insights-data.ts`, inkl. axe und 320 px).

### Jahresvergleich (#530)

Karte „Vergleich {Jahr} mit {Vorjahr}“ im Jahres-Tab der Berichte (Premium), zwischen Urlaubs- und Home-Office-Karte. Kein
neuer Tab, keine Diagramme, die Monatswerte (`months`) werden nicht angezeigt.
- **Gate** in `reports.html`: `svc.isPremium()` → `YearlyComparisonCardComponent`; angemeldet ohne Premium → kompakte gesperrte
  Karte (`YearlyComparisonLockedComponent`, gleicher Ordner, „Premium freischalten“ nur mit konfiguriertem RC Billing, dazu „Kauf wiederherstellen“);
  nicht angemeldet → dieselbe Karte mit „Anmelden“. Gesperrte Karten sind `no-print`.
- **Laden** (in der Karte, Input `year` = `leave.year()`): nur angemeldet + Premium, `ApiClient.getYearlyComparison(year, until?,
  profileId?)` → `GET /api/reports/yearly-comparison/{year}?until=MM-dd`. „Heute“ kommt aus `LEAVE_NOW` (dieselbe Uhr wie
  `LeaveBalanceService.isCurrentYear`); `until` = heutiger Tag genau dann, wenn das gewählte Jahr das laufende ist. Jahres- und
  Profilwechsel laden neu. Jahr < 2001 (Backend nimmt 2001–2100 an): keine Anfrage, Hinweis. Keine Rechnung, kein
  Offline-Fallback: `loading`/`error` (mit „Erneut versuchen“)/`data`; `current.hasData = false` → Leerzustand.
- **Darstellung:** echte Tabelle (Spalten Kennzahl, Jahr, Vorjahr, Differenz; Zeilenköpfe Arbeitszeit netto, Überstunden,
  Arbeits-, Urlaubs-, Krankheits-, Feiertage; versteckte `caption`). Differenzen nur mit Vorzeichen, ohne Wertungsfarbe; Dauern
  über `duration-format.util` (`HH:MM`, Differenz 0 ohne Vorzeichen), Prozent mit einer Nachkommastelle in der App-Sprache
  (`workedPercent = null` → kein Prozent). `previous.hasData = false` → Spalte „keine Daten“, Differenz „–“ (Screenreader „keine
  Differenz“). Stichtag-Hinweis aus dem `until` der Antwort („jeweils bis 15.11.“). Unter 480 px steht die Kennzahl als eigene Zeile
  über den drei Werten (CSS-Grid je Zeile); weil `display` der Tabellenelemente sich ändert, tragen sie explizite ARIA-Rollen.
- **Druck:** die Karte liegt in `.print-area`. Die Druckregel in `styles.scss` setzt Tab- und Sidenav-Container auf
  `position: static; overflow: visible` (vorher schnitt der Tab-Inhalt den Druckbereich nach der Überschrift ab).
- **Tests:** `api-client.yearly-comparison.spec.ts`, `yearly-comparison-card.spec.ts`, `reports.yearly-comparison.spec.ts`;
  E2E `e2e/yearly-comparison-account.spec.ts` (Emulatoren, Endpunkt per `page.route` gemockt, Testdaten
  `e2e/yearly-comparison-data.ts`, inkl. Druck-Treffertest und axe).

### Urlaubs- und Krankheitsauswertung drucken (#284)

Button „Urlaub/Krank drucken“ im Jahres-Tab neben „Als PDF speichern / Drucken“ (`.print-actions`, umbrechend; nur angemeldet,
Gast-Modus ohne Button). Ohne Premium Paywall wie beim Jahresdruck. Eigene Druckansicht, kein Bildschirm-Inhalt.
- **Ablauf** (`LeaveReportPrintService`, von `ReportsComponent` bereitgestellt): Profil und Profilname zum Klick festhalten,
  `ApiClient.getYearlyLeave(year, profileId?)` frisch laden (Button gesperrt, Spinner, „Wird geladen …“; Doppelklick = `busy`),
  Daten setzen, per `afterNextRender` auf das Rendern warten, dann `window.print()`. Fehler → Snackbar `leave.printLoadError`,
  kein Druckdialog. „Heute“/laufendes Jahr und Erstellungsdatum aus `LEAVE_NOW`.
- **Vertrag:** `GET /api/reports/yearly/{year}` liefert zusätzlich `months` (12), `vacationPeriods`, `sickPeriods`
  (`start`/`end` als Kalendertag `yyyy-MM-dd`, beschnitten und sortiert). `getYearlyLeave` setzt fehlende Listen (älteres
  Backend) auf `[]`; die lokale Rechnung (`leave-calculator.ts`, Gast) liefert sie nicht (Felder optional). Der Client rechnet
  nichts nach: Summenzeile = `vacationDaysTaken`/`sickDays`, leer = beide 0.
- **Darstellung** (`LeaveReportPrintComponent`, Host `print-only leave-print`): Titel, Profilname (nur Zusatzprofil),
  Erstellungsdatum; Summen (Anspruch/Resturlaub nur im laufenden Jahr, sonst Hinweis); Monatstabelle mit Summenzeile (ohne
  `months` keine Tabelle); Zeiträume getrennt nach Urlaub/Krank („03.08.–14.08. (12 Tage)“, ein Tag „10.02. (1 Tag)“, Datumsformat
  per `Intl` in der App-Sprache, Kalendertage zerlegt statt `new Date(iso)`, Zonen-Test `leave-report-print.tz.spec.ts`);
  leeres Jahr mit Hinweis; Fußnote zur Zählregel. Feste Druckfarben (auch im Dunkelmodus schwarz auf weiß).
- **Getrennter Druck:** Die Ansicht liegt außerhalb von `.print-area`. `styles.scss` blendet `.leave-print` im Druck immer aus,
  außer `<html>` trägt `print-leave-report` (`LEAVE_PRINT_CLASS`); dann wird `.print-area` ausgeblendet. Die Klasse setzt der
  Service direkt vor `print()` und entfernt sie bei `afterprint`, vor dem Jahresdruck (`onPrintYear` → `endPrintMode()`) und beim
  Verlassen der Seite. Die Überschrift des Jahresdrucks heißt seitdem „Jahresauswertung {Jahr}“ (`reports.printTitle`).
- **Style-Budget:** `reports.scss` ist am 8-kB-Limit; `.print-actions` teilt sich die Regel mit `.day-header-actions`, der
  Spinner-Abstand steht in `styles.scss`. Neue Styles für den Jahres-Tab gehören in eigene Komponenten.
- **Tests:** `api-client.spec.ts`, `leave-report-print.spec.ts`, `leave-report-print.tz.spec.ts`, `leave-report-print.service.spec.ts`,
  `reports.leave-print.spec.ts`; E2E `e2e/leave-report-account.spec.ts` (Emulatoren, Endpunkt per `page.route` gemockt, Testdaten
  `e2e/leave-report-data.ts`; Druck beider Richtungen mit Treffertest und `page.pdf`-Seitenzahl, Fehler ohne Druck, 320 px, axe,
  Free mit Paywall) und `e2e/print.spec.ts` (Gast ohne Button). Im E2E erst klicken, wenn der Button den Premium-Text zeigt: das
  Premium-Flag kommt nach dem Rendern aus Firestore.

### Feiertage (#279)

`getGermanHolidayIds(year, bundesland)` liefert `Map<'YYYY-MM-DD', GermanHoliday>`. Berechnung ausschließlich über UTC-Felder
(Ostern, Buß- und Bettag), „heute“ über lokale Felder (`toDateKey`), nie `toISOString()` — TZ/DST-sicher. Parität mit der
Mobile-Fixture (`mobile/test/domain/utils/german_holidays_fixture.dart`, im Spec 1:1 übernommen, bei Änderungen dort manuell nachziehen).
`DashboardService.holidayToday` ist reiner Hinweis (Soll/Überstunden unberührt) und liest `TodayService.today()` (lokale Mitternacht, `visibilitychange`/`focus`/`pageshow`).
Der Kalender (Reports, Tab „Täglich“, #371) markiert Feiertage rein visuell (fett, `--mat-sys-error`, Unterstrich, `matTooltip`,
`aria-label` via `shared.calendarHolidayAria`); das Jahr kommt aus dem angezeigten Monat (`viewDate`), `ReportsService.bundesland`
reicht die Einstellung durch. Wochen-/Monatslisten sind nicht markiert, die Auswahlfarbe hat Vorrang.

### Tageswechsel (#372)

`TodayService.today()` ist die einzige Quelle für „heute“ im Dashboard. Beim Wechsel gilt (Variante B):
- **Laufender Timer** läuft über Mitternacht weiter (ein laufender Vortag kommt auch über „Fortsetzen" ins Dashboard, #385), der Eintrag bleibt am Starttag; Soll und `isExtraDay` hängen am
  **Eintragstag** (`_targetDailyMs(settings, entryDay(entry))`, #407), nicht an „jetzt“. Autosave/Stop/Pause bleiben am Starttag.
  Nach dem Stop eines Vortagseintrags schaltet das Dashboard auf den neuen, leeren Tag um.
- **Gestoppter/leerer Eintrag** schaltet still auf den neuen Tag (`_init(uid, { dayChange: true })`, kein Speichern).
  Die Überstunden-Basis ist dann der gespeicherte Wert (ohne `calculateInitialOvertime`-Heuristik, `lastUpdated` ist nach
  einem Vortags-Save „heute“); Ausnahme: der geladene heutige Eintrag ist abgeschlossen und nach `workEnd` gespeichert.
- **Aktionen-Guard** `_ensureCurrentDay()` vor allen Schreibaktionen: ein gestoppter Vortagseintrag wird zuerst auf heute
  umgestellt, „Start“ nach Mitternacht schreibt nie in den Vortag. Liefert er `false` (Reinit überholt/fehlgeschlagen),
  bricht die Aktion ab; ein laufender anderer `_init` (Doppelklick, Login) wird vorher abgewartet (`_initRun`).
- `_init` hat einen Generationszähler (`_initGen`); überholte Läufe (Login, Tageswechsel) ändern weder Zustand noch Timer.
- Tests: feste lokale Daten + `vi.setSystemTime`, keine Zeitzonen-Annahme (lokal in Berlin/LA/Auckland/UTC prüfen).

### Profilwechsel (#380)

Das Dashboard lädt bei jedem Wechsel des Arbeitszeit-Profils (Header-Wechsler, Reload mit gemerktem Profil, `addProfile()`,
`deleteProfile(aktiv)`) vollständig für das neue Profil neu; nie darf etwas ins falsche Profil geschrieben werden.
- **Trigger** ist `WorkProfileService.activeProfileId$` (`distinctUntilChanged`), **nicht** ein Signal-Effect (`toObservable`
  hinkt dem Signal hinterher). Der Auth-Effect ruft `_init` in `untracked`, sonst abonniert er das Profil-Signal mit.
- `_loadedProfileId` = Profil der aktuell angezeigten Daten, synchron am Anfang jedes `_init` gesetzt. `_onProfileChange` ist
  idempotent (gleiches Profil → kein Lauf). Reads laufen mit explizitem Profil (`getTodayEntry(pid)`, seit #536 W3 `getBalance(date, pid)` statt
  `getOvertime(pid)`/`getLastUpdateDate(pid)`), nie „Eintrag A + Saldo B". Ein Profilwechsel ist nie ein stiller Tageswechsel (Ladezustand, Heuristik).
- **Schreibaktionen** halten Profil und `_initGen` zum Aktionsbeginn fest (`ActionCtx`) und schreiben Eintrag, dann Saldo
  (mit dem vor dem ersten `await` eingefrorenen Wert) explizit in dieses Profil (`saveEntry(entry, pid)`, `saveOvertime(ms, pid)`).
  Nach einer Überholung (Profilwechsel mitten in der Aktion) werden nur Folgeschritte (Timer-Start, Reinit) abgebrochen.
  Der Aktionen-Guard `_ensureCurrentDay` wartet zusätzlich auf einen laufenden Ladevorgang.
- **Timer wird eingefroren:** `_init` stoppt ihn ohne Speichern, der Eintrag bleibt im alten Profil laufend und läuft beim
  Zurückwechseln weiter. Autosave schreibt mit `_loadedProfileId`.
- `updateInitialOvertime(ms, profileId?)` schreibt in das übergebene Profil (Settings-Seite: das angezeigte), sonst ins geladene;
  `SettingsPageService` lädt den Saldo je Profil und verwirft überholte Antworten.
- Test-Helper `shared/testing/work-profile-fake.ts` (ohne `vi`: `tsconfig.app.json` kompiliert ihn mit `types: []` mit).
- `WorkProfileService.deleteProfile(aktiv)` wechselt zuerst ins Standard-Profil und ruft erst dann die API (kein Autosave
  mehr ins zu löschende Profil; bei API-Fehler Rückwechsel).
- **Guard-Hook (Stufe 2):** `WorkProfileService.registerSwitchGuard(guard): () => void` + `requestSwitch(id): Promise<boolean>`
  (Registry, der Core kennt keine Features). Guards laufen sequenziell vor dem Wechsel, `false`/Ausnahme/parallele Anfrage
  (`_switchPending`) = kein Wechsel. Nutzer: `DashboardService` (Constructor, nicht die Component: der Timer läuft auch ohne
  gerendertes Dashboard) fragt bei laufendem Timer über `ProfileSwitchConfirmService` (Dialog, `shared/components/work-profile-switcher/`,
  lazy per `Injector` aufgelöst), stoppt/speichert via `stopRunningTimerForSwitch` im alten Profil (Rollback bei Fehler, Snackbar)
  und wechselt erst danach. Interaktiv über Guard: Header-Wechsler (`requestSwitch`) und `addProfile()` (#394: Profil wird ZUERST per API angelegt, dann laufen die Guards;
  Rückgabe `null` = abgelehnt, das angelegte Profil wird best-effort wieder gelöscht, scheitert die API, wurde nichts gestoppt). **Bewusst ohne Guard:** `setActiveProfile`, `deleteProfile(aktiv)`, Reload mit
  gemerktem Profil, Logout (dort gilt das „Einfrieren").
- **Test-Falle (Vite 7.3 SSR-Transform, Ursache von #370/#380):** Steht ein importierter Wert direkt als Klassenfeld-Initializer
  (`x = IMPORTIERTE_KONSTANTE;`), hebt der Transform ihn als Schnappschuss `const X = import.X` vor die Klasse. Ist das Modul
  im Vollauf zu diesem Zeitpunkt noch nicht ausgewertet, ist der Wert `undefined` (nicht deterministisch, Einzellauf grün).
  Kein Importzyklus im Quelltext (`madge --circular`: 0). Abhilfe: Wert im Constructor zuweisen oder als Argument/Ausdruck
  einbetten (`[...X]`, `signal(X)`), nie als nackte Referenz.

### Kalendertag eines Eintrags (#407)

Alle Clients schreiben `date` als **UTC-Mitternacht** des lokalen Kalendertags (`ApiClient.toDto`, Backend 1:1). Beim Lesen
daraus einen Zeitpunkt zu machen (`new Date(iso)`, `Timestamp.toDate()`) und lokale Felder zu zerlegen ergibt **westlich von UTC
(z. B. Los Angeles) den Vortag**: falsche Anzeige, Soll/Wochentag, KW, „ist heute?“ (Start/Stop/manuelle Zeiten blockiert),
Kalenderpunkt, Jahresgrenze Urlaub und beim Speichern der falsche Tages-Slot. In UTC und östlich (Europa, Auckland) fällt das nicht auf.
- **Vertrag:** Der Kalendertag eines Eintrags kommt aus der `id` (`yyyy-MM-dd`, bei Monatsdokumenten Monat + Tages-Key).
  `WorkEntry.date` ist ab den **Lesegrenzen** die **lokale Mitternacht** dieses Tages (`new Date(y, m-1, d)`), nie ein UTC-Zeitpunkt.
- **Lesegrenzen** (nur dort wird normalisiert): `ApiClient.fromDto` (`parseEntryId(dto.id)`, sonst `calendarDateFromUtcMidnight(new Date(dto.date))`),
  `WorkEntryService._fromFirestore` (gleiche Reihenfolge; fehlen gültige `id` und `date`, liefert er `null`), die Berichts-DTOs
  `getWeeklyReport`/`getMonthlyReport` (`start`, `end`, `month`, `days[].date`, immer UTC-Mitternacht des Backends, über
  `calendarDateFromUtcMidnight`). localStorage (`_fromLocalJson`) und `emptyEntry` erzeugen `date` schon lokal.
- **Helfer** (`shared/utils/entry-day.util.ts`): `parseEntryId(id)` liefert die lokale Mitternacht oder `null` bei Platzhalter-Ids
  (`'x'`, `'1'`, ISO-Strings, `2026-02-30`; mit Round-Trip-Prüfung), `calendarDateFromUtcMidnight(d)` liest die **UTC**-Felder.
  Neue Lesepfade rufen diese Helfer, nie `new Date(iso)` auf einem `date`-Feld.
- **Verbraucher: Tag eines Eintrags = `entryDay(entry)` / `entryDayKey(entry)`, nie die Felder von `entry.date`** (Defense-in-Depth
  zusätzlich zu den Lesegrenzen). `entryDay` liefert die lokale Mitternacht (neues Objekt): gültige `id` → Tag der `id`, sonst
  (Platzhalter-Ids wie `'x'`, `crypto.randomUUID()`, Test-Mocks) die lokalen Felder von `date`; `entryDayKey` ist der `yyyy-MM-dd`-Schlüssel.
  Umgestellt sind `DashboardService` (`_isCurrentDay`, `_onDayChange`, Soll beim Laden, Reinit nach Mitternacht, `_parseTime`,
  `_targetDailyMs` in `_recalculateOvertime`/`_recalculateState`), `DashboardComponent.onEditBreak` (`entryDate`), `ReportsService`
  (`daysWithEntries`, `selectedDayEntries`), `report-calculator` (Tages-/Wochenfilter, Berichtstag-Schlüssel, KW), `overtime.utils`
  (`getEffectiveWorkDays`, `getWeekEntriesForDate`), `leave-calculator` (Jahresgrenze); `EditEntryDialogComponent` bildet die `id` neuer
  Einträge mit `toDateKey(date)` statt `toISOString()`. Neue Verbraucher rufen `entryDay`/`entryDayKey`. Nicht betroffen, weil lokal
  erzeugt: `emptyEntry`, Kalenderzellen, die aus dem Backend gelieferten Berichtstage (`days[].date` der Berichte).
- **Schreibpfade bleiben auf `date`** (`ApiClient.toDto`: UTC-Mitternacht aus den lokalen Y/M/D, `WorkEntryService._localSave`). Sie
  definieren das Speicherformat; da `date` nach der Lesegrenze korrekt ist, ändert sich das Wire-Format nicht (keine Migration).
  Zeitpunkte (`workStart`, `workEnd`, Pausen) sind echte Instants und nicht betroffen. Bereits unter dem Nachbartag überschriebene
  Daten werden nicht repariert.
- **Tests:** Zonen-Regressionstests heißen `*.tz.spec.ts` und schicken UTC-Mitternachts-DTOs/-Timestamps **durch die echten Mapper**
  (`shared/testing/mapped-entries.ts`: `mapWorkEntryDtos`, `entryDto`; ohne `vi`, `tsconfig.app.json` kompiliert es mit). Direkt
  gebaute Einträge mit lokalem `date` umgehen die Lesegrenze und fanden den Fehler nie. CI führt sie zusätzlich unter
  `TZ=America/Los_Angeles` und `TZ=Pacific/Auckland` aus (`--include 'src/**/*.tz.spec.ts'`; ohne Treffer bricht der Builder mit
  Fehler ab). Die Verbraucher-Tests (`*.entry-day.spec.ts`) sind zonenunabhängig: Fixture ist ein **inkonsistenter Eintrag** (`id`
  Montag `2026-10-05`, `date` Sonntag `2026-10-04`, ebenso `2026-11-01`/`2026-10-31` und `2026-01-01`/`2025-12-31`), der eine Lesegrenze
  simuliert, die den Vortag lieferte; sie laufen im normalen Vollauf. `isExtraDay` hat kein öffentliches Signal und wird dort über
  den internen Zustand (`_s`) geprüft. Specs, die eine Component mit `protected readonly WorkEntryType = WorkEntryType` rendern
  (`EditEntryDialogComponent`), treffen im Vollauf die Vite-SSR-Falle: dort ohne Template instanziieren. `timezone-canary.tz.spec.ts` prüft, dass eine gesetzte Zone im Testlauf wirklich greift (unbekannte Zone = stiller UTC-Rückfall,
  Vitest-Prozess erbt `TZ`). Behauptet wird nur über lokale Felder und `new Date(y, m, d)`, nie über absolute Zeitpunkte;
  `process` ist in der Spec-Konfiguration nicht typisiert (`globalThis.process?.env?.['TZ']`).
  Die Vollsuite läuft nur unter UTC und Berlin in CI; unter LA/Auckland ist sie grün (Stand #407), aber nicht Teil von CI.

### Offene Einträge vor heute (#385)

Ein über Mitternacht gelaufener Timer bleibt nach einem Reload als Eintrag mit Start und ohne Ende am Vortag stehen
(das Dashboard lädt nur „heute“). Das Dashboard zeigt unter dem Feiertagsbanner einen nicht-modalen Banner für den
neuesten offenen Eintrag vor heute (Ursache und Mobile-Vorlage: PR #405). Ohne Nutzeraktion ändert sich nichts.
- **Suche** (`OpenEntryService`, `features/dashboard/open-entry.ts`): aktives Profil, aktueller und Vormonat (`new Date(y, m-2, 1)`,
  Januar → Dezember Vorjahr), je Monat eigenes try/catch, über `WorkEntryService.getEntriesForMonthOnce`. Filter: Typ work, Start
  gesetzt, kein Ende, `id`-Tag < heute (`TodayService.today()`, String-Vergleich), nicht der im Dashboard angezeigte Eintrag
  (laufender Vortag, #372). Trigger: Auth (erst nach der ersten Emission), Profil, Tag, Eintragswechsel im Dashboard. Ein
  Kontext-Epoch (Nutzer/Profil) und eine Suchsequenz verwerfen überholte Ergebnisse.
- **Tag immer aus der `id`**, nie aus `date` (bewusst weiter so, auch nach #407): Beim Zurückschreiben wird `date` auf das lokale
  Datum aus der `id` gesetzt (`localDateFromEntryId`, kommt seit #407 aus `shared/utils/entry-day.util.ts`, `open-entry.utils.ts`
  re-exportiert sie). Die frühere Falle (UTC-Mitternacht ergab westlich von UTC den Vortag) ist seit #407 an den Lesegrenzen
  behoben, siehe „Kalendertag eines Eintrags (#407)“.
- **„Später“:** blendet alle Kandidaten des aktuellen Nutzers und Profils für die Sitzung aus; Schlüssel `uid|profileId|yyyy-MM-dd`
  (ausgeloggt `anon`), nicht persistent (Reload zeigt wieder an).
- **Beenden** (`OpenEntryCloseService`, `open-entry-close.ts`): alle Zugriffe mit dem Profil des Kandidaten (`profileId` je Aktion,
  #380-Semantik): Einstellungen des Profils (`getSettingsOnce`), Monat frisch lesen (nicht mehr offen ⇒ `alreadyClosed`), Ende mit
  frischer Uhr prüfen (`isValidOpenEntryEnd`), offene Pausen zum Ende schließen, `calculateAndApplyBreaks`, Saldo
  `alt + Netto − Soll(Eintragstag) + manualOvertimeMinutes`, **erst Saldo, dann Eintrag**; schlägt der Eintrag-Write fehl, wird der
  Saldo best-effort zurückgesetzt (Rollback, sonst zählt ein Wiederholen doppelt). Der Saldo geht eingeloggt mit
  `keepLastUpdated: true`, ausgeloggt wird `saveLastUpdateDate` nie aufgerufen. Ergebnis: `closed | alreadyClosed | invalidEnd |
  invalidEntry | failed | busy`.
- **Saldo-Modus ledger (#536, W3):** Beenden schreibt nur den Eintrag (kein Saldo, kein Rollback); der Saldo kommt danach vom Backend.
- **`DashboardService.reloadAfterRetroClose(pid)`:** zieht die Saldo-Basis neu (no-op bei anderem Profil). Läuft im Dashboard ein
  Vortag über Mitternacht, läuft kein `_init` (er würde den Timer verwerfen), es wird nur die Basis erneuert; sonst stiller Reload
  (`dayChange`). Richtung der Abhängigkeit: `OpenEntryService` → `DashboardService`, nie umgekehrt.
- **Abweichung zu Mobile:** `manualOvertimeMinutes` wird eingerechnet (wie beim Dashboard-Stop). Den Saldo-Rollback bei
  Eintrag-Fehler hat Mobile seit #410 ebenfalls. `keepLastUpdated` sendet Mobile seit #406 ebenfalls (`CloseOpenWorkEntry`, Body nur bei `true`).
- **Grenzen:** Einträge älter als der Vormonat und andere Profile werden nicht gefunden, kein Re-Check beim Zurückkehren in den
  Tab, Reports-Darstellung offener Einträge #404. „Fortsetzen" gibt es nur für den neuesten Eintrag, nur bei leerem heutigem Tag
  und höchstens 24 h Alter; eine Ablehnung bleibt still (ohne Text, der Banner wird neu gesucht). Ein Service-Aufruf in der
  Ladelücke des Pins (z. B. `startOrStopTimer`) wartet auf den Pin und stoppt danach den gepinnten Lauf; im UI ist das wegen des
  Spinners nicht erreichbar.
- **Fortsetzen (Web-Parität zu Mobile PR 1b #422):** Der Banner bietet für den **neuesten** sichtbaren Kandidaten „Fortsetzen" an
  (`OpenEntryService.canResume`, Button Später Text / Beenden stroked / Fortsetzen flat; ohne `canResume` bleibt das alte Aussehen).
  - **Regel** `canResumeOpenEntry({ entry, now, todayId, todayIsEmpty })` (`domain/utils/open-entry.utils.ts`): Typ work, Start, kein
    Ende, `id` < heute, Alter ≤ 24 h (inklusiv), heute leer. Einzige Regel für Anzeige und Durchsetzung (Tap prüft mit frischer Uhr neu).
  - **`DashboardService.todayIsEmpty`** = nicht ladend **und** `_loadOk` (letzter `_initInner` fehlerfrei; nach einem Fehler ist
    `status` ebenfalls `ready`) **und** angezeigt wird heute, Typ work, kein Start. Heutiger Urlaub/Krank ist nicht „leer".
  - **Pinning:** `resumePastEntry(entry, pid)` wartet auf laufende `_init`, prüft dann synchron (Profil, `todayIsEmpty`, Regel) und
    startet `_init(uid, { pinned: { id } })` ohne dazwischenliegendes `await`. `_initInner` liest den Monat frisch
    (`getEntriesForMonthOnce`), validiert erneut (offen, ≤ 24 h) und setzt `date` auf das lokale Datum aus der `id` (UTC-Falle). Lesefehler
    oder ungültiger Eintrag fallen auf den normalen Pfad für heute zurück (Dashboard bleibt geladen, Ergebnis `false`). Die Saldo-Basis
    ist der gespeicherte Saldo (`storedBase = dayChange || pinned`, nicht die `lastUpdated`-Heuristik); der Zustand wird zurückgesetzt
    (Spinner). `_pinnedGen === _initGen` entscheidet über `true`; danach sofortiger `_tick()`. Kein Write, kein `ActionCtx`
    (Überholung über `_initGen`); Timer, Stop, Mitternacht laufen unverändert nach #372.
  - **`OpenEntryService.resume(candidate)`:** `busy`-Guard, Regel erneut, `await resumePastEntry`; Erfolg entfernt den Kandidaten und
    erhöht `closedCount` (Fokus), Ablehnung erhöht `_clockTick` und sucht still neu. **Flash-Schutz:** wechselt die Dashboard-Id,
    wird der vorherige Tag synchron aus den Kandidaten entfernt (nach Pin, Stop und Reinit sonst kurz wieder als Banner sichtbar).
  - **`busy`-Härtung:** Reset nur bei unverändertem Kontext-Epoch (auch für `endEntry`), der Kontextwechsel setzt `busy` selbst zurück.
  - Texte: `dashboard.openEntryContinue`, `dashboard.openEntryContinueSemantics` (`aria-label` mit Datum, ohne `aria-describedby`).
    Fortsetzen löst keine zusätzliche Ansage aus.
- **Deploy-Reihenfolge: API vor Clients (Web und Mobile).** `keepLastUpdated` kommt aus Backend-PR #408. Eine ältere API ignoriert das Feld; Beenden
  funktioniert dann, setzt aber `lastUpdated` (altes Verhalten), und die Heuristik im Dashboard kann im Fall „beenden, heute
  arbeiten, neu laden“ eine falsche Basis liefern. (Bestehend und nicht Teil davon: der Kommentar in
  `DashboardService.updateInitialOvertime` („kein lastUpdated-Update“) trifft eingeloggt ebenfalls nicht zu.)
- **A11y:** Textblock `role="status"`, Buttons per `aria-describedby` auf den Titel, einmalige polite `LiveAnnouncer`-Ansage je
  Eintrag, nach dem Entfall Fokus auf den nächsten Banner bzw. den Anker `p.timer-label` (`tabindex="-1"`, kein Zusatztext).

### Reentranz-Sperre (#426)

Web-Pendant zu Mobile #413 (`mobile/CLAUDE.md`, „Reentranz-Sperre (#413)“). Überlappende Schreibaktionen im `DashboardService`
(Doppel-Start, Doppel-Stop, Tap im Ladefenster, Tap während des Autosaves, Stop parallel zum Profil-Guard) wurden vorher
nicht serialisiert. Jetzt gilt:
- **Verwerfen statt Queue:** `_runAction(body, discarded)` umschließt `startOrStopTimer`, `startNewSession`, `startOrStopBreak`,
  `setManualStartTime`, `setManualEndTime`, `clearEndTime`, `updateBreak`, `deleteBreak` (Rumpf in `_xxxBody`) und
  `stopRunningTimerForSwitch`. Läuft schon eine Aktion, liefert der zweite Aufruf sofort `undefined` (bei
  `stopRunningTimerForSwitch` `false`): kein Fehler, kein Zustand, kein zweiter Restart-Dialog. Prüfen und Setzen der Sperre
  geschehen **synchron vor dem ersten `await`** (`_busy`); Fehler des Bodys erreichen den Aufrufer unverändert, die Sperre ist danach frei.
- **Besitz über ein Token** (`_actionToken`): das `finally` gibt die Sperre nur frei, wenn sie noch der eigenen Aktion gehört.
  `_initInner` setzt sie **nur bei echtem Profilwechsel** zurück (`profileChanged`): ein Tap im neuen Profil wird nicht verworfen,
  nur weil im alten ein Write hängt, und die alte Aktion löscht die neue Sperre nie. Tageswechsel, Login/Logout, Retro-Close und
  „Fortsetzen“ lösen sie nicht (die Aktion schreibt im Profil des Aktionsbeginns zu Ende).
- **`isSaving`** ist ein eigenes Signal im Service (`_saving`, Spiegel von `_busy`), **nicht** in `DashboardState`: ein Reinit
  mitten in der Aktion darf die UI nicht entsperren.
- **Autosave:** startet nie während einer Aktion oder eines laufenden Autosaves (`_autoSaveRun`); der Zähler bleibt dann stehen
  und der nächste Tick versucht es erneut (kein 30-s-Loch). Eine Aktion wartet vor ihren Writes auf einen laufenden Autosave
  (er überholt den frischen Eintrag nie).
- **Timeouts je Write-Block, 30 s** (`withTimeout` aus `shared/utils/promise-timeout.util.ts`, `PromiseTimeoutError`): Eintrag-Write
  (`_recalculateState`), Saldo-Block (`saveOvertime` + `saveLastUpdateDate` als EIN Block, lokales `timedOut`-Flag: nach dem
  Timeout wird `lastUpdated` nicht mehr nachgeholt) und Autosave (still). Ein Timeout ist ein Schreibfehler (Rejection). Ein
  aufgegebener Write ist nicht abbrechbar und kann später landen („unbekannter Ausgang“; der Saldo ist absolut, Wiederholen
  überschreibt; keine Heilung nach spätem Landen). Das Timeout-Limit ist ein Literal-Feld (`_writeTimeoutMs = 30_000`), keine
  importierte Konstante (Vite-SSR-Falle, siehe „Test-Falle“). Worst Case einer Stop-Aktion: Autosave 30 + Eintrag 30 + Saldo 30 + Saldo (Duplikat, siehe unten) 30 s.
- **`stopRunningTimerForSwitch`** wartet auf `_actionDone` (nie rejected) und läuft danach **ohne weiteres `await`** in
  `_runAction(body, false)` (ein `await` dazwischen wäre ein Fenster für einen Doppel-Stop). **`resumePastEntry`** liefert `false`,
  solange eine Aktion läuft (Prüfung vor und nach der Ladelücke), ohne Pin-Read.
- **Nicht gesperrt:** `updateInitialOvertime` (eine Nutzereingabe der Settings-Seite darf nicht still verworfen werden; das
  Dashboard-Icon „Überstunden anpassen“ ist bei `isSaving` deaktiviert), `reloadAfterRetroClose`, `_onDayChange`, `_init`.
- **UI:** `dashboard.html` bindet `svc.isSaving()`: Haupt- und Pausen-Button mit `[disabled]` + `[disabledInteractive]="true"`
  (`aria-disabled`, Fokus bleibt; **Material fängt Klicks bei `<button>` nicht ab**, der Handler feuert, der Service verwirft: nur dort
  einsetzen, wo ein verworfener Aufruf folgenlos ist), alle übrigen Elemente (Zeitfelder, Clear-Button im `TimeInputComponent`,
  Pause bearbeiten/löschen, „Überstunden anpassen“) mit reinem `[disabled]`. Kein Spinner, keine neuen Texte. Eine SCSS-Regel auf
  `[aria-disabled='true']` macht den Haupt-Button sichtbar deaktiviert (`.running`/`:not(.running)` überschreiben sonst die
  Material-Disabled-Farben; nicht über die Klasse `mat-mdc-button-disabled-interactive` selektieren, Material setzt sie schon bei
  `disabledInteractive` allein).
- **Z1 (behoben, Review-Fund zu PR #444):** Das `change`-Event eines `<input type="time">` feuert in Chromium (per Playwright geprüft)
  nicht erst beim Verlassen, sondern nach jeder gültigen Teiländerung (Tastatur „0930“: 09:00, 09:03, 09:30; Picker: bei Auswahl). Jedes
  Event hätte `setManualStartTime`/`setManualEndTime` gestartet; der erste Write sperrt die Felder (`isSaving`), weitere Ziffern gingen
  verloren und die Tastatur verlor den Fokus (nur eingeloggt, bei API-Latenz). **Lösung: Entprellen + Flush beim Verlassen, nur im
  Dashboard.** `TimeInputComponent` hat den Opt-in-Input `settle` (boolean, Default aus):
  - Ohne `settle` (Pausen-Dialog `edit-break-dialog.html`) unverändert: jedes `change` geht sofort als `timeSelected` hinaus.
  - Mit `settle` (in `dashboard.html` nur die Felder Start und Ende, nicht der Clear-Button): letzter Wert gewinnt. `timeSelected` geht
    nach 600 ms Ruhe (Literal-Feld `_settleMs`, jede Änderung startet die Ruhezeit neu) **oder sofort beim Verlassen** (`blur`, Flush)
    genau einmal mit dem letzten Wert hinaus; ein Blur ohne neue Eingabe oder nach dem Entprell-Emit sendet nichts. Leere Werte werden
    wie bisher ignoriert.
  - **Sperre:** Während `disabled()` wird nie gesendet. Läuft die Ruhezeit während einer Sperre ab (oder kommt der Blur dann), bleibt der
    Wert vorgemerkt und geht beim Entsperren hinaus (ein Entsperren vor Ablauf zieht nichts vor). Ein getippter Wert wird so nie still
    verworfen, solange die Komponente lebt. Normalerweise tritt das nicht ein: die Sperre entsteht erst durch einen bereits
    emittierten Write.
  - **Destroy:** Der Timer wird über `DestroyRef` aufgeräumt, ein noch nicht gesendeter Wert verfällt ohne Emit.
  - Folge: Die Zeitfelder lösen nicht mehr einen Write je Teiländerung aus, sondern einen nach der Ruhezeit bzw. beim Verlassen
    (Verzögerung bis 600 ms). Tests: `time-input.spec.ts` (Fake-Timer),
    `edit-break-dialog.spec.ts` (kein Opt-in), `dashboard.spec.ts` (Opt-in an beiden Feldern), `e2e/time-input.spec.ts` (Chromium: Tastatureingabe
    ergibt einen Write, Blur flusht sofort).
- **Grenzen:** Lesezugriffe (`_ensureCurrentDay`, `_initInner`, `reloadAfterRetroClose`) haben keinen Timeout (ein dort hängender Read
  sperrt weiter, Folge-Taps werden aber verworfen); das Speichern des Edit-Pausen-Dialogs ist nicht gesperrt (ein vor der Aktion
  geöffneter Dialog kann sein Ergebnis verlieren, extrem selten); ein verworfener Tap ist nur an den deaktivierten Elementen
  erkennbar; die Race tritt nur eingeloggt (API-Latenz) auf, Absicherung ausschließlich über Unit-Tests mit Deferred-Gates.
  `OpenEntryCloseService` hat einen eigenen Lock (kein globaler Mutex).
- **Tests:** `dashboard.busy.spec.ts` (W1-W17), `shared/testing/dashboard-world-fake.ts` (Welt mit Hold/Release/Fail je Zugriffsart,
  gemeinsames Log; ohne `vi`, `tsconfig.app.json` kompiliert es mit), `dashboard.spec.ts` (W19), `time-input.spec.ts`. Specs ohne
  echten Flush: nur Deferred-Gates und `advanceTimersByTimeAsync`; ein Test mit offenem Gate gibt es vor Testende frei
  (`afterEach`: `releaseAll()`, dann `vi.getTimerCount()` == 0).

#### Fehler beim Speichern / Kompensation (#426 B)

Web-Pendant zu Mobile #412 („Fehler beim Speichern (#402)“). Gilt für Aktionen mit Saldo-Block (= `_recalculateState` mit `save` und
gesetztem `workEnd`: Stop, `setManualEndTime`, sowie `setManualStartTime`/`updateBreak`/`deleteBreak` auf bereits beendetem Eintrag):
- **Ablauf:** Der Zustand wird wie bisher sofort optimistisch gesetzt, `ActionCtx.beforeState` hält den Zustand vor der Aktion (in `_ctx()`
  synchron erfasst). Scheitert der **Eintrag**-Write (Fehler oder 30-s-Timeout): nichts geschrieben, `_rollback(ctx)`, `DashboardSaveError`.
  Scheitert der **Saldo**-Block: `_rollback(ctx)` (synchron), dann `_compensateEntry(ctx)` (`saveEntry(beforeState.workEntry, ctx.pid)`
  best-effort mit eigenem 30-s-Timeout, Fehler still, nie `saveLastUpdateDate`), dann `DashboardSaveError`; geworfen wird nie der
  Kompensationsfehler. `_rollback` fasst State/Timer nur an, wenn die Aktion nicht überholt wurde (`_isCurrent`); die Kompensation läuft
  über `ctx.pid` auch nach einem Profilwechsel. Nach einem Fehler gibt es keinen Mitternachts-Reinit.
- **Abweichung zu Mobile:** Mobile schreibt Eintrag -> Saldo -> *dann* den State. Das Web setzt den State vor dem `await` (der Stop hält den
  Timer vorher an, ein späterer State-Wechsel würde die Anzeige um die API-Latenz verzögern und den Timer weiterlaufen lassen) und nimmt ihn
  bei Fehlern per Snapshot zurück; das Endergebnis (Daten und Anzeige = Vorzustand) ist identisch.
- **Meldeweg:** Der Service wirft die typisierte Rejection `DashboardSaveError` (`dashboard-save-error.ts`, `cause` = ursprünglicher
  Fehler bzw. `PromiseTimeoutError`, keine Eintragswerte in der Meldung); Signaturen unverändert. `DashboardComponent.guarded()` umschließt
  alle Schreibaufrufe, fängt **nur** diesen Typ, zeigt die Snackbar `dashboard.saveError` und reicht die Ursache an den globalen
  `ErrorHandler` (Sentry). Andere Fehler laufen unverändert weiter, verworfene Taps und `'restart-dialog'` bleiben ohne Meldung.
  `stopRunningTimerForSwitch` fängt jede Rejection und liefert `false`; die Meldung kommt weiter von `ProfileSwitchConfirmService`
  (`switchSaveFailed`), es gibt keine zweite Snackbar.
- **Aktionen ohne Saldo-Block** (Start, Pause auf laufendem Eintrag, `clearEndTime`, `startNewSession`) bleiben optimistisch: Rohfehler
  wird weitergereicht, kein Rollback, keine Meldung (Offline-Start soll nicht anders reagieren). Ein `_ensureCurrentDay`-Abbruch bleibt still.
- **Der frühere zweite Saldo-Write in `_stopRunning`** (identischer absoluter Wert) ist entfallen; der Stop schreibt den Saldo einmal.
  Worst Case einer Aktion mit Kompensation: Autosave 30 + Eintrag 30 + Saldo 30 + Kompensation 30 s.
- **Grenzen:** Doppelfehler (Saldo plus Kompensation) lässt Daten und Anzeige auseinanderlaufen: bei laufendem Eintrag heilt der Autosave
  innerhalb von 30 s, bei geschlossenem Eintrag bleibt Eintrag neu/Saldo alt bis zur nächsten Aktion. Ein Eintrag-Write, der wirft, obwohl
  er serverseitig landete (mehrdeutiger Fehler), wird nicht kompensiert. Mehrgeräte-Konflikte bleiben.
- **Tests:** `dashboard.compensation.spec.ts` (C1-C12), `dashboard.spec.ts` (S1-S5), `core/i18n-dashboard-save.spec.ts`.

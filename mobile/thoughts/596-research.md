# #596 – Mobile: App braucht beim Start lange, bis die Daten geladen sind

**Teil 1: Messung.** Dieser Schritt baut nur Messpunkte ein und beschreibt den Startpfad. Es wird noch nichts umgebaut;
die Kandidaten unten werden erst nach der Messung auf dem Gerät ausgewählt.

Zeilenangaben beziehen sich auf den Stand des Branches `perf/596-startzeit-messen` (inkl. Messpunkte).

## 1. Messpunkte (was eingebaut ist)

| Wo | Was |
|---|---|
| `lib/core/utils/startup_timer.dart` | `StartupTimer` (Stopwatch, Uhr und Ausgabe injizierbar), `StartupTimer.instance` für den App-Prozess; `startupPathPattern`; `StartupTimingClient` (HTTP-Wrapper) |
| `lib/main.dart:62-65` | `StartupTimer.instance..start()` als erste Anweisung von `main()` |
| `lib/main.dart:65-262` | Spannen je Schritt vor `runApp`: `binding`, `edge_to_edge`, `prefs`, `lock_load` (läuft parallel), `tz_data`, `tz_apply`, `date_format`, `firebase`, Marke `crashlytics`, `rc_log_level`, `rc_configure`, `app_check`, `notif_init`, `launch_action`, `shortcut_init`, `shortcut_set`, `notif_permission`, `lock_wait`, `reminder_schedule` (nur bei aktiven Erinnerungen) |
| `lib/main.dart:267-288` | `run_app` (Spanne), Marken `first_frame` (Post-Frame-Callback) und `first_raster` (`waitUntilFirstFrameRasterized`); Sicherheitsnetz: nach 60 s `finish('timeout')` |
| `lib/main.dart` (`_MyAppState.initState`) | `listenManual(authStateProvider, fireImmediately: true)` nur in der Startphase: Marke `auth_signed_in` bzw. `auth_guest` beim ersten Auth-Wert, danach wird der Listener geschlossen (keine Nutzer-ID) |
| `lib/data/repositories/auth_repository_impl.dart:27-41` | Spannen `rc_login` / `rc_logout`: der erste Auth-Wert wartet auf diesen RevenueCat-Aufruf |
| `lib/presentation/view_models/dashboard_view_model.dart:225-368` | Marken je Ladelauf `<tag>_start`, `_entry`, `_overtime`, `_last_update`, `_data` bzw. `_failed`. `tag` = `dash_preauth`, solange der erste Auth-Wert noch fehlt (Lauf mit lokalen Repositories), sonst `dash`. Der erste `dash`-Lauf mit Daten (oder Fehlerhinweis) gibt die Zusammenfassung aus (`dashboard` bzw. `dashboard_failed`) |
| `lib/data/datasources/remote/api_client.dart:53-70` | Spanne `token <op>` um `user.getIdToken()` (`op` = fester Methodenname wie `getOvertime`) |
| `lib/core/providers/providers.dart:97-103` | `httpClientProvider` liefert `StartupTimingClient(http.Client())`: Spanne `http <METHODE> <pfad-muster>` bis zu den Antwort-Headern, z. B. `http GET /work-entries/{n}/{n}/{n}`. Kein Host, keine Query (`profileId`), Zahlen → `{n}`, andere variable Segmente → `{x}` |

Eigenschaften:

- **Eine Zeile pro Prozess**, über `logger.i` (im Release-Build aktiv: `ProductionFilter`, Ausgabe über `print` → Logcat-Tag
  `flutter`). Danach ist der Timer inaktiv; alle Aufrufe sind No-ops. Spannen, die erst nach der Zusammenfassung enden,
  werden verworfen; ihre Anzahl steht als `open=<n>` am Ende.
- **Kein Verhalten geändert:** `measure` reicht Ergebnis und Fehler durch; der HTTP-Wrapper delegiert `send`/`close`.
  Ohne `start()` (Tests, Hintergrund-Isolate der Timer-Aktionen `runHeadlessTimerAction`) ist alles inaktiv.
- **Keine Nutzerdaten:** feste Namen, Pfad-Muster ohne Query und Host, Auth nur als angemeldet/Gast.
- **Sentry / Firebase Performance:** im Mobile-Code nicht vorhanden (`pubspec.yaml`), daher keine Trace „app_start“
  (keine neue Abhängigkeit).

Format: `[Startup] <grund> total=<ms>ms; <eintrag>, <eintrag>, …[; open=<n>]`; `name@ms` = Marke (ms seit Start von
`main()`), `name=dauer@ende` = Spanne. Reihenfolge = Zeitpunkt der Erfassung (Ende der Spanne).

**Beispiel** (erfundene Zahlen, angemeldet, nur zur Veranschaulichung):

```
[Startup] dashboard total=2310ms; binding=4@4, edge_to_edge=6@10, prefs=21@31, tz_data=96@127, tz_apply=9@136,
date_format=7@143, firebase=188@331, crashlytics@332, rc_log_level=3@335, rc_configure=142@477, app_check=61@538,
notif_init=38@576, launch_action=5@581, shortcut_init=12@593, shortcut_set=18@611, notif_permission=9@620,
lock_load=601@602, lock_wait=0@620, reminder_schedule=164@784, run_app=41@825, dash_preauth_start@846,
dash_preauth_entry@851, dash_preauth_overtime@853, dash_preauth_last_update@854, dash_preauth_data@855,
first_frame@902, first_raster@960, token getSettings=318@1150, rc_login=455@1290, auth_signed_in@1291,
dash_start@1294, token getWorkEntry=2@1296, http GET /settings=210@1360, http GET /work-entries/{n}/{n}/{n}=640@1936,
dash_entry@1937, http GET /overtime=180@2118, dash_overtime@2119, http GET /overtime=187@2307, dash_last_update@2308,
dash_data@2310; open=3
```

(In Logcat steht das in einer Zeile; hier nur zur Lesbarkeit umbrochen. `logger` rahmt die Zeile mit `│ 💡` ein.)

## 2. Startpfad (statische Analyse)

### 2.1 Vor `runApp` (alles nacheinander, jeder Schritt mit `await`)

| # | Schritt | Datei:Zeile | Art | Bemerkung |
|---|---|---|---|---|
| 1 | `WidgetsFlutterBinding.ensureInitialized` | `main.dart:65` | lokal | |
| 2 | `enableEdgeToEdge` | `main.dart:68` | Plattformkanal | |
| 3 | `SharedPreferences.getInstance` | `main.dart:72` | Datei/Kanal | nötig für fast alles danach |
| 4 | `AppLockStore.load` | `main.dart:79-80` | sicherer Speicher, **parallel**, erst Schritt 16 wartet | Zeitlimit 8 s; beim ersten Start nach Update Migration |
| 5 | `tz_data.initializeTimeZones` | `main.dart:83` | **synchron**, CPU | parst die komplette IANA-Datenbank |
| 6 | `applyTimezone` | `main.dart:84-85` | Plattformkanal (`flutter_timezone`) | |
| 7 | `initializeDateFormatting` de + en | `main.dart:90-93` | lokal | |
| 8 | `Firebase.initializeApp` | `main.dart:97-102` | nativ | Voraussetzung für 9, 11, Auth, Firestore |
| 9 | Crashlytics-Handler | `main.dart:106-113` | lokal | |
| 10 | `Purchases.setLogLevel(debug)` + `Purchases.configure` | `main.dart:120-141` | nativ (SDK-Start) | Log-Level `debug` auch im Release |
| 11 | `AppBootstrap.ensureInitializedForEnv` (App Check `activate` + `setTokenAutoRefreshEnabled`) | `main.dart:152-158`, `app_check_initializer.dart` | nativ, bei Fehler zweiter Versuch | |
| 12 | `NotificationService.initialize` | `main.dart:194-204` | Plattformkanal | registriert den Hintergrund-Handler (#485) |
| 13 | `launchTimerAction` | `main.dart:208-210` | Plattformkanal | Kaltstart über Notification-Button |
| 14 | `ShortcutService.initialize` / `setShortcuts` | `main.dart:215-222` | Plattformkanal | Kaltstart-Shortcut/Assistant kommt direkt nach `initialize` |
| 15 | `requestPermissions` | `main.dart:225-226` | **Systemdialog** (Android 13+) | wartet, bis der Nutzer antwortet, solange die Berechtigung nicht entschieden ist |
| 16 | `await lockStoreFuture` | `main.dart:229` | wartet auf 4 | |
| 17 | `scheduleDailyReminder` (nur wenn Erinnerungen an) | `main.dart:233-262`, `notification_service.dart:147-180` | `cancelAll` + bis zu 7 × `zonedSchedule`, **nacheinander** | bei jedem Start neu geplant |
| 18 | `runApp` | `main.dart:267-280` | | |

Bis Schritt 18 zeigt Android nur den Splash; jeder Schritt davor verzögert das erste Bild.

### 2.2 Nach `runApp` bis „Dashboard zeigt Daten“

1. `MyApp.build` watcht `settingsViewModelProvider` (`main.dart` `build`), `widgetSyncProvider`, `timerActionViewModelProvider`,
   `assistantQueryViewModelProvider`. `HomeScreen` baut nur den gewählten Tab (`home_screen.dart:56`), also Dashboard;
   Berichte, Trend, Jahres-Tab, Urlaubskarte (nur Einstellungen) laden **nicht** beim Start.
2. **Auth-Stream:** `authStateProvider` (`providers.dart:373`) → `AuthRepositoryImpl.authStateChanges`
   (`auth_repository_impl.dart:22-55`) ist ein `asyncMap`, das **vor** jedem Auth-Wert `Purchases.logIn(uid)` bzw.
   `Purchases.logOut()` abwartet. Erst danach kennt die App den Nutzer.
3. **Vorlauf ohne Auth:** `workRepositoryProvider`/`overtimeRepositoryProvider` (`providers.dart:186-189`, `252-255`) nehmen,
   solange `authState` lädt, `userId = null` → lokale Repositories. `DashboardViewModel.build` (`dashboard_view_model.dart:111`,
   `135`) startet sofort `_init` und lädt den **lokalen** Tag (Gast-Daten bzw. leer). Gleiches gilt für
   `OpenEntryViewModel` (`open_entry_view_model.dart:110-142`) und `SettingsViewModel` (`settings_view_model.dart:178`).
   Kommt der Auth-Wert, bauen alle drei neu und laden erneut (jetzt über die API). Messbar über `dash_preauth_*` vs. `dash_*`.
4. **Dashboard-Ladelauf** (`dashboard_view_model.dart:225-346`), strikt nacheinander:
   `GET /work-entries/{y}/{m}/{d}` → `GET /overtime` (`ensureOvertimeLoaded`) → **noch einmal** `GET /overtime`
   (`ensureLastUpdateLoaded`; `api_data_source.dart:70-88` ruft für Saldo und `lastUpdated` jeweils `getOvertime`). Drei
   Roundtrips hintereinander, jedes Mal vorher `getIdToken()` (gecacht, außer beim ersten Mal nach > 1 h).
5. **Parallel zum Dashboard** (gleiche Verbindung zum Backend, gleiche Token-Abfrage):
   - `settingsRepositoryProvider` (`providers.dart:162-181`): nutzt `currentUser` **synchron** (ist also sofort
     „angemeldet“) und startet `syncFromFirestore` → `GET /settings`. Ändert sich etwas, `settingsSyncTick` → `SettingsViewModel._init`
     erneut.
   - `SettingsViewModel._init` (`settings_view_model.dart:204-205`): `GET /overtime` zweimal (Saldo, `lastUpdated`),
     je Lauf (Vorlauf lokal, nach Auth über API, nach Sync-Tick noch einmal).
   - `OpenEntryViewModel` → `GetOpenPastWorkEntries` (`get_open_past_work_entries.dart:34-37`): aktueller und Vormonat
     **nacheinander**, je `GET /work-entries/{y}/{m}`.
   - `WorkProfileSwitcher` (`work_profile_switcher.dart:23-27`) → `workProfilesProvider` (`providers.dart:316`) →
     Firestore-Abfrage der Profile (`firestore_datasource.dart:503`, erster Firestore-Zugriff mit App-Check-Token).
   - `isPremiumProvider` → `customerInfoProvider` (`subscription_provider.dart:17-50`): `Purchases.getCustomerInfo()` und
     danach bei jedem Start ein Firestore-Schreibzugriff `isPremium`.
   - `HomeScreen` Post-Frame: Versionsprüfung `checkForRequiredUpdate` (`home_screen.dart:28`, `version_service.dart:23`),
     Firestore-Lesezugriff `app_config/version`.
6. **Sprache/24-h-Format hängen am Netz:** `MyApp.build` liest Locale und `use24HourFormat` aus
   `settingsViewModelProvider.value` (Fallback `de`/`true`). Der VM-State bleibt `loading`, bis beide `/overtime`-Aufrufe
   durch sind. Englische Nutzer sehen bis dahin Deutsch, danach baut die ganze App neu (Sprache wechselt sichtbar).

### 2.3 Doppelte bzw. unnötige Ladevorgänge beim Start (angemeldet)

| Aufruf | Anzahl beim Kaltstart (ohne Profilwechsel) | Quelle |
|---|---|---|
| `GET /overtime` | 2 (Dashboard) + 2 (Einstellungen) + ggf. 2 (Sync-Tick) | `dashboard_view_model.dart:247-250`, `settings_view_model.dart:204-205` |
| `GET /settings` | 1, bei aktivem Zusatzprofil evtl. 2 (Neuaufbau über `activeWorkProfileIdProvider`, am Gerät zu prüfen) | `providers.dart:175` |
| `GET /work-entries/{y}/{m}` | 2 (offene Einträge, nacheinander) | `get_open_past_work_entries.dart:34-37` |
| lokaler Vorlauf | Dashboard, offene Einträge, Einstellungen je einmal mit lokalem Repo, danach verworfen | Abschnitt 2.2, Punkt 3 |
| Firestore | Profile lesen, `isPremium` schreiben, Version lesen | Abschnitt 2.2, Punkt 5 |

## 3. Kandidaten (noch nicht umgesetzt)

Gewinn: geschätzt, wird mit der Messung belegt. Risiko: was bei einer Änderung kaputtgehen könnte (Timer-Aktionen von
außen, Assistant, App-Sperre, Benachrichtigungen, Premium).

| # | Kandidat | Gewinn | Risiko | Begründung |
|---|---|---|---|---|
| K1 | **Auth-Wert nicht auf `Purchases.logIn` warten** (`auth_repository_impl.dart:22-55`): Login bei RevenueCat ohne `await` bzw. in einem eigenen Listener | **hoch** (ein Netz-Roundtrip zu RevenueCat vor dem ersten Datenaufruf; Messung `rc_login`) | mittel | Premium-Abgleich (`customerInfo` → Firestore `isPremium`) muss weiter dem richtigen Nutzer zugeordnet werden; Reihenfolge Login → `getCustomerInfo` prüfen. `TimerActionViewModel`/`AssistantQueryViewModel` warten auf den ersten Auth-Wert und würden ebenfalls früher laufen (gewünscht). Bekannte Grenze „Premium kurz `false`“ bleibt |
| K2 | **Dashboard-Ladelauf: weniger und parallele Roundtrips** (`dashboard_view_model.dart:240-252`, `api_data_source.dart:70-88`): Saldo und `lastUpdated` aus **einem** `GET /overtime`; Eintrag und Saldo parallel | **hoch** (3 Roundtrips → 1; Messung `dash_entry`→`dash_last_update`) | niedrig–mittel | Offline-Verhalten (#573: gemerkter Saldo, `overtimeFreshness`), Stale-Prüfungen (`_initGen`) und die Basisrechnung (`lastUpdated == heute`, #538) müssen gleich bleiben. Repository-Interface ggf. in allen Varianten (Hybrid, Firebase, Local, `ApiDataSource`) |
| K3 | **Systemdialog und Erinnerungs-Planung nach dem ersten Bild** (`main.dart:225`, `main.dart:233-262`) | **hoch beim ersten Start / unentschiedener Berechtigung**, sonst mittel (`notif_permission`, `reminder_schedule`) | mittel | `initialize` und `launchTimerAction` bleiben vor `runApp` (Kaltstart über Notification-Button, Hintergrund-Handler #485). `headlessActions` braucht den Sperrzustand (liegt vor). Dialog darf nicht hinter der App-Sperre verschwinden bzw. sie nicht stören; Erinnerungen werden bei jedem Start neu geplant, ein kurzer Verzug ist unkritisch |
| K4 | **Kein lokaler Vorlauf vor dem ersten Auth-Wert** (Dashboard, offene Einträge, Einstellungen; `providers.dart:186-189`, `252-255`): Repositories erst nach dem ersten Auth-Wert bzw. Startwert aus `currentUser` (wie `settingsRepositoryProvider`) | mittel (spart CPU/Neuaufbau, vor allem verhindert es das kurze Anzeigen lokaler bzw. leerer Daten) | mittel | Gast-Modus muss unverändert laufen; Auth-Wechsel (#388, #522) und Profilwechsel dürfen nicht falsch zugeordnet werden (Daten eines Angemeldeten nie lokal speichern, vgl. `runHeadlessTimerAction`). Schreibaktionen in der Ladelücke (#413) |
| K5 | **Einstellungen beim Start entlasten** (`settings_view_model.dart:204-205`, `main.dart` `build`): Saldo nicht doppelt laden bzw. Locale/24 h nicht an den Saldo-Ladevorgang hängen (lokale Werte sofort, Saldo nachladen) | mittel (zwei Roundtrips weniger parallel zum Dashboard; kein sichtbarer Sprachwechsel, kein App-weiter Neuaufbau) | niedrig | Offline-Zustand der Einstellungen (#573) und Sync-Tick (#279) beibehalten |
| K6 | Firebase-ID-Token früh vorab holen (`currentUser?.getIdToken()` ohne `await` direkt nach `Firebase.initializeApp`) | mittel, nur wenn `token …` beim ersten Aufruf groß ist (Token älter als 1 h → Refresh übers Netz) | niedrig | ändert nichts an der Logik; Fehler müssen still bleiben |
| K7 | Initialisierung vor `runApp` parallelisieren: `tz_data`/`date_format` neben `firebase`; App Check, RevenueCat-Konfiguration, Notification-/Shortcut-Init als gemeinsame `Future.wait` | niedrig–mittel (Summe der nativen Aufrufe) | mittel | Reihenfolge: `revenueCatConfigured` muss vor den Providern stehen (#515-Klasse), App Check vor dem ersten Firestore-Zugriff, Briefkasten vor `ShortcutService.initialize` (Kaltstart-Shortcut, Assistant) |
| K8 | `tz_data.initializeTimeZones` (synchron, ganze Datenbank) kleiner oder später | niedrig–mittel (Messung `tz_data`) | mittel | Zeitzonen-Override (#221), Benachrichtigungen (`zonedSchedule`) und Zonen-Tests |
| K9 | Offene Einträge: beide Monate parallel (`get_open_past_work_entries.dart:34-37`) oder nach dem Dashboard | niedrig (nicht auf dem kritischen Pfad, entlastet aber das Backend in der Startphase) | niedrig | Fehlerbehandlung je Monat (#506) bleibt |
| K10 | `Purchases.setLogLevel(LogLevel.debug)` nur im Debug | niedrig | niedrig | nur Log-Ausgabe |
| K11 | Firestore beim Start (Profile, `isPremium`-Schreiben bei jedem Start, Versionsprüfung) später bzw. seltener | niedrig (nicht auf dem kritischen Pfad) | niedrig–mittel | Premium-Gate, Profilwechsler, Pflicht-Update-Dialog |
| K12 | Backend-Kaltstart / Latenz (`http …` deutlich größer als `token …`) | offen | – | Backend läuft als Docker-Image (`deploy-api.yml`); bei großen `http`-Zeiten serverseitig weiter messen (eigenes Issue) |

**Top 5 nach erwartetem Gewinn/Risiko:** K1, K2, K3, K5, K4. K1 und K2 liegen direkt auf dem kritischen Pfad
„Kaltstart angemeldet → Daten“, K3 auf dem Pfad zum ersten Bild.

## 4. Anleitung für den Gerätetest

### Build

Paketname: `app.work_time_manager` (`android/app/build.gradle:48`, `applicationId`; Activity `app.work_time_manager.MainActivity`).

Messwerte nur aus einem **Release- oder Profile-Build** (Debug-Builds sind JIT und um ein Vielfaches langsamer).

- **Release über Play (empfohlen, realistisch):** Build dieses Branches in den internen Test-Track laden und installieren.
  Play Integrity (App Check) funktioniert nur so.
- **Lokal (Profile-Build):** aus `mobile/`
  ```bash
  flutter run --profile \
    --dart-define=API_URL=https://api.work-time-manager.app \
    --dart-define=RC_ANDROID_KEY=<key> \
    --dart-define=RECAPTCHA_SITE_KEY=<key>
  ```
  Danach `flutter run` beenden (`q`), die App bleibt installiert. Hinweis: ohne Play-Installation fällt App Check auf
  den Debug-Provider zurück (Logzeile `[AppCheck] Play Integrity Aktivierung fehlgeschlagen`); Firestore-Zugriffe
  (Profile, Version) können dann abgelehnt werden. Die API-Aufrufe sind davon nicht betroffen.

### Messung je Lauf

```bash
adb shell am force-stop app.work_time_manager      # Kaltstart erzwingen
adb logcat -c                                        # Log leeren
adb shell am start -W -n app.work_time_manager/.MainActivity   # startet und misst die Activity (TotalTime)
adb logcat -d -v raw -s flutter | grep '\[Startup\]'
```

- `am start -W` gibt `TotalTime` aus (bis zum ersten Frame aus Android-Sicht); das gehört mit in die Tabelle.
- Steht `timeout` statt `dashboard` in der Zeile, hat das Dashboard innerhalb von 60 s keine Daten gezeigt.
- Zwischen zwei Läufen 10 s warten; das Gerät nicht im Energiesparmodus; WLAN gleich lassen.

### Fälle (je Fall **dreimal**)

| Fall | Vorbereitung |
|---|---|
| A angemeldet, online, ohne App-Sperre | Normalfall |
| B angemeldet, online, mit App-Sperre | Sperre in den Einstellungen aktivieren; Lauf nicht entsperren (die Daten laden unter der Sperre; die Zeile kommt trotzdem) |
| C angemeldet, offline | Flugmodus an, dann Kaltstart. Erwartet: `dashboard_failed` |
| D Gast, online | abgemeldet |
| E angemeldet, online, Erinnerungen an | Einstellungen → Erinnerungen aktivieren (misst `reminder_schedule`) |
| F angemeldet, erster Start nach > 1 h Pause | App eine Stunde nicht öffnen (Token-Refresh, `token …` beim ersten Aufruf) |

### Tabelle zum Ausfüllen

Werte in ms aus der Zeile (`@`-Wert = Zeitpunkt, `=`-Wert = Dauer). Leere Zellen bei nicht vorkommenden Einträgen.

| Fall/Lauf | `am start` TotalTime | `run_app` @ | `first_frame` @ | `firebase` = | `rc_configure` = | `app_check` = | `notif_permission` = | `reminder_schedule` = | `tz_data` = | `rc_login` = | `auth_*` @ | `dash_start` @ | erster `token …` = | `http GET /work-entries/…` = | `http GET /overtime` = (1./2.) | `dash_data` @ | total | open |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| A1 | | | | | | | | | | | | | | | | | | |
| A2 | | | | | | | | | | | | | | | | | | |
| A3 | | | | | | | | | | | | | | | | | | |
| B1 | | | | | | | | | | | | | | | | | | |
| B2 | | | | | | | | | | | | | | | | | | |
| B3 | | | | | | | | | | | | | | | | | | |
| C1 | | | | | | | | | | | | | | | | | | |
| C2 | | | | | | | | | | | | | | | | | | |
| C3 | | | | | | | | | | | | | | | | | | |
| D1 | | | | | | | | | | | | | | | | | | |
| D2 | | | | | | | | | | | | | | | | | | |
| D3 | | | | | | | | | | | | | | | | | | |
| E1 | | | | | | | | | | | | | | | | | | |
| E2 | | | | | | | | | | | | | | | | | | |
| E3 | | | | | | | | | | | | | | | | | | |
| F1 | | | | | | | | | | | | | | | | | | |

Am einfachsten: die vollständigen `[Startup]`-Zeilen je Lauf ins Issue kopieren, die Auswertung macht der nächste Schritt.

### Worauf achten

- Großer Abstand `run_app` → `auth_*`, `rc_login` groß: K1.
- `dash_preauth_*` vorhanden: K4 (lokaler Vorlauf).
- Abstand `dash_start` → `dash_data` ≈ Summe dreier `http`-Zeiten: K2.
- `http …` groß, `token …` klein: Backend-Latenz/-Kaltstart (K12). `token …` groß beim ersten Aufruf: K6.
- `notif_permission` groß: K3 (Dialog). `first_frame` spät, obwohl `run_app` früh: Aufbau des ersten Bildes.

## 5. Offene Fragen

- Ruft `Purchases.logIn` bei gleichbleibendem Nutzer jedes Mal das Netz? (Messung `rc_login` beantwortet es.)
- Löst der Neuaufbau von `activeWorkProfileIdProvider` beim ersten Auth-Wert einen zweiten `GET /settings` aus, wenn ein
  Zusatzprofil aktiv ist? (in der Zeile als zweites `http GET /settings` sichtbar)

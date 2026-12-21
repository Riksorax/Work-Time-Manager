# Arbeitsablauf: vom Issue bis zum Deployment

Dieses Dokument beschreibt den Weg einer Änderung durch das Monorepo.
Architektur und Code-Regeln stehen in `CLAUDE.md` (Root) sowie in `mobile/CLAUDE.md`,
`web/CLAUDE.md` und `server/CLAUDE.md`.

## Überblick

```
Issue ──► Branch von develop ──► PR gegen develop (Squash) ──► release/v<Version>-<Charakter>
      ──► PR gegen main (Merge-Commit) ──► Deploy (Play Store, API, Web) ──► main zurück nach develop
```

| Branch | Zweck | Ziel des PR | Merge |
|---|---|---|---|
| `develop` | Integrationsbranch, immer lauffähig | – | – |
| `feature/<issue>-<kurz>` | neue Funktion | `develop` | Squash |
| `fix/<issue>-<kurz>` | Fehlerbehebung | `develop` | Squash |
| `claude/<…>` | von Claude-Code-Cloud-Sessions vorgegeben | `develop` | Squash |
| `release/v<Version>-<Charakter>` | Release-Vorbereitung | `main` | Merge-Commit (kein Squash) |
| `main` | Produktionsstand, jeder Push deployt | – | – |

Nach dem Merge wird der Branch gelöscht (GitHub-Button „Delete branch“ bzw.
`git push origin --delete <branch>`).

## 1. Issue

Neue Arbeit beginnt mit einem Issue (Vorlagen unter `.github/ISSUE_TEMPLATE/`).
Wichtig für die Umsetzung sind:

- betroffene Plattformen (Mobile, Web, Backend)
- Premium ja/nein
- Akzeptanzkriterien

Mit Claude Code: `/issue <nr>` liest das Issue, legt den Branch an und wählt den
passenden Workflow.

## 2. Umsetzung

| Plattform | Workflow |
|---|---|
| Mobile | `/analysieren` → `/planen` → `/umsetzen` → `/validieren` → `/reviewen` (jeweils `<nr> flutter`) |
| Web (Flutter-Port) | `/analysieren` → `/entwerfen` → `/planen` → `/umsetzen` → `/reviewen` (jeweils `<nr> angular`) |
| Backend | `/umsetzen <nr> dotnet` |
| mehrere | Cross-Platform-Coordinator (`.claude/agents/cross-platform-coordinator.md`): Backend zuerst, dann Web, dann Mobile, ein PR pro Plattform |

Lokale Checks entsprechen der CI (`.github/workflows/ci.yml`):

```bash
# mobile/
flutter analyze --no-fatal-infos && dart run custom_lint && flutter test
# web/
npm test -- --watch=false && npm run build -- --configuration production
# server/
dotnet build WorkTimeManager.slnx -c Release && dotnet test WorkTimeManager.slnx -c Release
```

In Claude-Code-Cloud-Sessions installiert `.claude/hooks/session-start.sh` Flutter,
.NET und die npm-Pakete automatisch.

## 3. Commits

Format (Conventional Commits, Titel auf Deutsch, Issue-Nummer am Ende):

```
<typ>(<scope>): <Kurzbeschreibung> (#<issue>)

<Was war das Problem, warum diese Lösung, was ändert sich.>

Schließt #<issue>.
Closes #<issue>
```

Die letzte Zeile ist Pflicht, nicht nur Wiederholung: GitHub erkennt für das automatische
Schließen beim Merge ausschließlich englische Schlüsselwörter (`Closes`/`Fixes`/`Resolves` +
`#<Nummer>`) — `Schließt #<issue>` allein bleibt wirkungslos.

| Typ | Verwendung |
|---|---|
| `feat` | neue Funktion |
| `fix` | Fehlerbehebung |
| `refactor` | Umbau ohne Verhaltensänderung |
| `test` | nur Tests |
| `docs` | Dokumentation, Versionshinweise |
| `chore` | Build, Abhängigkeiten, Release-Bump |

Scope:

| Änderung | Scope | Beispiel |
|---|---|---|
| betrifft genau eine Plattform | `mobile`, `web`, `api` | `fix(mobile): … (#267)` |
| betrifft mehrere Plattformen | Feature-Bereich: `reports`, `settings`, `dashboard`, `overtime`, `notifications`, `auth`, `profiles` | `feat(reports): Wochen-Reflexion (#137)` |
| Technik ohne App-Code | `ci`, `infra`, `deps`, `release`, `claude` | `fix(ci): …` |

Keine verschachtelten Scopes wie `web/reports`.

## 4. Pull Request

- Ziel ist `develop` (Ausnahme: Release-Branches → `main`).
- Beschreibung nach `.github/pull_request_template.md`.
- CI muss grün sein: Flutter, Angular und .NET laufen bei jedem PR.
- Rote Tests werden behoben, nicht übersprungen.
- Gemergt wird per **Squash**, der PR-Titel wird zum Commit-Titel.

## 5. Release

Mit Claude Code: `/release <Version> <Charakter>`.

1. **Vorbereiten:** Den geschlossenen Test-Track in der Google Play Console anlegen und mit
   Testern verknüpfen. Die API kann keine Tracks anlegen. Bis 1.5.x heißt er
   `<Version> <Charakter>`, ab 1.6 `<Major>.<Minor> <Charakter>` (z. B. `1.6 Saix`) und wird
   nur beim ersten Release der Linie angelegt.
2. **Branch:** `release/v<Version>-<Charakter>` von `develop` abzweigen und pushen,
   z. B. `release/v1.4.3-Axel` oder `release/v1.5.0-Micky-Maus`. Der Charakter muss in
   `RELEASE_NAMES.md` unter „Noch frei“ stehen. Ab 1.6 trägt eine ganze Minor-Linie denselben
   Charakter (`release/v1.6.0-Saix`, später `release/v1.6.1-Saix`).
3. **Automatischer Bump:** `version-bump.yml` setzt die Version in `mobile/pubspec.yaml`
   und trägt den Charakter in `RELEASE_NAMES.md` ein. Danach `git pull`.
4. **Versionshinweise:** `mobile/whatsnew/whatsnew-de-DE` überschreiben, höchstens 500 Zeichen,
   Commit `docs(release): Versionshinweise für <Version> (<Charakter>)`.
5. **PR** `release/v…` → `main` mit Titel `Release <Version> (<Charakter>)`, als
   **Merge-Commit** (nicht Squash, sonst trennt sich die Historie von `main` und `develop`).
6. **Deploy** startet automatisch (siehe unten).
7. **GitHub Release:** `github-release.yml` läuft beim Push auf `main` und legt Tag `<Version>`
   (ohne `v`, wie `1.1.0`) und das Release `Release <Version> (<Charakter>)` an. Die
   Beschreibung ist `mobile/whatsnew/whatsnew-de-DE` plus Link auf den Release-PR. Der Workflow
   ist idempotent; nachträglich oder bei einem Fehler: Actions → „GitHub Release“ →
   *Run workflow* (`version` und optional `target` = Commit auf `main`).
8. **Zurückmergen:** `main` nach `develop` mergen,
   Commit `Merge branch 'main' into develop (Version <Version> zurückmergen)`.
9. Release-Branch löschen.

**Versionsregel ab 1.6:** `x.y.0` bringt neue Funktionen, jede Patch-Version (`x.y.1`, `x.y.2`, ...)
enthält nur Bugfixes. Treten nach einem Release Fehler auf, steigt die Version auf `x.y.1`; ein
späterer Hotfix erhöht ebenso die Patch-Version. Der Charakter bleibt der der Linie (siehe
`RELEASE_NAMES.md`), neue Funktionen warten auf die nächste Minor-Version.

**Hotfix / Bugfix-Release:** Läuft genauso, nur zweigt der Release-Branch von `main` statt von
`develop` ab, wenn auf `develop` schon Funktionen für die nächste Minor-Version liegen, damit
sie nicht versehentlich mitgehen. Patch-Version, ab 1.6 mit dem Charakter der Linie (davor ein
neuer Charakter). Danach wie gewohnt zurückmergen.

## 6. Deployment

Jeder Push auf `main` startet:

| Workflow | Ergebnis | Prüfung danach |
|---|---|---|
| `flutter-production.yml` | Android-AAB im geschlossenen Test-Track (`<Version> <Charakter>`, ab 1.6 `<Major>.<Minor> <Charakter>`) | Play Console |
| `deploy-api.yml` | Image `riksorax/work-time-manager-api`, Deploy auf Hetzner | Smoke-Test `https://api.work-time-manager.app/health` |
| `deploy-angular.yml` | Image `riksorax/work-time-manager-web`, Deploy auf Hetzner | Smoke-Test `https://work-time-manager.app/` |
| `github-release.yml` | Tag `<Version>` und GitHub Release | Tab „Releases“ im Repo |

Die Smoke-Tests laufen als letzter Schritt der Deploy-Workflows. Schlagen sie fehl,
ist der Workflow rot. Dauerhafte Überwachung übernimmt Uptime-Kuma unter
`https://status.work-time-manager.app`.

Ein manueller Start per `workflow_dispatch` auf einem anderen Branch als `main` baut und
pusht nur das Image. Auf `main` gestartet, deployt er auch.

**Play Console (Store-Texte):** Der Service-Account `github-actions-uploader@worktime-56c7a.iam.gserviceaccount.com`
braucht in der Play Console unter „Nutzer und Berechtigungen → App-Berechtigungen“ das Recht
„Präsenz im Play Store verwalten“. Fehlt es, scheitert „Sync Store Metadata“ in
`flutter-production.yml` mit 403 (der AAB-Upload ist davon unabhängig). Dasselbe Recht deckt
auch die Screenshots ab.

Der Job synchronisiert je Sprache aus `fastlane/metadata/android/<Sprache>/` Titel, Kurz- und
Langbeschreibung und, falls vorhanden, die Phone-Screenshots aus `images/phoneScreenshots/`
(Skript `.github/scripts/sync-store-metadata.mjs`, Tests im CI-Job „Store-Sync-Skript Test“):

- Liegen dort Bilder, ersetzt der Job im selben Edit alle Phone-Screenshots dieser Sprache, in der
  numerischen Reihenfolge des Dateinamens (`1.png`, `2.png`, …, `10.png`).
- Fehlt der Ordner oder ist er leer (versteckte Dateien wie `.gitkeep` zählen nicht), bleiben die
  Screenshots dieser Sprache im Store unverändert; es wird nichts gelöscht.
- Regeln (geprüft für alle Sprachen, bevor ein Edit angelegt wird): 2 bis 8 Bilder je Sprache,
  Dateiname `<Zahl>.png|.jpg|.jpeg`, nur PNG oder JPEG, höchstens 8 MB je Datei, jede Kante
  320–3840 px, die längere Kante höchstens doppelt so lang wie die kürzere. Verletzt ein Bild eine
  Regel, bricht der Job mit Datei und Regel ab und ändert nichts im Store.
- Scheitert ein Upload, wird der Edit nicht committet; der Store bleibt unverändert, der Job ist rot.

**Manuelle Schritte** (im Release-PR aufführen):

- **Firestore Security Rules** werden nicht automatisch deployt. Nach einer Änderung an
  `web/firestore.rules` aus `web/` ausführen:
  ```bash
  firebase deploy --only firestore:rules --project worktime-56c7a
  ```
- **Neue Secrets/Variablen** vor dem Merge in den GitHub-Einstellungen anlegen
  (Liste unten, „Secrets und Variablen“).
- **Gleitzeit-Saldo im Backend (#536), Umstellung über `server_config/overtime_ledger`:** Das
  Backend ist ohne dieses Dokument inaktiv (alles wie vor #536). Reihenfolge:
  1. API-Deploy (Push auf `main`) und die Rules (oben) deployen; die Rules sperren
     `overtime/ledger` für Client-Schreibzugriffe und `server_config` ganz.
  2. Erst **danach** in der Firebase-Konsole `server_config/overtime_ledger` anlegen: `enabled`
     (Boolean `true`), `testerUids` (Array von Strings, zunächst nur Tester), **kein** `activeFrom`.
  3. Rollout für alle (Januar): `activeFrom` als String `yyyy-MM-dd` (Tag des Play-Rollouts) setzen,
     kein Timestamp. Danach `app_config/version` auf `min_version: 1.10.0`, `force_update: true`.
  4. Not-Aus: `enabled: false` stoppt neue Umstellungen (wirkt nach höchstens 5 min, Cache im
     Backend); umgestellte Profile bleiben umgestellt. Rückweg für ein einzelnes Profil:
     `users/{uid}[/profiles/{id}]/overtime/ledger` löschen, dann gilt wieder der eingefrorene
     Saldo aus `overtime/balance`.
- **Cloud Functions** (`web/functions/`) werden ebenfalls nicht automatisch deployt. Nach einer
  Änderung aus `web/` ausführen:
  ```bash
  firebase deploy --only functions --project worktime-56c7a
  ```
  Details und benötigte Secrets: unten, „Crashlytics-/Uptime-Kuma-Brücke“.

### Details der Deploy-Workflows

**Web-Deployment Detail (`deploy-angular.yml`):**
- **Build**: Angular Production Build mit injizierten Firebase-Secrets
- **Docker**: Image `riksorax/work-time-manager-web` → Docker Hub (nur bei nicht-PR)
- **Deploy**: SSH auf Hetzner-Server, `docker compose up` (nur auf `main`), danach Smoke-Test gegen `https://work-time-manager.app/`

**API-Deployment Detail (`deploy-api.yml`):**
- **Build & Test**: `dotnet build`/`dotnet test` gegen `server/WorkTimeManager.slnx`
- **Docker**: Image `riksorax/work-time-manager-api` → Docker Hub (nur bei nicht-PR)
- **Deploy**: SSH auf Hetzner-Server, `docker compose up` (nur auf `main`), danach Smoke-Test gegen `https://api.work-time-manager.app/health` — Firebase-Projekt-ID und Service-Account-Credential werden als GitHub Secrets per SSH-Session-Env injiziert (`appleboy/ssh-action` `envs:`), es liegt **keine** `.env`-Datei auf dem Server

**Uptime-Monitoring (Hetzner, siehe #207):** [Uptime-Kuma](https://github.com/louislam/uptime-kuma) läuft als weiterer Service (`uptime-kuma`) in `server/docker-compose.yml`, self-hosted hinter Traefik unter `status.work-time-manager.app`. Sowohl `deploy-api.yml` als auch `deploy-angular.yml` stellen den Container per `docker compose up -d --no-deps uptime-kuma` sicher (idempotent, kein eigener CI-Build nötig — öffentliches Image). Monitore (welche URLs überwacht werden) werden einmalig über die Uptime-Kuma-Weboberfläche eingerichtet, dafür gibt es keine Env-Var-/Config-Datei-Konfiguration. Benötigt einen DNS-Eintrag für `status.work-time-manager.app` → Hetzner-Host (außerhalb dieses Repos). Alerting-Kanäle: siehe „Crashlytics-/Uptime-Kuma-Brücke“ unten (Webhook an die eigene Cloud Function) — E-Mail/Telegram/Discord bleiben zusätzlich möglich, sind aber nicht Teil dieses Repos.

**Crashlytics-/Uptime-Kuma-Brücke (Firebase Cloud Functions, siehe #322):** `web/functions/`
enthält drei Functions, die Fehler aus Quellen ohne native GitHub-Integration als Issue mit Label
`bug` anlegen (Sentry hat das bereits eingebaut, siehe oben) — dedupliziert über einen versteckten
Marker-Kommentar im Issue-Body, damit wiederholte Alarme keine Duplikate erzeugen:

- `onCrashlyticsFatal` / `onCrashlyticsNonFatal` — Cloud-Functions-v2-Trigger auf
  Firebase-Alerts, feuern bei einem neuen Crashlytics-Fehlertyp.
- `uptimeKumaWebhook` — HTTP-Endpunkt, den Uptime-Kuma als „Webhook“-Benachrichtigungskanal
  aufruft (Uptime-Kuma-Oberfläche → Settings → Notifications → Webhook, URL der Function +
  `?secret=<UPTIME_KUMA_SECRET>` als Query-Parameter).

**Einrichten (einmalig, aus `web/`):**
```bash
firebase functions:secrets:set GITHUB_TOKEN --project worktime-56c7a
firebase functions:secrets:set UPTIME_KUMA_SECRET --project worktime-56c7a
firebase deploy --only functions --project worktime-56c7a
```
- `GITHUB_TOKEN`: fein granuliertes Personal Access Token nur mit `issues:write` auf dieses Repo.
- `UPTIME_KUMA_SECRET`: selbst gewählter Wert, identisch in der Uptime-Kuma-Webhook-URL (siehe oben)
  und im Secret hinterlegen.

**Konto-Löschung (Cloud Function `onUserDeleted`, siehe #511):** Löscht ein Nutzer sein Konto
(Mobile oder Web), entfernt `onUserDeleted` alle Firestore-Daten unter `users/{uid}` rekursiv
(Arbeitseinträge, Gleitzeit, Einstellungen, Wochen-Reflexionen, zusätzliche Profile). Die Clients
können das nicht selbst: Nach dem Löschen des Auth-Users ist niemand mehr angemeldet, die Security
Rules lehnen jeden Zugriff ab. Der Trigger hängt am Löschen des Auth-Users (1. Generation, den
Auth-Trigger gibt es in der 2. nicht), wirkt also für jede App-Version und auch beim Löschen in
der Firebase-Konsole. Er braucht kein Secret; aktiv wird er erst mit
`firebase deploy --only functions --project worktime-56c7a` (aus `web/`). Bei einem Fehler
wiederholt Cloud Functions den Aufruf, das Löschen ist idempotent.

**Altlasten bereinigen (einmalig):** Bis 1.8.0 blieben die Daten gelöschter Konten liegen. Das
Skript listet `users/{uid}`-Dokumente ohne Auth-User auf und löscht sie nur mit `--delete`:
```bash
cd web/functions && npm ci --legacy-peer-deps && npm run build
export GOOGLE_APPLICATION_CREDENTIALS=<pfad-zum-service-account.json>
export GOOGLE_CLOUD_PROJECT=worktime-56c7a
node lib/tools/cleanupOrphanedUsers.js            # Probelauf, verändert nichts
node lib/tools/cleanupOrphanedUsers.js --delete   # löscht die aufgelisteten Daten
```
Der Service-Account braucht Lesezugriff auf Firebase Authentication und Schreibzugriff auf
Firestore. Erst den Probelauf prüfen: Das Löschen lässt sich nicht rückgängig machen. Hat kein
einziges Dokument einen Auth-User, bricht das Skript ab (falsches Projekt oder falsche Zugangsdaten).

Beide Secrets liegen im Firebase Secret Manager (`firebase functions:secrets:set`), **nicht** als
GitHub-Repository-Secret — die Functions laufen außerhalb von GitHub Actions.

### Secrets und Variablen

**Required Secrets (Web):** `FIREBASE_API_KEY`, `FIREBASE_AUTH_DOMAIN`, `FIREBASE_PROJECT_ID`, `FIREBASE_STORAGE_BUCKET`, `FIREBASE_MESSAGING_SENDER_ID`, `FIREBASE_APP_ID`, `FIREBASE_MEASUREMENT_ID`, `RC_WEB_KEY`, `DOCKERHUB_TOKEN`, `HETZNER_SSH_PRIVATE_KEY`

**Optionales Secret (Web):** `SENTRY_DSN_WEB` — Sentry-Fehler-Tracking (#207). Leer/nicht gesetzt = Sentry bleibt deaktiviert, kein Build-Fehler.

**Required Vars (Web):** `DOCKERHUB_USERNAME`, `HETZNER_HOST`, `HETZNER_USER`

**Required Secrets (API, zusätzlich):** `FIREBASE_PROJECT_ID` (geteilt mit Web), `FIREBASE_SERVICE_ACCOUNT_BASE64` (Base64-kodiertes Firebase-Service-Account-JSON für `worktime-56c7a`, Quelle: Firebase Console → Projekteinstellungen → Dienstkonten → "Neuen privaten Schlüssel generieren")

**Required Secrets (Flutter):** `RC_ANDROID_KEY`, `RC_IOS_KEY`, Android keystore secrets

**Optionales Secret (API):** `SENTRY_DSN_API` — Sentry-Fehler-Tracking für das Backend (analog
`SENTRY_DSN_WEB`). Leer/nicht gesetzt = Sentry bleibt deaktiviert, kein Build-/Start-Fehler
(`Program.cs` übergibt einen leeren String statt `null`, damit die SDK sich selbst abschaltet
statt beim Start eine Exception zu werfen). Wird zur Laufzeit über `docker-compose.yml`
(`Sentry__Dsn`) injiziert, nicht beim Build wie bei Web.

**Optionale Secrets (CI):** `N8N_WORK_TIME_MANAGER_REVIEW_WEBHOOK_URL` und
`N8N_WORK_TIME_MANAGER_REVIEW_SECRET` — Discord-Benachrichtigung, wenn `/auto-bugfix` einen PR
öffnet (`.github/workflows/notify-review-needed.yml`). Fehlen sie, wird die Benachrichtigung
übersprungen (kein Workflow-Fehler). Postet nicht direkt an Discord, sondern an den n8n-Workflow
`work-time-manager-review.json` im separaten Repo `Riksorax/automatisierung` — der postet über den
dort schon vorhandenen Discord-Bot in `#work-time-manager` (kein eigener Discord-Webhook nötig,
Details im Repo `Riksorax/automatisierung`, README „Weitere Workflows"). Einrichten: n8n-Webhook-URL der Instanz als
`N8N_WORK_TIME_MANAGER_REVIEW_WEBHOOK_URL`, denselben Wert wie die dortige Credential
„Work-Time-Manager – Webhook-Secret" als `N8N_WORK_TIME_MANAGER_REVIEW_SECRET` hinterlegen.

## 7. Rollback

**API oder Web:** Jeder Deploy pusht ein Image mit Zeitstempel-Tag (`YYYYMMDD-HHmmss`).

1. *Schnell:* In GitHub Actions den letzten funktionierenden Lauf von `deploy-api.yml` bzw.
   `deploy-angular.yml` öffnen und nur den Job „Deploy → Hetzner“ erneut ausführen.
   Der Job nutzt die Ausgaben des ursprünglichen Laufs und deployt damit dessen Image-Tag.
2. *Sauber:* Den fehlerhaften Commit auf einem Hotfix-Release-Branch zurücknehmen
   (`git revert`), PR nach `main`, danach zurückmergen. So stimmen Code und Produktion
   wieder überein.

Nach Variante 1 ist `main` weiterhin fehlerhaft. Der nächste Push auf `main` deployt den
Fehler erneut, bis Variante 2 erledigt ist.

**Android-App:** Ein veröffentlichtes AAB lässt sich nicht zurückrollen. In der Play Console
die Einführung stoppen und einen Hotfix mit höherer Version veröffentlichen.

## 8. Claude Code

| Datei | Inhalt |
|---|---|
| `CLAUDE.md` | Überblick, Firestore-Datenpfade, übergreifende Regeln (wird immer geladen) |
| `mobile/CLAUDE.md`, `web/CLAUDE.md` (+ `web/AGENTS.md`), `server/CLAUDE.md` | Plattformregeln, werden erst beim Arbeiten im Ordner geladen |
| `.claude/agents/` | Subagents: `analyst`, `developer`, `reviewer`, `cross-platform-coordinator` — laufen in eigenem Kontext |
| `.claude/commands/` | `/issue`, `/release`, `/auto-bugfix`, `/analysieren`, `/planen`, `/entwerfen`, `/umsetzen`, `/validieren`, `/reviewen` |
| `.claude/skills/` | Playbooks: `playbook-flutter`, `-angular`, `-dotnet` (Agent-Standard aus dem Vault) und `playbook-projekt` (WTM-Besonderheiten) |
| `.claude/hooks/session-start.sh` | Installiert die Toolchains in Cloud-Sessions |

In Cloud-Sessions gibt es kein `gh`. PRs und Issues laufen dort über die GitHub-MCP-Tools.

# /release — Release vorbereiten (develop → main)

Argumente: $ARGUMENTS  (erwartet: `<Version> <Charakter>`, z. B. `1.4.3 Axel`; ab 1.6 ist der
Charakter für die ganze Minor-Linie fix, z. B. `1.6.1 Saix`)

Der vollständige Ablauf steht in `CONTRIBUTING.md` („Release“). Dieser Command führt
die Schritte aus, die im Repo passieren. Schritte in der Play Console oder auf dem Server
nur ansagen, nicht selbst ausführen.

## Vorbedingungen prüfen
1. `develop` ist grün (CI-Lauf des letzten Commits, GitHub-MCP `actions_list`).
2. Version folgt SemVer und ist größer als die aktuelle in `mobile/pubspec.yaml`.
   Ab 1.6 gilt: `x.y.0` bringt neue Funktionen, Patch-Versionen (`x.y.z`, z > 0) nur Bugfixes.
   Zeigt `git log origin/main..origin/develop` für ein Patch-Release neue Funktionen
   (`feat`), nicht stillschweigend weitermachen: Nutzer fragen, ob die Minor-Version erhöht
   oder der Branch von `main` mit nur den Bugfixes abgezweigt werden soll.
3. Der Charakter:
   - Ab 1.6: Steht in `RELEASE_NAMES.md` schon ein Eintrag für `<Major>.<Minor>.x`, gilt
     dessen Charakter (bei fehlendem Argument übernehmen, bei abweichendem nachfragen).
     Ist es das erste Release der Linie, muss er unter „Noch frei“ stehen.
   - Bis 1.5.x: muss unter „Noch frei“ stehen (exakte Schreibweise).
   Fehlt er: Nutzer fragen, keinen Namen erfinden.
4. Nutzer daran erinnern, dass der geschlossene Test-Track in der Play Console **vorher**
   angelegt sein muss: bis 1.5.x `<Version> <Charakter>`, ab 1.6 `<Major>.<Minor> <Charakter>`
   (z. B. `1.6 Saix`) — dieser Track existiert nur einmal pro Linie, bei 1.6.1 also schon.

## Release-Branch
```bash
git fetch origin develop
git checkout -b release/v<Version>-<Charakter-mit-Bindestrichen> origin/develop
git push -u origin release/v<Version>-<Charakter-mit-Bindestrichen>
```
**Hotfix / Bugfix-Release von `main`:** Liegen auf `develop` schon Funktionen für die nächste
Minor-Version (Vorbedingung 2) oder geht es um einen Crash-Hotfix aus `/auto-bugfix`, zweigt der
Branch von `origin/main` statt von `origin/develop` ab:
```bash
git fetch origin main
git checkout -b release/v<Version>-<Charakter-mit-Bindestrichen> origin/main
git push -u origin release/v<Version>-<Charakter-mit-Bindestrichen>
```
Die Fixes kommen danach als PRs **gegen den Release-Branch** hinein, nicht gegen `main`: ein
Merge nach `main` deployt sofort, und zwar ohne Versions-Bump und Versionshinweise. Offene
Hotfix-PRs von `/auto-bugfix` (Mobile, Basis `main`) deshalb auf den Release-Branch umhängen
(`update_pull_request`, `base`) und dort mergen. Vorbild: 1.8.1 (#507, #509).

Der Push startet `version-bump.yml`: Es trägt die Version in `mobile/pubspec.yaml` und den
Charakter in `RELEASE_NAMES.md` ein und committet das (bei einem weiteren Release derselben
Linie nur eine neue Zeile). Danach `git pull`.

## Versionshinweise
1. Nutzer-sichtbare Änderungen seit dem letzten Release sammeln:
   `git log --oneline origin/main..origin/develop` plus die zugehörigen Issues (beim
   Hotfix-Release von `main`: `git log --oneline origin/main..HEAD` nach dem Merge der Fix-PRs).
2. `mobile/whatsnew/whatsnew-de-DE` überschreiben: Deutsch, **max. 500 Zeichen**, nur dieses Release.
   Länge prüfen: `wc -m mobile/whatsnew/whatsnew-de-DE`.
3. Commit: `docs(release): Versionshinweise für <Version> (<Charakter>)`, pushen.

## Pull Request
PR `release/v…` → `main`, Titel `Release <Version> (<Charakter>)`, Beschreibung nach
`.github/pull_request_template.md` mit:
- Liste der enthaltenen Issues/PRs
- manuelle Deploy-Schritte (z. B. `firebase deploy --only firestore:rules` aus `web/`,
  neue Secrets)
Gemergt wird als **regulärer Merge-Commit** („Create a merge commit“), **nicht** per Squash: Ein
Squash trennt die Historie von `main` und `develop`, danach zeigt jeder Release-PR falsche
Konflikte.

## Nach dem Merge (ansagen bzw. mit Freigabe ausführen)
1. Deploy-Workflows beobachten: `flutter-production.yml`, `deploy-api.yml`, `deploy-angular.yml`.
   Die Smoke-Tests am Ende von API- und Web-Deploy müssen grün sein.
2. GitHub Release prüfen: `github-release.yml` legt Tag `<Version>` (ohne `v`) und das Release
   `Release <Version> (<Charakter>)` an (Text aus `mobile/whatsnew/whatsnew-de-DE` plus Link auf den
   Release-PR). Fehlt es danach (`list_releases`), den Workflow per `actions_run_trigger`
   (`workflow_dispatch`, Input `version`) starten.
3. `main` zurück nach `develop` mergen:
   ```bash
   git fetch origin
   git checkout develop && git merge --no-ff origin/main -m "Merge branch 'main' into develop (Version <Version> zurückmergen)"
   git push origin develop
   ```
4. Release-Branch löschen: `git push origin --delete release/v<Version>-<Charakter>`.
5. Issues aufräumen (`list_issues`, state open), Änderungen an Issues vorher mit dem Nutzer abstimmen:
   - Ausgelieferte Issues, die noch offen sind, schließen. `Closes #…` greift nicht, wenn ein
     Issue über mehrere Teil-PRs umgesetzt wurde. Kontrolle: `git log origin/main --oneline --grep='#<nr>'`.
   - Bleibt nur eine Prüfung außerhalb des Repos offen (Play Console, Gerätetest, Konsolen),
     den Issue-Text auf genau diesen Rest kürzen, statt die ursprüngliche Aufgabenliste stehen zu lassen.
   - Tracking-Issue des Releases: Release-Schritte abhaken, Restpunkte benennen, schließen.
   - Offene Issues, deren Annahmen das Release überholt hat (erledigte Abhängigkeiten,
     „gibt es noch nicht“), mit einem Stand-Vermerk versehen.
6. **Video-Shorts prüfen (bei Minor-Releases mit UI-Änderungen oder neuen Funktionen):**
   Nutzer kurz darauf hinweisen, falls sich eine gezeigte Seite geändert hat (`flutter test
   tool/shorts_frames` / `tool/shorts_sequences` neu laufen lassen) oder für die wichtigste neue
   Funktion ein Short nach `marketing/shorts/THEMEN.md` sinnvoll ist (Rendern per Workflow
   `.github/workflows/shorts.yml`).

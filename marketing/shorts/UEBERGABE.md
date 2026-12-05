# Übergabe Video-Shorts (#575) – Stand 05.12.2026

Aktueller Einstiegspunkt für neue Sessions (Claude Code oder Antigravity). Lies danach vollständig: `AGENTS.md`,
`marketing/shorts/CLAUDE.md` (Anleitung, harte Kriterien, Prüfliste, Lehren), `marketing/shorts/THEMEN.md`
(Redaktionsplan & Buffer-Status), `marketing/social/README.md` (Kanäle, Kanalbilder & UTM-Links),
`marketing/shorts/README.md`, `marketing/shorts/tts/LIZENZEN.md` und in `mobile/CLAUDE.md` den Abschnitt
„App-Bilder für Kurzvideos (#575)“.

## Wo alles liegt

| Was | Wo |
|---|---|
| Arbeitsbranch | `ccr-b4b87223-xg77wq` (alle Arbeit hier; vorher `git pull`) |
| Pull Request | #576 gegen `develop`, offen, nicht mergen ohne Anweisung des Inhabers |
| Übersicht, Entscheidungen | Issue #575 |
| Redaktionsplan & Buffer-Stand | `marketing/shorts/THEMEN.md` |
| Feature-Abdeckung & Zukunft | `marketing/shorts/FEATURE-LISTE.md`, `marketing/shorts/FUTURE-FEATURES.md` |
| Kanäle, Banner, Profil-Links | `marketing/social/README.md`, `marketing/social/youtube-banner-2560x1440.png` (+ `.svg`), `store/icon-512.png` |
| Pipeline | `marketing/shorts/` (Remotion, `npm run render -- <id>`) |
| Videobeschreibungen & Texte | `marketing/shorts/videos/de/<id>.yaml`, `marketing/shorts/posts/de/<id>.md` |
| App-Aufnahmen | `marketing/shorts/frames/de/` (Standbilder + Bildfolgen `.mp4`/`.json`) |
| Werkzeug Bildfolgen | `mobile/tool/shorts_sequences/shorts_sequences_test.dart` (`flutter test tool/shorts_sequences`) |
| Stimme | `marketing/shorts/tts/synth.py`, `einstellungen.yaml`, Vorlage `tts/referenz/qwen-radiosprecher.wav` + `.txt` |
| Fertige MP4s (nicht im Repo) | Lokal `marketing/shorts/out/`, Google Drive `Work-Time-Manager Shorts` (`Free/`, `Premium/`, `Teaser/`), GitHub-Pre-Release `shorts-media-v1` |

Nebenbranches (nur historische Hörtests / alter Entwurf, nicht weiterentwickeln): `shorts-hoertest-qwen`,
`shorts-hoertest-zonos3`, `shorts-ueberstunden`.

## Verbindliche Entscheidungen des Inhabers

- Nur Deutsch. Keine Untertitel. App bildfüllend, kein blauer Hintergrund in App-Szenen; nur die Schlusskarte ist blau.
- Echte Bildfolgen aus der App (echte Tipps und Wischgesten), nichts retuschiert; rote Zahlen der App bleiben
  sichtbar und werden vom Schild nicht verdeckt.
- Einstieg mit direkter Anrede („Du …“); eine Aussage je Video; 11 bis 15 Sekunden.
- **Ton: verkaufend, aber ehrlich.** Nur Aussagen, die in `fastlane/metadata/android/de-DE/full_description.txt` stehen;
  Premium-Funktionen mit `premium: true` kennzeichnen; keine Preise, kein iOS, keine Rechts-/Steuerauskunft, kein „beste App“.
- **Stimme: Qwen3-TTS, männlicher Radiosprecher**, feste Vorlage `tts/referenz/qwen-radiosprecher` (Engine `qwen`,
  `Qwen/Qwen3-TTS-12Hz-1.7B-Base`, Apache-2.0). **OmniVoice ist verboten** (CC-BY-NC) und vollständig abgelöst.
- **Google-Drive-Ablage:** Fertige, vollständig geprüfte MP4s werden nicht eingecheckt, sondern nach
  `Work-Time-Manager Shorts` (`Free/`, `Premium/`, `Teaser/`) hochgeladen bzw. bei Neu-Render per `gdrive mutate update`
  ersetzt (keine Duplikate, keine privaten Drive-IDs im Repo).
- **Buffer & Pre-Release `shorts-media-v1`:** Für Buffer liegen alle fertigen MP4s zusätzlich als Assets im
  GitHub-Pre-Release `shorts-media-v1` (`--prerelease --latest=false`, nie als reguläres App-Release). Bei Neu-Render
  dort per `gh release upload shorts-media-v1 <datei> --clobber` aktualisieren. In Buffer immer `isAiGenerated: true`,
  `mode: customScheduled`, `schedulingType: automatic` (Zeitzone `Europe/Berlin`) setzen. Keine privaten E-Mails oder
  internen Buffer-/Drive-IDs ins öffentliche Repo schreiben.

## Aktueller Stand (05.12.2026)

- **43 / 43 Videos fertig produziert** (Chargen 1–4: **25 Free**, **14 Premium**, **4 Teaser**): alle mit Qwen3-TTS
  vertont, mit echten App-/Web-App-Aufnahmen gerendert, gegen alle 9 harten Kriterien geprüft, mit Beitragstexten in
  `marketing/shorts/posts/de/<id>.md`, in Google Drive sortiert (`Free/`, `Premium/`, `Teaser/`) und komplett als
  43 Assets im GitHub-Pre-Release `shorts-media-v1` hochgeladen.
- **Social-Media-Kanäle eingerichtet:** YouTube (`Work Time Manager`), Instagram (`@work_time_manager`, Business),
  TikTok (`@work_time_manager`) – inkl. Profilbild (`store/icon-512.png`), YouTube-Banner
  (`marketing/social/youtube-banner-2560x1440.png`) und Kanalbeschreibungen.
- **Buffer-MCP angebunden & Batch 1 geplant:** Die ersten **9 Videos (Wochen 1–3 = 27 Posts)** sind vollständig über
  Buffer für alle 3 Kanäle geplant (**So, 06.12.2026 18:30 MEZ** bis **So, 27.12.2026 18:30 MEZ**; Rhythmus
  **So 18:30 / Di 18:00 / Do 18:00 MEZ**, Heiligabend 24.12. ausgelassen; alle mit `isAiGenerated: true`).
  - Buffer-Free-Limit: 3 Kanäle, max. 10 geplante Posts/Kanal → aktuell 9 / 10 belegt, 1 Reserve-Slot frei.
- **Checks:** `marketing/shorts`: `npm test` (46 / 46 grün).

## Nächste offene Aufgaben (für neue Chats)

1. **Nach dem ersten Live-Start (06.12.2026, 18:30 MEZ):** Sichtprüfung von `feierabend-rechnen` auf YouTube,
   Instagram und TikTok (KI-Label, Cover, Ton, Profil-Links).
2. **Buffer-Batch 2 nachplanen (sobald ab ca. Ende Dezember 2026 wieder Slots frei sind):**
   - Nächster Batch startet bei **Woche 4** (`pausen-timer`, `berichte-uebersicht`, `kalender-nachtrag`, …) – genaue
     Reihenfolge und Buffer-Parameter stehen in `marketing/shorts/THEMEN.md` (Abschnitte 3 & 4).
   - Alle 34 übrigen MP4-URLs liegen bereits fertig im GitHub-Pre-Release `shorts-media-v1`.
3. **2 offene Android-OS-Videos (echtes Gerät / Emulator erforderlich):**
   - `widget-shortcuts` (Home-Screen-Widgets & App-Icon-Shortcuts)
   - `notification-actions` (Direkt-Buttons in der Android-Benachrichtigungsleiste)
   - `google-assistant` ist auf Wunsch des Repo-Inhabers vorerst zurückgestellt.
4. **Künftige Feature-Videos (`marketing/shorts/FUTURE-FEATURES.md`):**
   - Sobald geplante Nutzer-Features (`#286`, `#281`, `#580`, `#283`, `#275`, `#381`) umgesetzt sind, echte
     Feature-Videos produzieren und bestehende Teaser ablösen.
5. **PR #576 gegen `develop`:** Erst mergen, wenn der Repo-Inhaber es ausdrücklich anweist.

## Einrichtung (falls auf einem neuen Rechner noch nicht vorhanden)

```bash
cd mobile && flutter pub get
cd ../marketing/shorts && npm ci
python3 -m venv tts/.venv-qwen
# GTX 1060: cu126 · RTX 5060 (Laptop, Blackwell): cu128 · ohne Grafikkarte: cpu
tts/.venv-qwen/bin/pip install --extra-index-url https://download.pytorch.org/whl/cu126 torch -r tts/requirements-qwen.txt
```

Windows: `tts\.venv-qwen\Scripts\python.exe`. `synth.py` nutzt die Grafikkarte von selbst (`float16`);
`SHORTS_GERAET=cpu` erzwingt die CPU. Remotion braucht Chromium (`SHORTS_CHROMIUM=<pfad>` oder Remotion lädt selbst
einen). `ffmpeg` muss im Pfad sein.

## Fallen, die schon passiert sind

- **YAML:** Ein Satz mit „: “ (Doppelpunkt und Leerzeichen, z. B. „Die App weiß es schon: 16:52 Uhr.“) wird ohne
  Anführungszeichen als Zuordnung gelesen und bricht mit „Leerer Satz“ ab. Alle Sätze in `"…"` setzen.
- **Lizenz:** Nicht nur das Metadatenfeld der Modellkarte lesen, sondern den ganzen Text bis zum Abschnitt „License“
  (so ist OmniVoice durchgerutscht).
- **Zahlen:** `tts/sprechtext.py` schreibt Uhrzeiten und Salden für die Stimme aus; Untertitel gibt es nicht, die
  Platte zeigt den Originaltext. Maßgeblich sind der Sprechtext in `dauer.json` und das eigene Hören.
- **Platte und Schild:** Platte höchstens drei Zeilen, muss in einer Lücke der App beginnen und enden; Schild darf
  keine rote Zahl verdecken (Kriterien 3 und 6). Am Einzelbild in voller Größe prüfen, nicht nur am Bildbogen.
- **Folgen:** Nach jeder Änderung an `shorts_sequences_test.dart` die Prüfsummen aller anderen Dateien in
  `frames/de/` und der Store-Screenshots vorher/nachher vergleichen; keine darf sich ändern.
- **Google Drive (`gdrive readonly ls`):** Ohne `--max` werden standardmäßig nur 20 Einträge gelistet; bei Ordnern mit
  mehr als 20 Dateien immer `--max 200` (oder `--max 0`) übergeben, um Duplikate beim Abgleich zu vermeiden.

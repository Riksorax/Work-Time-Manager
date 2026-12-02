# Übergabe Video-Shorts (#575) – Stand 02.12.2026

Übergabe von Claude Code (Cloud-Session) an Antigravity. Lies danach vollständig: `AGENTS.md`,
`marketing/shorts/CLAUDE.md` (Anleitung, harte Kriterien, Prüfliste, Lehren), `marketing/shorts/README.md`,
`marketing/shorts/tts/LIZENZEN.md` und in `mobile/CLAUDE.md` den Abschnitt „App-Bilder für Kurzvideos (#575)“.
Diese Datei sagt, wo die Arbeit steht und was als Nächstes zu tun ist. Wo sie einer der genannten Dateien
widerspricht, gilt sie (sie ist neuer); danach die genannten Dateien angleichen.

## Wo alles liegt

| Was | Wo |
|---|---|
| Arbeitsbranch | `ccr-b4b87223-xg77wq` (alle Arbeit hier; vorher `git pull`) |
| Pull Request | #576 gegen `develop`, offen, nicht mergen ohne Anweisung des Inhabers |
| Übersicht, Entscheidungen, Videoliste | Issue #575 |
| Pipeline | `marketing/shorts/` (Remotion, `npm run render -- <id>`) |
| Videobeschreibungen | `marketing/shorts/videos/de/<id>.yaml` |
| App-Aufnahmen | `marketing/shorts/frames/de/` (Standbilder + Bildfolgen `.mp4`/`.json`) |
| Werkzeug Bildfolgen | `mobile/tool/shorts_sequences/shorts_sequences_test.dart` (`flutter test tool/shorts_sequences`) |
| Stimme | `marketing/shorts/tts/synth.py`, Einstellung `einstellungen.yaml`, Vorlage `tts/referenz/qwen-radiosprecher.wav` + `.txt` |
| Nicht im Repo | `marketing/shorts/out/` (fertige Videos, Ton), wird nie eingecheckt |

Nebenbranches (nur Hörtest-Skripte bzw. alter Entwurf, nicht weiterentwickeln): `shorts-hoertest-qwen`,
`shorts-hoertest-zonos3`, `shorts-ueberstunden`.

## Verbindliche Entscheidungen des Inhabers

- Nur Deutsch. Keine Untertitel. App bildfüllend, kein blauer Hintergrund in App-Szenen; nur die Schlusskarte ist blau.
- Echte Bildfolgen aus der App (echte Tipps und Wischgesten), nichts retuschiert; rote Zahlen der App bleiben
  sichtbar und werden vom Schild nicht verdeckt.
- Einstieg mit direkter Anrede („Du …“); eine Aussage je Video; 11 bis 15 Sekunden.
- **Ton: verkaufend, aber ehrlich.** Wunsch des Inhabers: „Die Stimme will die App ja quasi verkaufen.“ Nur Aussagen,
  die in `fastlane/metadata/android/de-DE/full_description.txt` stehen; keine Preise, kein iOS, kein „beste App“.
- **Stimme: Qwen3-TTS, männlicher Radiosprecher**, feste Vorlage `tts/referenz/qwen-radiosprecher` (Engine `qwen`,
  jeder Satz wird mit `Qwen/Qwen3-TTS-12Hz-1.7B-Base` geklont). Lizenz Apache-2.0.
- **OmniVoice ist verboten** (Modellgewichte CC-BY-NC). Kein anderes Sprachmodell einsetzen, ohne dessen Modellkarte
  vollständig gelesen und die Lizenz mit Zitat in `tts/LIZENZEN.md` eingetragen zu haben.

## Stand

- Pipeline, App-Aufnahmen, Anleitung und Prüfliste sind fertig.
- Sechs Videos haben fertiges Bild und Sprechtext: `feierabend-rechnen` (abgenommen, Vorlage), `feierabend`,
  `pausen`, `pausen-lang`, `ueberstunden`, `prognose` (abgenommen).
- **Alle sechs tragen noch OmniVoice-Ton und dürfen so nicht veröffentlicht werden.** Sie müssen mit der neuen Stimme
  neu vertont werden.
- Die Radiosprecher-Vorlage ist geprüft (02.12.2026, Cloud): Text in `.txt` stimmt mit der Aufnahme überein
  (Spracherkennung), und ein Lauf durch die echte Pipeline (`synth.py`, Engine `qwen`) ergab für den Kurztext
  „8:07 Uhr da, 45 Minuten Pause. Wann ist Feierabend?“ / „Die App weiß es schon: 16:52 Uhr.“ /
  „Work Time Manager. Kostenlos bei Google Play.“ 3,92 + 2,64 + 2,74 s, fehlerfrei zurückgelesen. Die Stimme spricht
  zügig; die Videos werden damit eher kürzer als mit OmniVoice.

## Nächste Aufgabe: alle sechs Videos neu texten und neu vertonen

### Schritt 1: Texte (Vorschläge, vor dem Rendern dem Inhaber zeigen)

Die Sätze sind ein Vorschlag im verkaufenden Ton; Zahlen und Uhrzeiten stammen aus den App-Aufnahmen und bleiben.
Die Frage auf der Platte (`aufhaenger`, höchstens drei Zeilen) muss inhaltlich dem ersten Satz entsprechen.
**Dem Inhaber die Texte aller sechs Videos zuerst als Liste zeigen und erst nach seinem Okay rendern.**

| Video | Satz 1 (Frage) | Satz 2/3 | Schluss |
|---|---|---|---|
| `feierabend-rechnen` | „Du bist um 8:07 Uhr gekommen, hattest 45 Minuten Pause. Wann darfst du gehen?“ | „Schluss mit Kopfrechnen. Die App weiß es schon: 16:52 Uhr.“ | „Work Time Manager. Jetzt kostenlos bei Google Play.“ |
| `feierabend` | „Wann hast du heute eigentlich Feierabend?“ | „Morgens einmal auf Start tippen.“ / „Und die App sagt dir sofort: heute um 16:22 Uhr.“ | wie oben |
| `pausen` | „Durchgearbeitet und keine Pause eingetragen? Kein Problem.“ | „Einfach auf Beenden tippen.“ / „Die App ergänzt die Pause automatisch. 30 Minuten.“ | wie oben |
| `pausen-lang` | „Über 9 Stunden gearbeitet und keine Pause eingetragen?“ | „Einfach auf Beenden tippen.“ / „Die App ergänzt automatisch zwei Pausen. Zusammen 45 Minuten.“ | wie oben |
| `ueberstunden` | „Du machst oft Überstunden. Aber wie viele sind es wirklich?“ | „Dein Gleitzeitkonto zählt jeden Tag mit: aktuell +19:35 Stunden.“ | wie oben |
| `prognose` (Premium) | „Du hast gut 19 Überstunden. Wo stehst du am Jahresende?“ | „Mit Premium siehst du die Prognose: voraussichtlich +21:31 Stunden.“ | wie oben |

Der Schlusssatz „Jetzt kostenlos bei Google Play“ gilt auch im Premium-Video (die App ist kostenlos, das Video nennt
Premium ausdrücklich); offene Entscheidung des Inhabers, bis dahin so lassen.

### Schritt 2: Ton erzeugen

```bash
cd marketing/shorts
tts/.venv-qwen/bin/python tts/synth.py videos/de/<id>.yaml     # schreibt out/<id>/stimme/01.wav … und dauer.json
```

Fertige, unveränderte Sätze werden wiederverwendet. Die alten OmniVoice-Dateien unter `out/<id>/stimme/` werden
automatisch ersetzt, weil sich die Stimme in `einstellungen.yaml` geändert hat.

### Schritt 3: Bildfolgen mit Tipp oder Wisch neu abstimmen

Die neue Stimme spricht andere Satzlängen. Vier Folgen sind auf den alten Ton abgestimmt (Tipp fällt auf ein Wort,
Wisch beginnt nach der Frage) und müssen angepasst werden:

| Folge | Video | Was abstimmen |
|---|---|---|
| `start_morgens` | `feierabend` | Ruhe vor `wisch_hoch`, Tipp auf „tippen“ (`tipp.bei` in der YAML) |
| `pause_ergaenzt` | `pausen` | Konstante `idle` (Ruhe am Seitenanfang = Länge der Frage), Tipp auf „Beenden“ |
| `pausen_ergaenzt_lang` | `pausen-lang` | `idle` und `length`, Tipp auf „Beenden“ |
| `ueberstunden_trend` | `prognose` | `idle` (Ruhe = Länge der Frage) und `length` |

`feierabend_mittags` und `ueberstunden_nachmittags` haben keine Geste; ist der Ton länger als die Folge, bleibt das
letzte Bild stehen (zulässig).

Vorgehen je Folge: erst Ton erzeugen (Schritt 2), Satzlängen aus `out/<id>/stimme/dauer.json` lesen, die Konstanten
im Test anpassen, `flutter test tool/shorts_sequences` (aus `mobile/`), dann rendern. Die Zeitpunkte von Wörtern
liefert eine Spracherkennung mit Wort-Zeitstempeln (z. B. `faster-whisper`, `word_timestamps=True`).
Doku der Folgen in `mobile/CLAUDE.md` (Bildzahlen, Marken) nachziehen.

### Schritt 4: Rendern und prüfen

```bash
npm run render -- <id>
```

Danach die **harten Kriterien und die Prüfliste** aus `marketing/shorts/CLAUDE.md` für jedes Video abarbeiten und
je Kriterium eine Zeile berichten. Kannst du Video und Ton direkt auswerten, tu das zusätzlich und berichte gesondert
(Tempo, Aussprache von Uhrzeiten und Zahlen, ob Tipp und Wort zusammenfallen).

### Schritt 5: Abschluss

- Nicht mehr gebrauchte OmniVoice-Vorlagen löschen: `tts/referenz/omnivoice-*.wav` und `.txt` (OmniVoice-Ausgaben,
  CC-BY-NC). `tts/referenz/qwen-werbesprecher.*` kann bleiben (Apache-2.0, frühere Wahl).
- In Issue #575 den Hinweis „Kein Video veröffentlichen“ erst entfernen, wenn alle sechs neu vertont und vom Inhaber
  abgenommen sind.
- Commit-Nachrichten auf Deutsch, mit `(#575)`. Nichts unter `marketing/shorts/out/` einchecken.
- Fertige MP4 dem Inhaber direkt zeigen (sie liegen unter `marketing/shorts/out/<id>.mp4`).

## Einrichtung (falls auf dem Rechner noch nicht vorhanden)

```bash
cd mobile && flutter pub get
cd ../marketing/shorts && npm ci
python3 -m venv tts/.venv-qwen
# GTX 1060: cu126 · RTX 5060 (Laptop, Blackwell): cu128 · ohne Grafikkarte: cpu
tts/.venv-qwen/bin/pip install --extra-index-url https://download.pytorch.org/whl/cu126 torch -r tts/requirements-qwen.txt
```

Windows: `tts\.venv-qwen\Scripts\python.exe`. `synth.py` nutzt die Grafikkarte von selbst (`float16`);
`SHORTS_GERAET=cpu` erzwingt die CPU. Gemessen: GTX 1060 3 bis 11 s je Satz, Cloud ohne Grafikkarte 18 bis 43 s.
Remotion braucht Chromium (`SHORTS_CHROMIUM=<pfad>` oder Remotion lädt selbst einen). `ffmpeg` muss im Pfad sein.

## Fallen, die schon passiert sind

- **YAML:** Ein Satz mit „: “ (Doppelpunkt und Leerzeichen, z. B. „Die App weiß es schon: 16:52 Uhr.“) wird ohne
  Anführungszeichen als Zuordnung gelesen und bricht mit „Leerer Satz“ ab. Alle Sätze in `"…"` setzen.
- **Lizenz:** Nicht nur das Metadatenfeld der Modellkarte lesen, sondern den ganzen Text bis zum Abschnitt „License“
  (so ist OmniVoice durchgerutscht).
- **Zahlen:** `tts/sprechtext.py` schreibt Uhrzeiten und Salden für die Stimme aus; der Untertitel gibt es nicht,
  die Platte zeigt den Originaltext. Die Spracherkennung gibt Zahlen manchmal eigenwillig wieder („16.00 Uhr 52“);
  maßgeblich ist der Sprechtext in `dauer.json` und das eigene Hören.
- **Platte und Schild:** Platte höchstens drei Zeilen, muss in einer Lücke der App beginnen und enden; Schild darf
  keine rote Zahl verdecken (Kriterien 3 und 6). Am Einzelbild in voller Größe prüfen, nicht nur am Bildbogen.
- **Folgen:** Nach jeder Änderung an `shorts_sequences_test.dart` die Prüfsummen aller anderen Dateien in
  `frames/de/` und der Store-Screenshots vorher/nachher vergleichen; keine darf sich ändern.

## Weitere offene Punkte (nach der Neuvertonung)

- Video `pdf` (Premium) und Teaser (`teaser-projekte`, #286) bauen.
- S6: GitHub-Workflow `shorts.yml` (nur `workflow_dispatch`, rendert auf einem Server, MP4 als Artefakt),
  `marketing/shorts/THEMEN.md`, Beitragstexte.
- Offene Entscheidungen des Inhabers (Issue #575): Musik, Schlusskarte im Premium-Video, Platte ganz deckend.

# Themenliste & Redaktionsplan – Video-Shorts (#575)

Übersicht aller Kurzvideos (TikTok, Instagram Reels, YouTube Shorts) für **Work Time Manager** (nur Deutsch).
Jede Aussage muss in `fastlane/metadata/android/de-DE/full_description.txt` belegt sein; Regeln und harte Kriterien:
`marketing/shorts/CLAUDE.md`.

---

## 1. Umgesetzte Videos (24 Videos: 12 Free, 8 Premium, 4 Teaser)

Alle 24 Videos sind mit der gewerblich nutzbaren Qwen3-TTS-Stimme (`qwen-radiosprecher`, Apache-2.0) vertont,
mit echten Flutter-App-Aufnahmen gerendert und gegen alle 9 harten Kriterien geprüft. Beitragstexte liegen unter
`marketing/shorts/posts/de/<id>.md`.

### Charge 1 (8 Basis-Videos)

| Nr. | ID | Kategorie | Thema / Aussage | Bildfolge | Stand |
|---|---|---|---|---|---|
| 1 | `feierabend-rechnen` | Free | Voraussichtliche Feierabendzeit bei krummer Startzeit (8:07 + 45 Min. Pause → 16:52 Uhr) | `feierabend_mittags` | abgenommen |
| 2 | `feierabend` | Free | Zeiterfassung mit einem Tippen auf Start → sofort Feierabendzeit (16:22 Uhr) | `start_morgens` | abgenommen |
| 3 | `pausen` | Free | Automatische Pause beim Stoppen (ab 6 Std. → 30 Min.) | `pause_ergaenzt` | abgenommen |
| 4 | `pausen-lang` | Free | Automatische Pausen bei langem Tag (ab 9 Std. → zwei Pausen, 45 Min.) | `pausen_ergaenzt_lang` | abgenommen |
| 5 | `ueberstunden` | Free | Gleitzeitkonto & Überstunden-Saldo live (+19:35) | `ueberstunden_nachmittags` | abgenommen |
| 6 | `prognose` | Premium | Überstunden-Prognose zum Jahresende (+21:31 h) | `ueberstunden_trend` | abgenommen |
| 7 | `pdf` | Premium | PDF-Auswertungen im Jahres-Tab (Jahresbericht, Home-Office, Urlaub & Krankheit) | `jahr_pdf_export` | abgenommen |
| 8 | `teaser-projekte` | Teaser (#286) | „Kommt bald“: Projekte & Kunden für Freelancer (ohne Datum/Fake-UI) | `ueberstunden_nachmittags` + `teaser` | abgenommen |

### Charge 2 (16 vorproduzierte Videos, Pakete A–D)

| Nr. | Paket | ID | Kategorie | Thema / Aussage | Bildfolge | Stand |
|---|---|---|---|---|---|---|
| 9 | A | `home-office-tage` | Free | Home-Office-Tag per Tippen im Dashboard markieren (keine Steueraussage) | `home_office_tag` | geprüft |
| 10 | A | `pausen-timer` | Free | Laufender Live-Pausen-Timer (Kaffeepause ab 16:25 → 15 Min.) | `pause_live_timer` | geprüft |
| 11 | A | `kalender-nachtrag` | Free | Vergessene Tage im Kalender nachtragen & jederzeit bearbeiten | `kalender_nachtrag` | geprüft |
| 12 | A | `resturlaub` | Free | Resturlaub sofort in den Einstellungen sehen (4 von 30 Tagen) | `resturlaub_anzeige` | geprüft |
| 13 | B | `feiertage-bundesland` | Free | Gesetzliche Feiertage automatisch nach Bundesland | `feiertage_bundesland` | geprüft |
| 14 | B | `warnungen-erinnerungen` | Free | Erinnerungen an Start, Ende und Pause (18:00 Uhr) | `erinnerungen_dialog` | geprüft |
| 15 | B | `datenschutz-sperre` | Free | App-Sperre (PIN, Fingerabdruck, Gesicht) im Dunkelmodus, ohne Werbung | `app_sperre_dialog` | geprüft |
| 16 | C | `jahresvergleich` | Premium | Jahresvergleich 2026 mit 2025 (+11:30 h netto mehr) | `jahr_vergleich` | geprüft |
| 17 | C | `berichte-uebersicht` | Premium | Monatsbericht Oktober auf einen Blick (175:25 h, `-00:35` unverdeckt) | `monatsbericht_ansicht` | geprüft |
| 18 | C | `trend-diagramme` | Premium | Trend-Diagramme Arbeitszeit & Überstunden (12 Wochen / 12 Monate) | `trend_diagramme_wechsel` | geprüft |
| 19 | C | `insights-wochentag` | Premium | Insights Wochentags-Auswertung (längster Tag: Mittwoch, Ø 8:18 h) | `insights_wochentage` | geprüft |
| 20 | D | `wochen-reflexion` | Premium | Wochen-Reflexion direkt im Wochenbericht (KW 45) | `wochen_reflexion_dialog` | geprüft |
| 21 | D | `arbeitszeit-profile` | Premium | Zusätzliches Arbeitszeit-Profil („Nebenjob“), genau 1 Zusatzprofil | `profile_wechseln` | geprüft |
| 22 | D | `teaser-kalender-export` | Teaser (#275) | „Kommt bald“: Arbeitszeiten in den Android-Kalender exportieren | `kalender_nachtrag` + `teaser` | geprüft |
| 23 | D | `teaser-widgets` | Teaser (#281) | „Kommt bald“: Weitere Home-Screen-Widgets für Android | `ueberstunden_nachmittags` + `teaser` | geprüft |
| 24 | D | `teaser-pausenregeln` | Teaser (#283) | „Kommt bald“: Individuelle Pausenregeln | `ueberstunden_nachmittags` + `teaser` | geprüft |

---

## 2. Weitere Themen (offen: Android-OS- & Web-Charge, 4 Videos)

Diese vier Funktionen spielen sich ganz oder teilweise außerhalb der Flutter-App ab (Android-Startbildschirm,
Google-Assistant-Sprachsteuerung, Desktop-Browser unter `work-time-manager.app`). Da keine nachgebauten
Betriebssystem-Oberflächen erlaubt sind, folgen sie als eigene kleine Charge mit echten Geräte-/Browser-Aufnahmen.

| ID (Vorschlag) | Kategorie | Funktion (laut `full_description.txt`) | Aufhänger-Idee | Hinweis |
|---|---|---|---|---|
| `widget-shortcuts` | Free | Home-Screen-Widget & App-Icon-Shortcuts (Start/Pause/Stop ohne App öffnen) | „Morgens einstempeln, ohne die App überhaupt zu öffnen.“ | Echte Android-Startbildschirm-Aufnahme (Emulator oder Gerät). |
| `google-assistant` | Free | Timer per Google Assistant starten, pausieren und beenden (Android) | „Hände voll? Stemple per Sprachbefehl ein.“ | Nur Android; klar von Premium-Sprachabfragen trennen. |
| `web-cloud-sync` | Free | Ohne Anmeldung lokal; mit Google-Konto Cloud-Sync & Web-App (`work-time-manager.app`) | „Morgens am Handy stempeln, im Büro am PC im Browser weitersehen.“ | Echte Web-App-Aufnahme + Smartphone-Dashboard. |
| `assistant-abfragen` | Premium | Sprachabfragen per Google Assistant (Überstunden-Saldo, Resturlaub, Wochen-Trend) | „Hey Google, wie viele Überstunden habe ich?“ | Nur Android + Premium (`premium: true`). |

---

## 3. Redaktionsplan (8 Wochen = 24 fertige Videos)

- **Frequenz:** **3 Beiträge pro Woche** (z. B. **Dienstag, Donnerstag, Samstag**), dasselbe Video zeitgleich auf **TikTok, Instagram Reels und YouTube Shorts**.
- **Mix je Woche:** 1–2 reichweitenstarke Free-Themen + 1 Premium-Nutzen oder Community-Teaser.
  1. **Woche 1 (Start & Reichweite):** `feierabend-rechnen` → `pausen` → `ueberstunden`
  2. **Woche 2 (Alltag & erstes Premium):** `feierabend` → `prognose` *(Premium)* → `pausen-lang`
  3. **Woche 3 (Premium & Freelancer-Teaser):** `home-office-tage` → `pdf` *(Premium)* → `teaser-projekte` *(Teaser)*
  4. **Woche 4 (Tagesalltag & Monatsbericht):** `pausen-timer` → `berichte-uebersicht` *(Premium)* → `kalender-nachtrag`
  5. **Woche 5 (Urlaub, Feiertage & Jahresvergleich):** `resturlaub` → `jahresvergleich` *(Premium)* → `feiertage-bundesland`
  6. **Woche 6 (Komfort & Trends):** `warnungen-erinnerungen` → `trend-diagramme` *(Premium)* → `teaser-kalender-export` *(Teaser)*
  7. **Woche 7 (Datenschutz & Insights):** `datenschutz-sperre` → `insights-wochentag` *(Premium)* → `teaser-widgets` *(Teaser)*
  8. **Woche 8 (Reflexion, Profile & Pausen-Teaser):** `wochen-reflexion` *(Premium)* → `arbeitszeit-profile` *(Premium)* → `teaser-pausenregeln` *(Teaser)*
- **Nach Woche 3 und Woche 6:** Kennzahlen der Plattformen auswerten (Wiedergabedauer, Profilklicks, Play-Console-Installationen) und die stärksten Hooks bzw. die Android-/Web-Charge aus Abschnitt 2 nachziehen.

## 4. Checkliste beim Hochladen (von Hand)

- [ ] Fertiges MP4 aus `marketing/shorts/out/<id>.mp4` (lokal oder als Artefakt aus dem Workflow **„Video-Shorts rendern“** / `shorts.yml`) laden.
- [ ] Beitragstext & Hashtags aus `marketing/shorts/posts/de/<id>.md` übernehmen.
- [ ] **KI-Kennzeichnung** der jeweiligen Plattform aktivieren (synthetische Sprecherstimme).
- [ ] Optional dezente Hintergrundmusik direkt in der jeweiligen Plattform leise unterlegen.
- [ ] Play-Store-Link im Profil mit Kampagnen-Parameter pflegen (z. B. `…&referrer=utm_source%3Dtiktok%26utm_medium%3Dshort`) und in der Play Console unter *Nutzergewinnung* auswerten.

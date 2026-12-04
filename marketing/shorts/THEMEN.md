# Themenliste & Redaktionsplan – Video-Shorts (#575)

Übersicht aller Kurzvideos (TikTok, Instagram Reels, YouTube Shorts) für **Work Time Manager** (nur Deutsch).
Jede Aussage muss in `fastlane/metadata/android/de-DE/full_description.txt` belegt sein; Regeln und harte Kriterien:
`marketing/shorts/CLAUDE.md`.

---

## 1. Umgesetzte Videos (erste Charge: 8 Videos)

Alle acht Videos sind mit der gewerblich nutzbaren Qwen3-TTS-Stimme (`qwen-radiosprecher`, Apache-2.0) vertont,
geprüft und vom Repo-Inhaber abgenommen. Beitragstexte liegen unter `marketing/shorts/posts/de/<id>.md`.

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

---

## 2. Weitere Themen (offen, nach der ersten Charge)

### Free-Funktionen (Reichweite & Installationen)

| ID (Vorschlag) | Funktion (laut `full_description.txt`) | Aufhänger-Idee | Hinweis |
|---|---|---|---|
| `home-office-tage` | Home-Office-Tag mit einem Tippen markieren & Arbeitsorte (Büro, Kunde, Baustelle) | „Wie viele Tage warst du dieses Jahr im Home-Office?“ | Keine Steuer-Aussagen! Passt besonders gut zum Jahresende/Jahresanfang. |
| `feiertage-bundesland` | Gesetzliche Feiertage automatisch nach Bundesland | „Neues Bundesland, andere Feiertage – rechnest du das noch selbst?“ | Einstellungen → Bundesland + Kalender/Banner. |
| `urlaub-schnelleintrag` | Urlaubs- und Krankheitstage per Schnell-Eintrag (auch mehrere Tage) + Resturlaub | „Zwei Wochen Urlaub eintragen – und direkt deinen Resturlaub sehen.“ | Zeigt Schnell-Eintrag + Resturlaub-Anzeige. |
| `widget-shortcuts` | Home-Screen-Widget & App-Icon-Shortcuts (Start/Pause/Stop ohne App öffnen) | „Morgens einstempeln, ohne die App überhaupt zu öffnen.“ | Nur Android; echtes Widget zeigen oder klar als Android-Funktion zeigen. |
| `warnungen-erinnerungen` | Erinnerungen (Start, Ende, Pause) & eigene Über-/Minusstunden-Grenze | „Schon wieder vergessen abends auszustempeln?“ | Einstellungen → Benachrichtigungen/Warnungen. |
| `pausen-timer` | Eigene Pausen live per Pausen-Timer erfassen oder nachträglich bearbeiten | „Kaffeepause oder Mittag – kurz tippen, Pause läuft mit.“ | Ergänzt `pausen`/`pausen-lang` (manuelle Pause statt Auto-Pause). |
| `kalender-nachtrag` | Vergessene Tage im Kalender nachtragen oder jederzeit bearbeiten | „Gestern vergessen zu stempeln? In Sekunden nachgetragen.“ | Tagesbericht / Kalender-Ansicht (`tagesbericht`). |
| `google-assistant` | Timer per Google Assistant starten, pausieren und beenden (Android) | „Hände voll? Stemple per Sprachbefehl ein.“ | Nur Android; klar von Premium-Sprachabfragen trennen. |
| `web-cloud-sync` | Ohne Anmeldung lokal auf dem Gerät; mit Google-Konto Cloud-Sync & Web-App (`work-time-manager.app`) | „Morgens am Handy stempeln, im Büro am PC im Browser weitersehen.“ | Kostenlos (mit Google-Konto). |
| `datenschutz-sperre` | Keine Werbung, kein Datenverkauf, App-Sperre (PIN/Fingerabdruck/Gesicht), Hell/Dunkel | „Deine Arbeitszeiten gehen niemanden etwas an.“ | Zeigt App-Sperre + Dunkelmodus (`dashboard_dunkel`). |

### Premium-Funktionen (Konversion ins Abo, immer mit `premium: true`)

| ID (Vorschlag) | Funktion (laut `full_description.txt`) | Aufhänger-Idee | Hinweis |
|---|---|---|---|
| `jahresvergleich` | Jahres-Tab mit Urlaubs-, Krankheits-, Feiertagen & Vergleich mit dem Vorjahr | „Hast du dieses Jahr mehr gearbeitet als letztes?“ | Jahres-Tab → Karte „Vergleich 2026 mit 2025“. |
| `berichte-trend` | Wochen-, Monats-, Jahresberichte & 12-Wochen-/12-Monate-Trend-Diagramme | „Wann arbeitest du eigentlich am meisten?“ | Trend-Diagramme in Insights (`Arbeitszeit je Woche` / `Überstunden im Zeitraum`). |
| `insights-wochentag` | Insights: Auswertung nach Wochentag, Startzeit-Heatmap & Dauer-Überstunden-Hinweis | „Welcher Wochentag ist dein längster Arbeitstag?“ | Insights-Tab unterhalb des Trends. |
| `wochen-reflexion` | Wochen-Reflexion: festhalten, was gut lief und was schwer war | „Freitag Feierabend – was lief diese Woche eigentlich gut?“ | Wochen-Tab → „Wochen-Reflexion“. |
| `arbeitszeit-profile` | Zusätzliches Arbeitszeit-Profil (z. B. Hauptjob & Nebenjob, eigenes Soll & Zeitkonto) | „Hauptjob und Nebenjob – und alles in einer App sauber getrennt.“ | **Wichtig:** Premium erlaubt genau **ein** zusätzliches Profil (nie „beliebig viele“ sagen!). |
| `assistant-abfragen` | Sprachabfragen per Google Assistant (Überstunden-Saldo, Resturlaub, Wochen-Trend) | „Hey Google, wie viele Überstunden habe ich?“ | Nur Android + Premium. |

### Künftige Funktionen (Teaser „Kommt bald“, ohne Datum & ohne nachgebaute Oberfläche)

| ID (Vorschlag) | Issue | Thema | Free/Premium |
|---|---|---|---|
| `teaser-kalender-export` | #275 | Arbeitszeiten in den Android-Kalender exportieren | Free |
| `teaser-widgets` | #281 | Weitere Home-Screen-Widgets | Premium |
| `teaser-pausenregeln` | #283 | Individuelle Pausenregeln | Premium |

---

## 3. Redaktionsplan (Vorschlag für den Start)

- **Frequenz:** **3 Beiträge pro Woche** (z. B. **Dienstag, Donnerstag, Samstag**), dasselbe Video zeitgleich auf **TikTok, Instagram Reels und YouTube Shorts**.
- **Empfohlene Start-Reihenfolge (erste 3 Wochen, 8 fertige Videos):**
  1. **Woche 1 (Breite Reichweite – Free):** `feierabend-rechnen` → `pausen` → `ueberstunden`
  2. **Woche 2 (Alltag + erstes Premium):** `feierabend` → `prognose` *(Premium)* → `pausen-lang`
  3. **Woche 3 (Premium-Nutzen + neue Zielgruppe):** `pdf` *(Premium)* → `teaser-projekte` *(Freelancer-Teaser)*
- **Nach Woche 3:** Zahlen der Plattformen auswerten (Wiedergabedauer, Profilklicks, Play-Console-Installationen) und die stärksten Themen variieren bzw. nächste Themen aus Abschnitt 2 nachziehen.

## 4. Checkliste beim Hochladen (von Hand)

- [ ] Fertiges MP4 aus `marketing/shorts/out/<id>.mp4` (lokal oder als Artefakt aus dem Workflow **„Video-Shorts rendern“** / `shorts.yml`) laden.
- [ ] Beitragstext & Hashtags aus `marketing/shorts/posts/de/<id>.md` übernehmen.
- [ ] **KI-Kennzeichnung** der jeweiligen Plattform aktivieren (synthetische Sprecherstimme).
- [ ] Optional dezente Hintergrundmusik direkt in der jeweiligen Plattform leise unterlegen.
- [ ] Play-Store-Link im Profil mit Kampagnen-Parameter pflegen (z. B. `…&referrer=utm_source%3Dtiktok%26utm_medium%3Dshort`) und in der Play Console unter *Nutzergewinnung* auswerten.

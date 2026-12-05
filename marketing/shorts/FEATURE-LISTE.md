# Vollständige Feature-Liste für Video-Shorts – Work Time Manager

Übersicht aller **46 videofähigen Features** der App – abgeglichen mit `fastlane/metadata/android/de-DE/full_description.txt`, den Flutter-Screens und `marketing/shorts/THEMEN.md`.

**Legende:**
- `✅` = Video fertig gerendert (ID in Klammern)
- `🆕` = noch offen, direkt aus der App renderbar
- `📱` = noch offen, benötigt echte Android-OS-Aufnahme (Gerät/Emulator)
- `⏸️` = vorerst zurückgestellt
- `\*` = bereits live in der App, vor einem Video ggf. in `full_description.txt` ergänzen

---

## Zusammenfassung (aktueller Stand)

| Bereich | Fertig (✅) | Offen App (🆕) | Offen Android-OS (📱) | Zurückgestellt (⏸️) | Gesamt |
|---|---:|---:|---:|---:|---:|
| **Free** | 25 | 0 | 2 | 1 | **28** |
| **Premium** | 14 | 0 | 0 | 0 | **14** |
| **Teaser („Kommt bald“)** | 4 | 0 | 0 | 0 | **4** |
| **Summe** | **43** | **0** | **2** | **1** | **46** |

---

## 1. Free-Funktionen (28 Themen)

### Zeiterfassung, Timer & Feierabend

| Nr. | Status | Feature | Video-ID / Idee |
|---|---|---|---|
| 1 | ✅ | Zeiterfassung mit einem Tippen (Start → sofortige Feierabendzeit) | `feierabend` |
| 2 | ✅ | Voraussichtliche Feierabendzeit live bei krummer Startzeit | `feierabend-rechnen` |
| 3 | ✅ | Feierabend „Gleitzeit-Bilanz auf 0“\* | `gleitzeit-abbau` *(Charge 4)* |
| 4 | ✅ | Offenen Vortag nachholen oder fortsetzen (`OpenEntryBanner`)\* | `offener-vortag` *(Charge 4)* |
| 5 | 📱 | Home-Screen-Widget (4 Größen) & App-Icon-Shortcuts (Android) | `widget-shortcuts` – einstempeln & pausieren, ohne die App zu öffnen |
| 6 | 📱 | Direkt-Buttons in der Erinnerungs-Benachrichtigung (Android)\* | Einstempeln, Ausstempeln oder Pause direkt aus der Notification |
| 7 | ⏸️ | Timer per Google Assistant (Android) | `google-assistant` – vorerst zurückgestellt |

### Pausen

| Nr. | Status | Feature | Video-ID / Idee |
|---|---|---|---|
| 8 | ✅ | Automatische Pause ab 6 Stunden (30 Min.) | `pausen` |
| 9 | ✅ | Automatische Pausen ab 9 Stunden (45 Min. / zwei Pausen) | `pausen-lang` |
| 10 | ✅ | Eigene Pausen live per Pausen-Timer erfassen | `pausen-timer` |
| 11 | ✅ | Pausen nachträglich eintragen, benennen & bearbeiten | `pause-nachtragen` *(Charge 4)* |

### Überstunden, Gleitzeit & Arbeitszeitmodell

| Nr. | Status | Feature | Video-ID / Idee |
|---|---|---|---|
| 12 | ✅ | Gleitzeitkonto & Live-Überstunden-Saldo | `ueberstunden` |
| 13 | ✅ | Erinnerungen an Arbeitsbeginn, Arbeitsende und Pausen | `warnungen-erinnerungen` |
| 14 | ✅ | Eigene Über- und Minusstunden-Warngrenze | `ueberstunden-grenze` *(Charge 3)* |
| 15 | ✅ | Teilzeit, 4-Tage-Woche & Schichtarbeit | `teilzeit-schicht` *(Charge 4)* |
| 16 | ✅ | Überstunden manuell anpassen\* | `ueberstunden-anpassen` *(Charge 4)* |

### Home-Office & Arbeitsorte

| Nr. | Status | Feature | Video-ID / Idee |
|---|---|---|---|
| 17 | ✅ | Home-Office-Tag mit einem Tippen markieren | `home-office-tage` |
| 18 | ✅ | Mehrere Arbeitsorte pro Tag & Dashboard-Chips (Büro, Kunde, Baustelle) | `arbeitsorte` *(Charge 3)* |

### Kalender, Urlaub, Krankheit & Feiertage

| Nr. | Status | Feature | Video-ID / Idee |
|---|---|---|---|
| 19 | ✅ | Vergessene Tage im Kalender nachtragen & jederzeit bearbeiten | `kalender-nachtrag` |
| 20 | ✅ | Resturlaub-Übersicht in den Einstellungen | `resturlaub` |
| 21 | ✅ | Gesetzliche Feiertage automatisch nach Bundesland | `feiertage-bundesland` |
| 22 | ✅ | Schnell-Eintrag für Urlaub & Krankheit (auch mehrere Tage per Drag) | `urlaub-schnelleintrag` *(Charge 4)* |
| 23 | ✅ | Feiertags-Banner im Dashboard (`Heute ist Feiertag: …`) | `feiertag-banner` *(Charge 4)* |
| 24 | ✅ | Tagesbericht unter dem Kalender | `tagesbericht-detail` *(Charge 4)* |

### Datenschutz, Sync & Design

| Nr. | Status | Feature | Video-ID / Idee |
|---|---|---|---|
| 25 | ✅ | App-Sperre (PIN, Fingerabdruck, Gesicht), keine Werbung, kein Datenverkauf | `datenschutz-sperre` |
| 26 | ✅ | Cloud-Sync mit Google-Konto & Web-App (`work-time-manager.app`) | `web-cloud-sync` *(Charge 3)* |
| 27 | ✅ | Sofort ohne Anmeldung lokal nutzbar (Gast-Modus) | `ohne-anmeldung` *(Charge 4)* |
| 28 | ✅ | Helles & dunkles Design + Deutsch/Englisch (+ 12h/24h & Zeitzone) | `design-sprache` *(Charge 4)* |

---

## 2. Premium-Funktionen (14 Themen)

*Alle Premium-Videos werden mit `premium: true` und dem Hinweis „mit Premium“ gekennzeichnet; keine Preise nennen.*

| Nr. | Status | Feature | Video-ID / Idee |
|---|---|---|---|
| 29 | ✅ | Monatsbericht (Arbeitszeit, Pausen, Überstunden & Wochenübersicht) | `berichte-uebersicht` |
| 30 | ✅ | Jahresvergleich mit dem Vorjahr (inkl. Urlaub, Krankheit, Feiertage) | `jahresvergleich` |
| 31 | ✅ | 12-Wochen- & 12-Monate-Trend-Diagramme (Arbeitszeit & Überstunden) | `trend-diagramme` |
| 32 | ✅ | Überstunden-Prognose zum Jahresende | `prognose` |
| 33 | ✅ | Insights: Auswertung nach Wochentag | `insights-wochentag` |
| 34 | ✅ | Insights: Startzeit-Heatmap | `insights-heatmap` *(Charge 3)* |
| 35 | ✅ | Wochen-Reflexion („Was lief gut? Was war schwer?“) | `wochen-reflexion` |
| 36 | ✅ | PDF-Export im Jahres-Tab (Jahresbericht, Home-Office, Urlaub & Krankheit) | `pdf` |
| 37 | ✅ | Zusätzliches Arbeitszeit-Profil (Hauptjob & Nebenjob – genau 1 Zusatzprofil) | `arbeitszeit-profile` |
| 38 | ✅ | Google Assistant Sprachabfragen auf Android (Saldo, Resturlaub, Wochen-Trend) | `assistant-abfragen` *(Charge 3)* |
| 39 | ✅ | Wochenbericht im Detail (Tagesliste KW-weise + Wochen-PDF) | `wochenbericht-detail` *(Charge 4)* |
| 40 | ✅ | Monats-PDF & Home-Office-Auswertung für den Monat | `monats-pdf` *(Charge 4)* |
| 41 | ✅ | Insights: Dauer-Überstunden-Hinweis | `dauer-ueberstunden` *(Charge 4)* |
| 42 | ✅ | Wochen-Trend-Karte (letzte Woche vs. 4-Wochen-Durchschnitt) | `wochen-trend` *(Charge 4)* |

---

## 3. Geplante Features / Teaser (4 Themen)

*Ohne Erscheinungsdatum und ohne nachgebaute Oberfläche. Nach Release werden daraus 4 vollwertige Feature-Videos.*

| Nr. | Status | Feature | Issue | Video-ID |
|---|---|---|---|---|
| 43 | ✅ | Projekte & Kunden für Freelancer | `#286` | `teaser-projekte` |
| 44 | ✅ | Export in den Android-Kalender (Free) | `#275` | `teaser-kalender-export` |
| 45 | ✅ | Weitere Home-Screen-Widgets (Premium) | `#281` | `teaser-widgets` |
| 46 | ✅ | Individuelle Pausenregeln (Premium) | `#283` | `teaser-pausenregeln` |

---

## 4. Weitere Content-Hebel (für Dauerbetrieb nach den 46 Basisthemen)

- **Hook-Varianten der stärksten Videos:** z. B. Feierabend-Rechner für Teilzeit, Gleitzeit-Freitag oder Arzttermin zwischendurch.
- **Saisonale Aufhänger:** Jahreswechsel (Jahresbericht-PDF, Vorjahresvergleich, Home-Office-Tage, neuer Urlaubsanspruch), Ostern/Mai/Sommer (Feiertage nach Bundesland, Brückentage, Resturlaub), Herbst (Überstunden-Prognose zum Jahresende).
- **Kommentar-Antworten & Release-Videos:** Echte Nutzerfragen aus den Kommentaren sowie Release-Videos zu `#275`, `#281`, `#283` und `#286`.

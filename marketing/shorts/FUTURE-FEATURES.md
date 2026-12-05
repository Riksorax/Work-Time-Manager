# Geplante Features (Future Features) – Work Time Manager

Stand: 04.12.2026 (Abgleich mit allen **21 offenen GitHub-Issues** in `Riksorax/Work-Time-Manager`).

---

## 1. Geplante Endnutzer-Features (6 Tickets)

| Issue | Priorität | Tier | Plattform | Geplant | Feature & Umfang | Shorts-Stand |
|---|---|---|---|---|---|---|
| **#286** | Hoch | **Premium** | Mobile, Web, Backend | nach 1.10 | **Projekt-/Kunden-Zeiterfassung für Freelancer (Solo):** Projekte/Kunden mit optionaler Farbe anlegen, Arbeitseinträge zuordnen, Berichte nach Projekt filtern/gruppieren *(bewusst Solo-Feature, kein Multi-User-Team)* | ✅ Teaser (`teaser-projekte`) |
| **#281** | Mittel | **Premium** | Android | nach 1.10 | **Weitere Home-Screen-Widgets:** zusätzliche Premium-Widget-Varianten über das Free-Standard-Widget (#276) hinaus (z. B. Wochenübersicht Ist/Soll + Gleitzeit-Saldo, größeres Widget mit Mini-Kalender/letzten Einträgen, konfigurierbare Kennzahlen) | ✅ Teaser (`teaser-widgets`) |
| **#580** | Mittel | **Free** *(angemeldet)* | Mobile | **Release 1.10 „Aerith“** *(ca. 2. Hälfte Jan. 2027)* | **Offline-Lesbarkeit für angemeldete Nutzer:** Dashboard & Berichte zeigen ohne Netz / im Flugmodus die zuletzt geladenen Einträge mit Hinweis und laden bei wiederkehrender Verbindung automatisch nach | 🆕 noch kein Video |
| **#283** | Niedrig | **Premium** | Mobile, Web, Backend | nach 1.10 | **Individuelle Pausenregeln:** eigene Schwellenwerte und Pausendauern statt festem 30-Min./6h- & 45-Min./9h-Standard (z. B. für Tarifverträge oder betriebliche Regelungen) | ✅ Teaser (`teaser-pausenregeln`) |
| **#275** | Niedrig | **Free** | Android | nach 1.10 | **Kalender-Export (Android):** erfasste Arbeitszeiten automatisch oder manuell als Einträge in den Android-Systemkalender schreiben (Updates statt Duplikate; kein Import) | ✅ Teaser (`teaser-kalender-export`) |
| **#381** | Niedrig | **Free** | Mobile, Web, Backend | nach 1.10 | **Timer über Mitternacht automatisch teilen:** für Nachtschichten – laufender Timer wird um 00:00 sauber in zwei Tages-Einträge (Tag 1 bis 00:00, Tag 2 ab 00:00) aufgeteilt, ohne dass der Timer abbricht | 🆕 noch kein Video *(stark für Zielgruppe Schichtarbeit)* |

### Bonus aus Release 1.10 „Aerith“ (#586)
- **Insights in der Web-App (#537 / PR #590):** Im Code bereits umgesetzt und geht mit Release 1.10 live – guter Kandidat für ein Release-Short sobald 1.10 draußen ist.

---

## 2. Kurzüberblick: übrige 15 offene Tickets (Technik & Pflege)

Diese Tickets sind keine eigenständigen neuen Endnutzer-Features für Feature-Videos, gehören aber zum offenen Backlog:

- **Release 1.10 „Aerith“ & Architektur/Performance (7):**
  - `#586` – Release 1.10 „Aerith“: Plan und Reihenfolge
  - `#536` – Gleitzeit-Saldo im Backend berechnen statt in den Clients
  - `#597` – Einstellungen zuverlässig an das Backend speichern
  - `#596` – Schnellerer App-Kaltstart (Messung & Behebung)
  - `#589` – Lokalen Firestore-Cache beim Kontolöschen leeren
  - `#598` – Lokale Insights-/Home-Office-Rechnung für Gäste entfernen
  - `#599` – Trend zeigt offline „Keine Verbindung“ statt allgemeinem Fehler
- **UI, Gerätetest & Branding (3):**
  - `#437` – Logo überarbeiten (SVG-Master als Single Source of Truth)
  - `#468` – Android 15 Edge-to-Edge *(im Code umgesetzt, nur Gerätetest offen)*
  - `#591` – Kontrast roter Fehler-Snackbars im dunklen Design
- **Tests & Marketing (3):**
  - `#391`, `#392` – Web-Test-Stabilität (Vite-SSR / Fake-Timer)
  - `#575` – Video-Shorts (Deutsch): Pipeline und Videos
- **Monitoring-Bugs (2):**
  - `#601`, `#602` – Uptime-Kuma: `api.work-time-manager.app`

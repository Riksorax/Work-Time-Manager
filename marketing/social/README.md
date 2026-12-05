# Social-Media-Kanäle & Kanalbilder – Work Time Manager (#575)

Übersicht der aktiven Kurzvideo-Kanäle, Kanalgrafiken und Profil-Links für **Work Time Manager**.
Redaktionsplan und Buffer-Planungsstand: `marketing/shorts/THEMEN.md`.

## 1. Aktive Kanäle

| Plattform | Kanal / Handle | Profilbild | Banner |
|---|---|---|---|
| **YouTube** | `Work Time Manager` | `store/icon-512.png` (512 × 512 px) | `marketing/social/youtube-banner-2560x1440.png` (2560 × 1440 px) |
| **Instagram** | `@work_time_manager` (Business) | `store/icon-512.png` (512 × 512 px) | – |
| **TikTok** | `@work_time_manager` | `store/icon-512.png` (512 × 512 px) | – |

- **Quelle des Profilbilds:** `branding/src/icon-store.svg` → automatisch exportiert nach `store/icon-512.png` (`branding/export.mjs`).
- **Quelle des YouTube-Banners:** `marketing/social/youtube-banner.svg` (2560 × 1440 px, Safe Zone 1235 × 338 px mittig für Mobile & Desktop, Farben & Logo gemäß `branding/`).

## 2. Profil-Links & UTM-Tracking

Links auf Instagram und YouTube über die jeweiligen eigenen Link-Felder pflegen (nicht im normalen Bio-Text). Auf TikTok ist ein klickbares Website-Feld erst ab 1.000 Followern oder mit verifiziertem Business-Konto verfügbar; bis dahin `work-time-manager.app` als Klartext in die 80-Zeichen-Bio aufnehmen.

- **YouTube:** `https://play.google.com/store/apps/details?id=app.work_time_manager&referrer=utm_source%3Dyoutube%26utm_medium%3Dshort` (+ optional `https://work-time-manager.app`)
- **Instagram:** `https://play.google.com/store/apps/details?id=app.work_time_manager&referrer=utm_source%3Dinstagram%26utm_medium%3Dshort` (+ `https://work-time-manager.app`)
- **TikTok:** `https://play.google.com/store/apps/details?id=app.work_time_manager&referrer=utm_source%3Dtiktok%26utm_medium%3Dshort` (sobald Website-Feld frei ist; bis dahin `work-time-manager.app` in der Bio)

## 3. Veröffentlichung & Automatisierung

- **Planungstool:** Buffer (Free-Plan: 3 Kanäle, max. **10 geplante Posts pro Kanal** gleichzeitig → Planung in **9er-Batches** mit 1 Reserve-Slot pro Kanal).
- **Video-Quelle für Buffer:** Öffentliches GitHub-Pre-Release `shorts-media-v1` (`--prerelease --latest=false`), das alle fertigen MP4s bereitstellt (MP4s aus `marketing/shorts/out/` werden nicht ins Git-Repo eingecheckt).
- **Pflicht-Einstellungen je Post:** `isAiGenerated: true` (synthetische Qwen3-TTS-Stimme), `mode: customScheduled`, `schedulingType: automatic`, Zeitzone `Europe/Berlin`, YouTube `type: short` (`categoryId: "28"`, `madeForKids: false`, `privacy: "public"`), Instagram `type: reel` (`shouldShareToFeed: true`), TikTok `type: post`.
- **Datenschutz:** Keine privaten E-Mail-Adressen und keine internen Buffer-Organisations-, Kanal- oder Google-Drive-IDs ins öffentliche Repo schreiben (Agenten lesen sie bei Bedarf live über `buffer` bzw. `gdrive`).

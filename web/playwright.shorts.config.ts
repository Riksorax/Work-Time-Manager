import { defineConfig } from '@playwright/test';
import base from './playwright.config';

/**
 * Aufnahme der Web-App für die Kurzvideos (#575), kein Test und nicht Teil der CI. Aufruf aus `web/`
 * (braucht Java für den Firestore-Emulator, `ffmpeg` im PATH und Google Chrome):
 *
 *   E2E_EMULATORS=1 npx playwright test -c playwright.shorts.config.ts
 */
export default defineConfig({
  ...base,
  testDir: './tool/shorts',
  retries: 0,
  timeout: 120_000,
  projects: [{
    name: 'shorts',
    use: {
      channel: 'chrome',
      // 1080 × 1920 Pixel wie die Aufnahmen der App.
      viewport: { width: 540, height: 960 },
      deviceScaleFactor: 2,
      launchOptions: { args: ['--lang=de-DE'] },
    },
  }],
});

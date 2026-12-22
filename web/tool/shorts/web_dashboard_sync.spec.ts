import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { EMULATORS_ENABLED, expect, fsSet, test } from '../../e2e/account';

/**
 * Bildfolge `web_dashboard_sync` (#575, Video `web-cloud-sync`): das Dashboard der echten Web-App, angemeldet
 * (Firebase-Emulatoren), mit laufendem Tag wie in den Aufnahmen der Flutter-App. Je Sekunde ein Bild, der Timer
 * zählt sichtbar weiter.
 */
const OUT = '../marketing/shorts/frames/de/web_dashboard_sync';
const FPS = 30;
const SEKUNDEN = 7;
const at = (time: string) => new Date(`2026-11-11T${time}+01:00`);

test('web_dashboard_sync', async ({ page, account }) => {
  test.skip(!EMULATORS_ENABLED, 'braucht E2E_EMULATORS=1');
  const { uid } = account.user;
  await fsSet(`users/${uid}/settings/current`, {
    weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5], showWorkLocationOnDashboard: true, showHomeOfficeOnDashboard: true,
  });
  await fsSet(`users/${uid}/overtime/balance`, { minutes: 19 * 60 + 17, lastUpdated: at('00:00:00') });
  await fsSet(`users/${uid}/work_entries/2026-11`, { days: { '11': {
    date: at('00:00:00'), workStart: at('07:52:00'), workEnd: null, type: 'work', isManuallyEntered: false,
    manualOvertimeMinutes: null, description: null, isHomeOffice: true, workLocations: ['Büro', 'Kunde'],
    breaks: [{ id: 'b0', name: 'Mittagspause', isAutomatic: false, start: at('12:10:00'), end: at('12:40:00') }],
  } } });

  await page.clock.install({ time: at('16:39:00') });
  await account.signIn();
  await expect(page.getByText('Mittagspause')).toBeVisible();
  // Angemeldet: Der Punkt „Anmelden“ in der Navigation ist weg.
  await expect(page.locator('.bottom-nav-item')).toHaveCount(3);
  await page.evaluate(() => document.fonts.ready);
  await page.clock.pauseAt(at('16:40:01'));
  await expect(page.getByText('08:18:01')).toBeVisible();
  await expect(page.getByText('+19:35')).toBeVisible();

  const dir = mkdtempSync(join(tmpdir(), 'shorts_web_'));
  try {
    for (let s = 1; s <= SEKUNDEN; s++) {
      if (s > 1) await page.clock.runFor(1000);
      await expect(page.getByText(`08:18:0${s}`)).toBeVisible();
      await page.screenshot({ path: join(dir, `${s}.png`) });
    }
    // Farben ausdrücklich nach BT.709, wie in mobile/tool/shorts_sequences.
    execFileSync(process.env['FFMPEG'] ?? 'ffmpeg', [
      '-y', '-loglevel', 'error', '-framerate', '1', '-i', join(dir, '%d.png'), '-an',
      '-vf', `fps=${FPS},scale=out_color_matrix=bt709:out_range=tv,format=yuv420p`,
      '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-color_range', 'tv',
      '-c:v', 'libx264', '-crf', '14', '-preset', 'slow', '-movflags', '+faststart', `${OUT}.mp4`,
    ]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  writeFileSync(`${OUT}.json`, `${JSON.stringify({ fps: FPS, bilder: SEKUNDEN * FPS, marken: {}, ausschnitte: {} }, null, 2)}\n`);
});

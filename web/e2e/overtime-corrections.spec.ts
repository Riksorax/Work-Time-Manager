import { AxeBuilder } from '@axe-core/playwright';
import { Page } from '@playwright/test';
import { expect, gotoReady, seedPreferences, test } from './fixtures';
import { freezeTime, seedEntries, workDay } from './seed';

/**
 * Korrektur-Oberfläche des Gleitzeit-Saldos (#536, W4) ohne Konto: Gast im Ledger-Modus (ab dem Stichtag 2027-01-01 stellt
 * der erste Saldo-Abruf lokal um). „Saldo anpassen“ bucht eine Korrektur im Gast-Ledger, die Liste in den Einstellungen
 * zeigt und löscht sie; der Saldo im Dashboard folgt. Gegenprobe: Gast vor dem Stichtag sieht den alten Dialog ohne Liste.
 */

const LEDGER_NOW = new Date('2027-01-13T15:00:00+01:00');

async function openAdjust(page: Page): Promise<void> {
  await page.getByRole('button', { name: 'Überstunden oder Minusstunden manuell anpassen' }).click();
  await expect(page.getByRole('dialog')).toBeVisible();
}

test.describe('Korrekturbuchungen (Gast im Ledger)', () => {
  test.beforeEach(async ({ page }) => {
    await seedPreferences(page, 'de', 'light');
    await freezeTime(page, LEDGER_NOW);
    await seedEntries(page, [workDay('2027-01-11'), workDay('2027-01-12')]);
  });

  test('buchen, in der Liste sehen, im Dashboard sehen, löschen', async ({ page }) => {
    await gotoReady(page, '/settings');
    const section = page.getByRole('region', { name: 'Gleitzeit-Bilanz' });
    await expect(section.getByText('Noch keine Korrekturen.', { exact: false })).toBeVisible();

    await openAdjust(page);
    const dialog = page.getByRole('dialog');
    await expect(dialog.getByRole('heading', { name: 'Gleitzeit-Saldo anpassen' })).toBeVisible();
    await dialog.getByRole('spinbutton', { name: 'Stunden', exact: true }).fill('2');
    await dialog.getByRole('spinbutton', { name: 'Minuten', exact: true }).fill('30');
    await dialog.getByLabel('Notiz (optional)').fill('Abgleich mit HR');
    await dialog.getByRole('button', { name: 'Speichern' }).click();
    await expect(dialog).toBeHidden();
    await expect(page.getByText('Korrektur gebucht')).toBeVisible();

    await expect(section.locator('.overtime-value')).toHaveText('+02:30');
    const row = section.locator('li.correction');
    await expect(row).toHaveCount(1);
    await expect(row).toContainText('13.01.2027');
    await expect(row).toContainText('+2:30 h');
    await expect(row).toContainText('Abgleich mit HR');

    // Gleicher Zielwert noch einmal: Differenz 0, nichts gebucht
    await openAdjust(page);
    await page.getByRole('dialog').getByRole('button', { name: 'Speichern' }).click();
    await expect(page.getByText('Saldo unverändert')).toBeVisible();
    await expect(row).toHaveCount(1);

    await gotoReady(page, '/dashboard');
    const adjust = page.locator('.adjust-btn');
    await expect(adjust).toBeEnabled();
    await expect(page.locator('.stat-row').filter({ hasText: 'Gesamtüberstunden' })).toContainText('+02:30');

    await gotoReady(page, '/settings');
    await section.getByRole('button', { name: /Korrektur vom 13\.01\.2027 über \+2:30 Stunden löschen/ }).click();
    const confirm = page.getByRole('dialog');
    await expect(confirm.getByRole('heading', { name: 'Korrektur löschen?' })).toBeVisible();
    await confirm.getByRole('button', { name: 'Löschen' }).click();
    await expect(page.getByText('Korrektur gelöscht')).toBeVisible();
    await expect(section.locator('li.correction')).toHaveCount(0);
    await expect(section.getByText('Noch keine Korrekturen.', { exact: false })).toBeVisible();
    await expect(section.locator('.overtime-value')).toHaveText('+00:00');
  });

  test('im Dashboard buchen: Saldo der Antwort sofort sichtbar', async ({ page }) => {
    await gotoReady(page, '/dashboard');
    const adjust = page.locator('.adjust-btn');
    await expect(adjust).toBeEnabled();
    await adjust.click();
    const dialog = page.getByRole('dialog');
    await dialog.getByRole('button', { name: 'Minusstunden (negativ)' }).click();
    await dialog.getByRole('spinbutton', { name: 'Stunden', exact: true }).fill('1');
    await dialog.getByRole('spinbutton', { name: 'Minuten', exact: true }).fill('15');
    await dialog.getByRole('button', { name: 'Speichern' }).click();
    await expect(dialog).toBeHidden();
    await expect(page.locator('.stat-row').filter({ hasText: 'Gesamtüberstunden' })).toContainText('-01:15');
  });

  test('zu großer Zielwert: Fehler am Feld, Dialog bleibt offen; axe ohne Befund', async ({ page, browserName }) => {
    await gotoReady(page, '/settings');
    await openAdjust(page);
    const dialog = page.getByRole('dialog');
    await dialog.getByRole('spinbutton', { name: 'Stunden', exact: true }).fill('1666');
    await dialog.getByRole('spinbutton', { name: 'Minuten', exact: true }).fill('41');
    await dialog.getByRole('button', { name: 'Speichern' }).click();
    await expect(dialog.locator('mat-error')).toContainText('Zu groß');
    await expect(dialog).toBeVisible();
    if (browserName === 'chromium') {
      const result = await new AxeBuilder({ page }).include('[role="dialog"]').withTags(['wcag2a', 'wcag2aa']).analyze();
      expect(result.violations.filter(v => v.impact === 'serious' || v.impact === 'critical')).toEqual([]);
    }
    await page.keyboard.press('Escape');
    await expect(dialog).toBeHidden();
  });
});

test.describe('Gegenprobe legacy (Gast vor dem Stichtag)', () => {
  test('alter Dialog ohne Notiz, keine Korrekturliste', async ({ page }) => {
    await seedPreferences(page, 'de', 'light');
    await freezeTime(page, new Date('2026-12-10T15:00:00+01:00'));
    await gotoReady(page, '/settings');
    await openAdjust(page);
    const dialog = page.getByRole('dialog');
    await expect(dialog.getByRole('heading', { name: 'Überstunden / Minusstunden' })).toBeVisible();
    await expect(dialog.getByLabel('Notiz (optional)')).toHaveCount(0);
    await dialog.getByRole('spinbutton', { name: 'Stunden', exact: true }).fill('3');
    await dialog.getByRole('button', { name: 'Speichern' }).click();
    await expect(page.getByText('Gleitzeit-Bilanz gespeichert')).toBeVisible();
    await expect(page.locator('app-overtime-corrections-list')).toHaveCount(0);
    await expect(page.locator('.overtime-value')).toHaveText('+03:00');
  });
});

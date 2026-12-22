import assert from 'node:assert/strict';
import test from 'node:test';
import { aehnlichkeit, berechneVorrat, lesePlan, pruefeFreigabe, pruefeTechnik, vergleicheTon } from '../lib/pruefung.mjs';

const GUT = { breite: 1080, hoehe: 1920, fps: 30, pixel: 'yuv420p', ton: 'aac', rate: 48000, sekunden: 12.4, lufs: -14.1 };

test('Ton: Schreibweise zählt nicht, fehlende Wörter schon', () => {
  assert.equal(aehnlichkeit('Work Time Manager.', 'Worktime Manager'), 1);
  const saetze = [{ text: 'Um 18:00 Uhr.', sprechtext: 'Um achtzehn Uhr.' }];
  assert.equal(vergleicheTon(saetze, 'Um achtzehn Uhr'), 1);
  assert.ok(vergleicheTon([{ text: 'Die App erinnert dich pünktlich.', sprechtext: 'Die App erinnert dich pünktlich.' }], 'Die App erinnert') < 0.9);
});

test('Technik: gutes Video ohne Befund, Länge und Lautheit werden gemeldet', () => {
  assert.deepEqual(pruefeTechnik(GUT), []);
  assert.equal(pruefeTechnik({ ...GUT, sekunden: 15.4, lufs: -16 }).length, 2);
  assert.equal(pruefeTechnik({ ...GUT, lufs: NaN }).length, 1);
});

test('Plan: liest nur Zeilen der Planungstabelle', () => {
  const text = '| 1 | `pausen` | Free |\n| 8 | Di, 22.12.2026 · 18:00 | `pdf` | Premium | in Buffer geplant |\n';
  assert.deepEqual(lesePlan(text), [{ id: 'pdf', datum: '2026-12-22' }]);
});

test('Vorrat: 27 Videos ab Di 12.01.2027 reichen bis Di 16.03.2027', () => {
  const plan = [{ id: 'a', datum: '2027-01-12' }];
  assert.deepEqual(berechneVorrat({ plan, offen: 27, heute: '2026-12-22' }), { bis: '2027-03-16', reichtTage: 84, nachproduzieren: false });
  // Am 01.02. mit 11 weiteren geplanten Videos: gleiches Ende, aber unter der Schwelle.
  assert.deepEqual(berechneVorrat({ plan: [{ id: 'b', datum: '2027-02-07' }], offen: 16, heute: '2027-02-01' }), { bis: '2027-03-16', reichtTage: 43, nachproduzieren: true });
  assert.equal(berechneVorrat({ plan, offen: 0, heute: '2027-02-01' }).reichtTage, 0);
});

test('Freigabe: nur geprüft, unverändert und mit gleicher Fassung im Release', () => {
  const bericht = { sha256: 'a', technik: [] };
  assert.deepEqual(pruefeFreigabe({ sha256: 'a', bericht, releaseDigest: 'sha256:a' }), []);
  assert.equal(pruefeFreigabe({ sha256: 'b', bericht, releaseDigest: 'sha256:a' }).length, 2);
  assert.equal(pruefeFreigabe({ sha256: 'a', bericht: undefined, releaseDigest: undefined }).length, 2);
  assert.equal(pruefeFreigabe({ sha256: 'a', bericht: { sha256: 'a', technik: ['x'] }, releaseDigest: 'sha256:a' }).length, 1);
});

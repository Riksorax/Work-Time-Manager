// Zugriff auf Videobeschreibungen, Planungstabelle und Freigaben.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { lesePlan } from './pruefung.mjs';

const WURZEL = path.join(import.meta.dirname, '..');
export const FREIGABEN = path.join(WURZEL, 'freigaben.json');

/** Alle Video-IDs außer dem Probevideo. */
export const alleIds = () => fs.readdirSync(path.join(WURZEL, 'videos', 'de')).filter((d) => d.endsWith('.yaml') && d !== 'probe.yaml').map((d) => d.slice(0, -5));
export const liesPlan = () => lesePlan(fs.readFileSync(path.join(WURZEL, 'THEMEN.md'), 'utf8'));
export const liesFreigaben = () => (fs.existsSync(FREIGABEN) ? JSON.parse(fs.readFileSync(FREIGABEN, 'utf8')) : {});
export const pruefsumme = (datei) => crypto.createHash('sha256').update(fs.readFileSync(datei)).digest('hex');
export const liesBericht = (id) => {
  const datei = path.join(WURZEL, 'out', id, 'pruefung', 'bericht.json');
  return fs.existsSync(datei) ? JSON.parse(fs.readFileSync(datei, 'utf8')) : undefined;
};

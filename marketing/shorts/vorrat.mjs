// Wie lange reichen die Videos noch? `npm run vorrat`. Unter 45 Tagen beginnt die nächste Charge.
import { alleIds, liesFreigaben, liesPlan } from './lib/bestand.mjs';
import { berechneVorrat } from './lib/pruefung.mjs';

const SAISON = ['feiertag-banner']; // zählt nicht zum festen Takt
const plan = liesPlan();
const geplant = new Set(plan.map((p) => p.id));
const offen = alleIds().filter((id) => !geplant.has(id) && !SAISON.includes(id));
const freigaben = liesFreigaben();
const ohne = offen.filter((id) => !freigaben[id]);
const v = berechneVorrat({ plan, offen: offen.length, heute: new Date().toLocaleDateString('sv-SE', { timeZone: 'Europe/Berlin' }) });
console.log(`Noch nicht geplant: ${offen.length} Videos, davon freigegeben: ${offen.length - ohne.length}`);
console.log(`Vorrat reicht bis ${v.bis} (${v.reichtTage} Tage)`);
console.log(v.nachproduzieren ? 'JETZT nächste Charge starten (CLAUDE.md, „Nächste Charge“)' : 'Keine neue Charge nötig');

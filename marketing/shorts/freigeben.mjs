// Sammelfreigabe einer Charge. `npm run freigabe-seite -- <ids> | --offen` baut die Ansicht für den Inhaber
// (out/freigabe.html). Erst nach dem ausdrücklichen OK des Inhabers: `npm run freigeben -- <ids> | --offen
// [--ausser id,id]`. Die Freigabe gilt für genau diese Datei (Prüfsumme) und steht in freigaben.json.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { FREIGABEN, alleIds, liesBericht, liesFreigaben, liesPlan, pruefsumme } from './lib/bestand.mjs';
import { pruefeFreigabe } from './lib/pruefung.mjs';

const OUT = path.join(import.meta.dirname, 'out');
const args = process.argv.slice(2);
const seite = args.includes('--seite');
const ausserAb = args.indexOf('--ausser');
const ausser = new Set(ausserAb >= 0 ? (args[ausserAb + 1] ?? '').split(',') : []);
const geplant = new Set(liesPlan().map((p) => p.id));
const genannt = args.filter((a, i) => !a.startsWith('--') && !(ausserAb >= 0 && i === ausserAb + 1));
const ids = (args.includes('--offen') ? alleIds().filter((id) => !geplant.has(id)) : genannt).filter((id) => !ausser.has(id));
const unbekannt = [...ids, ...ausser].filter((id) => !alleIds().includes(id));
if (!ids.length || unbekannt.length) {
  console.error(unbekannt.length ? `Unbekannte Video-ID: ${unbekannt.join(', ')}` : 'Aufruf: npm run freigeben -- <ids> | --offen [--ausser id,id]');
  process.exit(1);
}

if (seite) {
  const h = (t) => String(t).replace(/[&<>"]/g, (z) => `&#${z.charCodeAt(0)};`);
  const karten = ids.map((id) => {
    const b = liesBericht(id);
    const hinweise = [...(b?.technik ?? ['noch nicht geprüft']), ...(b?.ton?.auffaellig ? [`Gehört: ${b.ton.gehoert}`] : []), ...(b?.gemini?.befunde ?? []).map((f) => `${f.zeit} ${f.befund}`)];
    return `<article><h2>${h(id)}</h2><video controls preload="metadata" src="${h(id)}.mp4"></video>${hinweise.length ? `<details><summary>${hinweise.length} Hinweis(e) der Prüfung</summary><ul>${hinweise.map((t) => `<li>${h(t)}</li>`).join('')}</ul></details>` : '<p>Keine Hinweise</p>'}</article>`;
  });
  fs.writeFileSync(path.join(OUT, 'freigabe.html'), `<!doctype html><html lang="de"><meta charset="utf-8"><title>Sammelfreigabe Shorts</title><style>body{font:16px system-ui;margin:24px;background:#f4f6fa;color:#14202e}main{display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:20px}article{background:#fff;border-radius:12px;padding:14px}h2{font-size:16px;margin:0 0 8px}video{width:100%;aspect-ratio:9/16;border-radius:8px;background:#000}ul{padding-left:18px}</style><h1>Sammelfreigabe: ${ids.length} Videos</h1><main>${karten.join('\n')}</main></html>\n`);
  console.log(path.join(OUT, 'freigabe.html'));
  process.exit(0);
}

const release = JSON.parse(execFileSync('gh', ['api', 'repos/Riksorax/Work-Time-Manager/releases/tags/shorts-media-v1'], { encoding: 'utf8', maxBuffer: 1 << 24 }));
const digest = new Map(release.assets.map((a) => [a.name, a.digest]));
const freigaben = liesFreigaben();
let abgelehnt = 0;
for (const id of ids) {
  const sha256 = pruefsumme(path.join(OUT, `${id}.mp4`));
  const gruende = pruefeFreigabe({ sha256, bericht: liesBericht(id), releaseDigest: digest.get(`${id}.mp4`) });
  if (gruende.length) {
    abgelehnt += 1;
    delete freigaben[id];
    console.log(`NICHT freigegeben: ${id} (${gruende.join('; ')})`);
  } else {
    freigaben[id] = { sha256, am: new Date().toISOString().slice(0, 10) };
    console.log(`freigegeben: ${id}`);
  }
}
fs.writeFileSync(FREIGABEN, `${JSON.stringify(Object.fromEntries(Object.entries(freigaben).sort(([a], [b]) => a.localeCompare(b))), null, 1)}\n`);
if (abgelehnt) process.exitCode = 1;

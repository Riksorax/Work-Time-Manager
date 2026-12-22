// Prüfung, Freigabe und Vorrat der fertigen Videos. Reine Funktionen (ohne Dateien und Programme),
// die Befehle dazu stehen in pruefen.mjs, freigeben.mjs und vorrat.mjs.

const nurZeichen = (text) => text.toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');

/** Ähnlichkeit zweier Texte von 0 bis 1 (Levenshtein), ohne Leer- und Satzzeichen und Großschreibung. */
export function aehnlichkeit(a, b) {
  const x = nurZeichen(a);
  const y = nurZeichen(b);
  if (!x.length && !y.length) return 1;
  let zeile = Array.from({ length: y.length + 1 }, (_, i) => i);
  for (let i = 1; i <= x.length; i++) {
    const neu = [i];
    for (let j = 1; j <= y.length; j++) neu[j] = Math.min(zeile[j] + 1, neu[j - 1] + 1, zeile[j - 1] + (x[i - 1] === y[j - 1] ? 0 : 1));
    zeile = neu;
  }
  return 1 - zeile[y.length] / Math.max(x.length, y.length);
}

/** Vergleicht das Gehörte mit Schrift- und Sprechfassung (die Erkennung schreibt Zahlen mal so, mal so). */
export function vergleicheTon(saetze, gehoert) {
  const fassungen = ['text', 'sprechtext'].map((feld) => saetze.map((s) => s[feld]).join(' '));
  return Math.max(...fassungen.map((soll) => aehnlichkeit(soll, gehoert)));
}

/** Verstöße gegen die technischen Vorgaben (CLAUDE.md, Kriterium 2 und „Messwerte“); leer = in Ordnung. */
export function pruefeTechnik({ breite, hoehe, fps, pixel, ton, rate, sekunden, lufs }, zielLufs = -14) {
  const fehler = [];
  if (breite !== 1080 || hoehe !== 1920) fehler.push(`Maße ${breite} × ${hoehe} statt 1080 × 1920`);
  if (fps !== 30) fehler.push(`${fps} Bilder/s statt 30`);
  if (!['yuv420p', 'yuvj420p'].includes(pixel)) fehler.push(`Pixelformat ${pixel} statt yuv420p`);
  if (ton !== 'aac' || rate !== 48000) fehler.push(`Ton ${ton} ${rate} Hz statt AAC 48000 Hz`);
  if (!(sekunden >= 11 && sekunden <= 15)) fehler.push(`Länge ${sekunden.toFixed(2)} s, erlaubt sind 11 bis 15 s`);
  if (!(Math.abs(lufs - zielLufs) <= 0.5)) fehler.push(`Lautheit ${lufs} LUFS statt ${zielLufs}`);
  return fehler;
}

/** Zeilen der Planungstabelle in THEMEN.md: `| 8 | Di, 22.12.2026 · 18:00 | `pdf` | …`. */
export function lesePlan(themen) {
  return [...themen.matchAll(/^\|\s*\d+\s*\|\s*\w{2}, (\d{2})\.(\d{2})\.(\d{4}) · [\d:]+\s*\|\s*`([a-z0-9-]+)`/gm)]
    .map(([, tag, monat, jahr, id]) => ({ id, datum: `${jahr}-${monat}-${tag}` }));
}

const tage = (iso) => Date.parse(`${iso}T00:00:00Z`) / 86400000;
const POSTTAGE = [0, 2, 4]; // Sonntag, Dienstag, Donnerstag

/** Reichweite des Vorrats: letzter Termin, wenn alle offenen Videos im festen Takt laufen (ohne Feiertagslücken). */
export function berechneVorrat({ plan, offen, heute, schwelleTage = 45 }) {
  let tag = Math.max(tage(heute), ...plan.map((p) => tage(p.datum)));
  for (let rest = offen; rest > 0; ) {
    tag += 1;
    if (POSTTAGE.includes(new Date(tag * 86400000).getUTCDay())) rest -= 1;
  }
  const reichtTage = tag - tage(heute);
  return { bis: new Date(tag * 86400000).toISOString().slice(0, 10), reichtTage, nachproduzieren: reichtTage < schwelleTage };
}

/** Gründe, aus denen ein Video nicht freigegeben werden darf; leer = Freigabe möglich. */
export function pruefeFreigabe({ sha256, bericht, releaseDigest }) {
  const gruende = [];
  if (!bericht) gruende.push('noch nicht geprüft (npm run pruefen -- <id>)');
  else if (bericht.sha256 !== sha256) gruende.push('seit der Prüfung neu gerendert');
  else if (bericht.technik.length) gruende.push(...bericht.technik);
  if (releaseDigest !== `sha256:${sha256}`) gruende.push(releaseDigest ? 'Release shorts-media-v1 enthält eine andere Fassung' : 'fehlt im Release shorts-media-v1');
  return gruende;
}

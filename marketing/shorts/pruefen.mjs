// Prüft fertige Videos: `npm run pruefen -- <id> [<id> …]`, `--offen` für alle noch nicht geplanten,
// `--ohne-gemini` ohne Bildprüfung. Ergebnis je Video: out/<id>/pruefung/bericht.json + bogen.png.
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';
import { alleIds, liesPlan, pruefsumme } from './lib/bestand.mjs';
import { pruefeTechnik, vergleicheTon } from './lib/pruefung.mjs';
import { messeLautheit } from './lib/ton.mjs';

const starte = promisify(execFile);
const HIER = import.meta.dirname;
const OUT = path.join(HIER, 'out');
const args = process.argv.slice(2);
const ohneGemini = args.includes('--ohne-gemini');
const geplant = new Set(liesPlan().map((p) => p.id));
const ids = args.includes('--offen') ? alleIds().filter((id) => !geplant.has(id)) : args.filter((a) => !a.startsWith('--'));
if (!ids.length) {
  console.error('Aufruf: npm run pruefen -- <id> [<id> …] | --offen [--ohne-gemini]');
  process.exit(1);
}

/** Höchstens `n` Aufträge gleichzeitig. */
async function parallel(liste, n, auftrag) {
  const rest = [...liste];
  await Promise.all(Array.from({ length: n }, async () => {
    while (rest.length) await auftrag(rest.shift());
  }));
}

const ordner = (id) => path.join(OUT, id, 'pruefung');
const mp4 = (id) => path.join(OUT, `${id}.mp4`);
const dauer = (id) => JSON.parse(fs.readFileSync(path.join(OUT, id, 'stimme', 'dauer.json'), 'utf8'));
const berichte = new Map();

async function messe(id) {
  fs.mkdirSync(ordner(id), { recursive: true });
  const { stdout } = await starte('ffprobe', ['-v', 'error', '-show_entries', 'stream=codec_type,codec_name,width,height,r_frame_rate,pix_fmt,sample_rate:format=duration', '-of', 'json', mp4(id)]);
  const { streams, format } = JSON.parse(stdout);
  const bild = streams.find((s) => s.codec_type === 'video');
  const ton = streams.find((s) => s.codec_type === 'audio');
  const [z, n] = bild.r_frame_rate.split('/').map(Number);
  const { lufs } = await messeLautheit(mp4(id));
  const messwerte = { breite: bild.width, hoehe: bild.height, fps: z / n, pixel: bild.pix_fmt, ton: ton?.codec_name, rate: Number(ton?.sample_rate), sekunden: Number(format.duration), lufs };
  await starte('ffmpeg', ['-v', 'error', '-y', '-i', mp4(id), '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', path.join(ordner(id), 'ton16k.wav')]);
  await starte('ffmpeg', ['-v', 'error', '-y', '-i', mp4(id), '-vf', 'fps=2,scale=270:-1,tile=8x4', '-frames:v', '1', path.join(ordner(id), 'bogen.png')]);
  berichte.set(id, { id, sha256: pruefsumme(mp4(id)), am: new Date().toISOString(), messwerte, technik: pruefeTechnik(messwerte) });
}

async function hoere(liste) {
  const python = process.env.SHORTS_PRUEF_PYTHON || [['Scripts', 'python.exe'], ['bin', 'python']].map((t) => path.join(HIER, 'tts', '.venv-pruefen', ...t)).find((p) => fs.existsSync(p));
  if (!python) throw new Error('tts/.venv-pruefen fehlt (Einrichtung: README.md, „Prüfen und Freigeben“)');
  const { stdout } = await starte(python, [path.join(HIER, 'tts', 'hoeren.py'), ...liste.map((id) => path.join(ordner(id), 'ton16k.wav'))], { maxBuffer: 1 << 24 });
  const zeilen = stdout.trim().split(/\r?\n/).map((z) => JSON.parse(z));
  liste.forEach((id, i) => {
    const wert = vergleicheTon(dauer(id).saetze, zeilen[i].text);
    berichte.get(id).ton = { aehnlichkeit: Number(wert.toFixed(3)), gehoert: zeilen[i].text, auffaellig: wert < 0.9 };
  });
}

const auftrag = (id) => `Prüfe das Video ${id}.mp4 (Hochkant-Short einer Arbeitszeit-App, nur ansehen, Ton nicht beurteilen). Gesprochen wird: „${dauer(id).saetze.map((s) => s.text).join(' ')}“
Melde nur klare Fehler, höchstens 5:
1. antwort_passt_nicht: Das blaue Schild beantwortet die Frage auf der dunklen Platte nicht.
2. widerspruch_bild_text: Frage oder Sprechtext widersprechen sichtbaren Werten der App.
3. text_angeschnitten: Am Rand der dunklen Platte oder des Schilds ragt eine halbe Textzeile hervor, während es ruhig steht.
4. rote_zahl_verdeckt: Das Schild verdeckt eine rote Zahl.
5. unlesbar: Wichtiger Text ist auf dem Handy nicht lesbar.
Gewollt und kein Fehler: leicht durchscheinender Text hinter der Platte, rote Zahlen in der App, Premium-Kennzeichen, blaue Schlusskarte, fehlende Untertitel, Tempo, durch Scrollen angeschnittene App-Zeilen am oberen oder unteren Bildrand.
Nur Dateien lesen, keine Shell-Befehle. Antwort auf Deutsch.`;

async function siehAn(id) {
  try {
    const { stdout } = await starte('agy', ['-p', auftrag(id), '--model', 'gemini-helium-medium', '--mode', 'plan', '--output-format', 'json', '--json-schema', path.join(HIER, 'pruefung', 'review-schema.json'), '--print-timeout', '150s'], { cwd: OUT, timeout: 170000, maxBuffer: 1 << 24 });
    const antwort = JSON.parse(stdout.slice(stdout.indexOf('{"conversation_id"')));
    if (antwort.status !== 'SUCCESS') throw new Error(antwort.status);
    berichte.get(id).gemini = antwort.structured_output ?? JSON.parse(antwort.response);
  } catch (fehler) {
    berichte.get(id).gemini = { fehler: String(fehler.message).split('\n')[0].slice(0, 200) };
  }
}

for (const id of ids) if (!fs.existsSync(mp4(id))) throw new Error(`out/${id}.mp4 fehlt`);
await parallel(ids, 3, messe);
await Promise.all([hoere(ids), ohneGemini ? undefined : parallel(ids, 4, siehAn)]);
for (const id of ids) {
  const b = berichte.get(id);
  fs.writeFileSync(path.join(ordner(id), 'bericht.json'), `${JSON.stringify(b, null, 1)}\n`);
  const bild = !b.gemini ? 'ohne Bildprüfung' : b.gemini.fehler ? `Bildprüfung gescheitert: ${b.gemini.fehler}` : `Bild: ${b.gemini.gesamturteil}`;
  console.log(`${b.technik.length ? 'FEHLER' : 'ok    '} ${id} | ${b.messwerte.sekunden.toFixed(1)} s | Ton ${b.ton.aehnlichkeit}${b.ton.auffaellig ? ' PRÜFEN' : ''} | ${bild}`);
  for (const f of b.technik) console.log(`         Technik: ${f}`);
  if (b.ton.auffaellig) console.log(`         Gehört: ${b.ton.gehoert}`);
  for (const f of b.gemini?.befunde ?? []) console.log(`         ${f.zeit} [${f.schwere}] ${f.kriterium}: ${f.befund}`);
}
if ([...berichte.values()].some((b) => b.technik.length)) process.exitCode = 1;

import { TargetPeriod, TargetSettings } from '../models/overtime-balance.models';

/**
 * Soll-Historie des Saldos (#536, Plan 1.5), Port von Backend `OvertimeLedgerRules.ApplyTargetChange` (für den Gast-Modus).
 * Neue Wochenstunden/Arbeitstage gelten ab `from` (vor dem Stichtag: ab dem Stichtag). Einträge ab diesem Tag fallen weg;
 * gleiche Werte wie der vorige Eintrag ergeben keinen neuen Eintrag. Arbeitstage werden sortiert. Rein, ohne Seiteneffekt.
 */
export function applyTargetChange(
  history: TargetPeriod[],
  startDate: string,
  from: string,
  settings: TargetSettings,
): TargetPeriod[] {
  const effective = from < startDate ? startDate : from;
  const kept = history.filter(p => p.from < effective).sort((a, b) => (a.from < b.from ? -1 : a.from > b.from ? 1 : 0));
  const period: TargetPeriod = {
    from: effective,
    weeklyTargetHours: settings.weeklyTargetHours,
    workdays: [...settings.workdays].sort((a, b) => a - b),
  };
  const last = kept.at(-1);
  if (!last || !sameTarget(last, period)) kept.push(period);
  return kept;
}

function sameTarget(a: TargetSettings, b: TargetSettings): boolean {
  const x = [...a.workdays].sort((p, q) => p - q);
  const y = [...b.workdays].sort((p, q) => p - q);
  return a.weeklyTargetHours === b.weeklyTargetHours && x.length === y.length && x.every((d, i) => d === y[i]);
}

// ─── Korrekturbuchungen (#536, W4, Port von Backend `OvertimeLedgerRules`) ──────────────────────────────────────────

/** Höchstens so viele Korrekturen je Profil (Backend `MaxCorrections`). */
export const MAX_CORRECTIONS = 500;
/** Größter Betrag einer Korrektur und größtes |Zielwert| in Minuten (Backend `MaxCorrectionMinutes`). */
export const MAX_CORRECTION_MINUTES = 100_000;
/** Höchstlänge der Notiz nach dem Trimmen (UTF-16-Zeichen, Backend `MaxNoteLength`). */
export const MAX_CORRECTION_NOTE_LENGTH = 200;

const MINUTE_MS = 60_000;

/** Ganze Minuten im erlaubten Bereich (Vielfaches von 60 000 ms, |Wert| ≤ 100 000 min). */
export function isValidCorrectionMs(ms: number): boolean {
  return Number.isInteger(ms) && ms % MINUTE_MS === 0 && Math.abs(ms) <= MAX_CORRECTION_MINUTES * MINUTE_MS;
}

/**
 * „Saldo anpassen“: zu buchender Betrag `Ziel − Saldo`, kaufmännisch auf ganze Minuten gerundet (halbe Minute vom Nullpunkt
 * weg, wie `MidpointRounding.AwayFromZero` im Backend). Nie `-0`.
 */
export function differenceToTarget(targetBalanceMs: number, balanceMs: number): number {
  const minutes = (targetBalanceMs - balanceMs) / MINUTE_MS;
  const rounded = Math.sign(minutes) * Math.round(Math.abs(minutes));
  return rounded === 0 ? 0 : rounded * MINUTE_MS;
}

/** Notiz wie das Backend: getrimmt, leer/fehlend = `null`, länger als 200 Zeichen = `false` (ungültig). */
export function normalizeCorrectionNote(note: string | null | undefined): string | null | false {
  const trimmed = (note ?? '').trim();
  if (trimmed.length === 0) return null;
  return trimmed.length > MAX_CORRECTION_NOTE_LENGTH ? false : trimmed;
}

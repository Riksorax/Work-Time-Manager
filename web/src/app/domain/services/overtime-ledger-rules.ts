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

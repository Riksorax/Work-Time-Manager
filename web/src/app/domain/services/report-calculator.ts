import { WorkEntry, WorkEntryType, UserSettings } from '../../shared/models/index';
import { Break } from '../../shared/models/index';
import {
  DailyStat,
  MonthlyReport,
  MonthlyReportDay,
  MonthlyReportWeek,
  WeeklyReport,
  WeeklyReportDay,
} from '../models/reports.models';
import { getIsoWeekBounds, getIsoWeekNumber } from '../../shared/utils/iso-week.util';
import { roundMsToMinute } from '../../shared/utils/time-precision.util';
import { entryDay, entryDayKey } from '../../shared/utils/entry-day.util';

// ─── Module-level helpers (no Angular DI) ─────────────────────────────────────

export function toDateKey(d: Date): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

function keyToDate(key: string): Date {
  const [y, m, d] = key.split('-').map(Number);
  return new Date(y, m - 1, d);
}

export function isSameDayRc(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear()
    && a.getMonth() === b.getMonth()
    && a.getDate() === b.getDate();
}

function sumBreakMs(breaks: Break[]): number {
  return breaks.reduce((sum, b) => {
    if (!b.end) return sum;
    return sum + (b.end.getTime() - b.start.getTime());
  }, 0);
}

/** Arbeitseintrag mit Start und Ende; nur solche zählen in Berichten und Saldo (#536 F4, wie das Backend). */
function isCountedWork(entry: WorkEntry): boolean {
  return entry.type === WorkEntryType.Work && !!entry.workStart && !!entry.workEnd;
}

function netWorkMs(entry: WorkEntry): number {
  if (entry.type !== WorkEntryType.Work) return 0;
  if (!entry.workStart || !entry.workEnd) return 0;
  return Math.max(0, entry.workEnd.getTime() - entry.workStart.getTime() - sumBreakMs(entry.breaks));
}

function weekBounds(date: Date): { start: Date; end: Date } {
  return getIsoWeekBounds(date);
}

function isoWeekday(d: Date): number {
  const day = d.getDay();
  return day === 0 ? 7 : day;
}

function dailyTargetMs(settings: UserSettings): number {
  // Auf volle Minuten runden — die App rechnet durchgehend minutengenau.
  if (settings.workdays.length === 0) return 0;
  return roundMsToMinute((settings.weeklyTargetHours * 3600000) / settings.workdays.length);
}

// ─── Pure functions ─────────────────────────────────────────────────────────────

// Re-Export: gemeinsame DST-sichere Util (shared/utils/iso-week.util.ts)
export { getIsoWeekNumber };

export function calculateDailyStat(
  monthEntries: WorkEntry[],
  date: Date,
  settings: UserSettings,
): DailyStat {
  const daily = dailyTargetMs(settings);
  const dayEntries = monthEntries.filter(e => isSameDayRc(entryDay(e), date));

  // Effektives Tagessoll: an Vertrags-Arbeitstagen; Urlaub/Krank/Feiertag bringen ihr Soll
  // an jedem Tag mit, auch an einem freien Tag (#535). Sonst 0.
  const hasAbsence = dayEntries.some(e => e.type !== WorkEntryType.Work);
  const target = settings.workdays.includes(isoWeekday(date)) || hasAbsence ? daily : 0;
  let worked = 0;
  let manualMs = 0;
  let absenceCounted = false;

  for (const entry of dayEntries) {
    if (entry.type !== WorkEntryType.Work) {
      // Urlaub / Krank / Feiertag: Soll gilt als erfüllt, mehrere am selben Tag einmal (#536 F4)
      if (!absenceCounted) worked += target;
      absenceCounted = true;
    } else if (isCountedWork(entry)) {
      worked += netWorkMs(entry);
    } else {
      continue; // ohne Start oder Ende: zählt nicht, auch keine manuellen Überstunden (#536 F4)
    }
    manualMs += (entry.manualOvertimeMinutes ?? 0) * 60000;
  }

  return { target, worked, overtime: worked - target + manualMs };
}

export function calculateWeeklyReport(
  entries: WorkEntry[],
  date: Date,
  settings: UserSettings,
): WeeklyReport {
  const daily = dailyTargetMs(settings);
  const { start: weekStart, end: weekEnd } = weekBounds(date);
  const weekEntries = entries.filter(e => {
    const ed = entryDay(e);
    return ed >= weekStart && ed <= weekEnd;
  });

  let totalWorked = 0;
  let totalBreaks = 0;
  let manualMs = 0;
  const workDaySet = new Set<string>();
  const absenceDaySet = new Set<string>();
  const dayMap = new Map<string, number>();
  const dayBreaks = new Map<string, number>();

  for (const entry of weekEntries) {
    const key = entryDayKey(entry);

    let worked: number;
    let breaks = 0;
    let manual = (entry.manualOvertimeMinutes ?? 0) * 60000;

    if (entry.type !== WorkEntryType.Work) {
      // Urlaub/Krank/Feiertag zählen als voller Arbeitstag, mehrere am selben Tag einmal (#536 F4)
      worked = absenceDaySet.has(key) ? 0 : daily;
      workDaySet.add(key);
      absenceDaySet.add(key);
    } else if (isCountedWork(entry)) {
      // Bruttozeit (Start bis Ende), Pausen separat erfassen
      breaks = sumBreakMs(entry.breaks);
      worked = entry.workEnd!.getTime() - entry.workStart!.getTime();
      workDaySet.add(key);
    } else {
      // Ohne Start oder Ende zählt der Eintrag nicht (#536 F4); der Tag steht mit 0 in der Liste.
      worked = 0;
      manual = 0;
    }

    totalWorked += worked;
    totalBreaks += breaks;
    manualMs   += manual;
    dayMap.set(key, (dayMap.get(key) ?? 0) + worked);
    dayBreaks.set(key, (dayBreaks.get(key) ?? 0) + breaks);
  }

  // Soll: Arbeitstage an Vertrags-Wochentagen und jeder Abwesenheitstag (#535), jeder Tag einmal
  const effectiveDays = [...workDaySet]
    .filter(k => absenceDaySet.has(k) || settings.workdays.includes(isoWeekday(keyToDate(k)))).length;
  const weekTarget    = effectiveDays * daily;
  const netWork       = totalWorked - totalBreaks;
  const overtime      = netWork - weekTarget + manualMs;
  const avgPerDay     = workDaySet.size > 0 ? netWork / workDaySet.size : 0;

  // Netto je Tag = brutto − Pausen, nicht bei 0 gekappt (wie das Backend, #551)
  const days: WeeklyReportDay[] = Array.from(dayMap.entries())
    .map(([k, worked]) => ({ date: keyToDate(k), worked, netWorked: worked - (dayBreaks.get(k) ?? 0) }))
    .sort((a, b) => a.date.getTime() - b.date.getTime());

  return {
    weekNumber: getIsoWeekNumber(date),
    start: weekStart,
    end: weekEnd,
    totalWorked,
    totalBreaks,
    workDays: workDaySet.size,
    avgPerDay,
    overtime,
    days,
  };
}

export function calculateMonthlyReport(
  entries: WorkEntry[],
  monthRef: Date,
  settings: UserSettings,
  storedOvertimeMs: number,
): MonthlyReport {
  const daily = dailyTargetMs(settings);

  // weekNum → Set<dateKey> (nur für effektive Tages-Zählung)
  const weekWorkDays = new Map<number, Set<string>>();
  const weekTotals   = new Map<number, number>();
  const dayMap       = new Map<string, number>();
  const dayBreaks    = new Map<string, number>();
  const absenceDays  = new Set<string>();

  let totalWorked = 0;
  let totalBreaks = 0;
  let manualMs    = 0;

  for (const entry of entries) {
    const key     = entryDayKey(entry);
    const weekNum = getIsoWeekNumber(entryDay(entry));

    if (!weekWorkDays.has(weekNum)) weekWorkDays.set(weekNum, new Set());

    let worked: number;
    let breaks = 0;
    let manual = (entry.manualOvertimeMinutes ?? 0) * 60000;

    if (entry.type !== WorkEntryType.Work) {
      // Mehrere Abwesenheiten am selben Tag zählen einmal (#536 F4)
      worked = absenceDays.has(key) ? 0 : daily;
      weekWorkDays.get(weekNum)!.add(key);
      absenceDays.add(key);
    } else if (isCountedWork(entry)) {
      // Bruttozeit (Start bis Ende), Pausen separat erfassen
      breaks = sumBreakMs(entry.breaks);
      worked = entry.workEnd!.getTime() - entry.workStart!.getTime();
      weekWorkDays.get(weekNum)!.add(key);
    } else {
      // Ohne Start oder Ende zählt der Eintrag nicht (#536 F4); der Tag steht mit 0 in der Liste.
      worked = 0;
      manual = 0;
    }

    totalWorked += worked;
    totalBreaks += breaks;
    manualMs    += manual;
    dayMap.set(key,     (dayMap.get(key)     ?? 0) + worked);
    dayBreaks.set(key,  (dayBreaks.get(key)  ?? 0) + breaks);
    weekTotals.set(weekNum, (weekTotals.get(weekNum) ?? 0) + worked);
  }

  // Effektive Soll-Tage: Arbeitstage an Vertrags-Wochentagen und jeder Abwesenheitstag (#535)
  let effectiveTotalWorkDays = 0;
  for (const [, daySet] of weekWorkDays) {
    effectiveTotalWorkDays += [...daySet]
      .filter(k => absenceDays.has(k) || settings.workdays.includes(isoWeekday(keyToDate(k)))).length;
  }

  const monthTarget       = effectiveTotalWorkDays * daily;
  const netWork           = totalWorked - totalBreaks;
  const monthlyOvertime   = netWork - monthTarget + manualMs;
  // Gesamt = gespeicherter Gleitzeit-Saldo; er enthält den laufenden Monat schon (#535).
  const totalOvertime     = storedOvertimeMs;

  const workDays  = Array.from(weekWorkDays.values()).reduce((s, set) => s + set.size, 0);
  const numWeeks  = weekWorkDays.size;
  const avgPerDay  = workDays  > 0 ? netWork / workDays  : 0;
  const avgPerWeek = numWeeks  > 0 ? netWork / numWeeks  : 0;

  // Netto je Tag/Woche = brutto − Pausen, nicht bei 0 gekappt (wie das Backend, #551)
  const weekBreaks = new Map<number, number>();
  for (const [k, br] of dayBreaks) {
    const wn = getIsoWeekNumber(keyToDate(k));
    weekBreaks.set(wn, (weekBreaks.get(wn) ?? 0) + br);
  }

  const weeks: MonthlyReportWeek[] = Array.from(weekTotals.entries())
    .map(([weekNumber, totalWorkedW]) => ({
      weekNumber,
      totalWorked: totalWorkedW,
      netWorked: totalWorkedW - (weekBreaks.get(weekNumber) ?? 0),
    }))
    .sort((a, b) => a.weekNumber - b.weekNumber);

  const days: MonthlyReportDay[] = Array.from(dayMap.entries())
    .map(([k, worked]) => ({ date: keyToDate(k), worked, netWorked: worked - (dayBreaks.get(k) ?? 0) }))
    .sort((a, b) => a.date.getTime() - b.date.getTime());

  return {
    month: new Date(monthRef.getFullYear(), monthRef.getMonth(), 1),
    totalWorked,
    totalBreaks,
    workDays,
    avgPerDay,
    avgPerWeek,
    monthlyOvertime,
    totalOvertime,
    weeks,
    days,
  };
}

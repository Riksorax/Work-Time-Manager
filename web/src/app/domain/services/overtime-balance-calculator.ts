import { WorkEntry, WorkEntryType } from '../../shared/models/index';
import { entryDayKey } from '../../shared/utils/entry-day.util';
import {
  OvertimeActivation,
  OvertimeBalanceMonth,
  OvertimeBalanceResult,
  OvertimeLedger,
  TargetPeriod,
  TargetSettings,
} from '../models/overtime-balance.models';

/**
 * Gleitzeit-Saldo (#536), Gast-Port des Backend-`OvertimeBalanceCalculator` (kanonisch, 1:1; Parität über
 * `testdata/report-parity/cases.json`). Reine Funktionen ohne Angular-DI.
 *
 * `Saldo(R) = Startwert + Σ Tagesüberstunden(S ≤ d ≤ R) + Σ Korrekturen(S ≤ Datum ≤ R)`.
 * Kalendertag eines Eintrags = `entryDayKey` (aus der `id`), alle Tage als `yyyy-MM-dd`, nie über eine Zeitzone.
 * Tagesüberstunden: siehe `dayOvertimeMs`.
 */

const MINUTE_MS = 60_000;

/**
 * Saldo am Ende von `referenceDate` (`yyyy-MM-dd`). `entries` muss mindestens Stichtag bis Bezugstag abdecken (weitere
 * werden ignoriert, Einträge werden nie nach `id` zusammengefasst). `currentSettings` gilt nur bei leerer Soll-Historie.
 * Liegt der Bezugstag vor dem Stichtag, ist der Saldo der Startwert (ohne Monate).
 */
export function calculateOvertimeBalance(
  entries: WorkEntry[],
  ledger: OvertimeLedger,
  referenceDate: string,
  currentSettings: TargetSettings,
): OvertimeBalanceResult {
  const start = ledger.startDate;
  const byDay = new Map<string, WorkEntry[]>();
  for (const e of entries) {
    const day = entryDayKey(e);
    if (day < start || day > referenceDate) continue;
    const list = byDay.get(day);
    if (list) list.push(e);
    else byDay.set(day, [e]);
  }

  const dayOvertime = new Map<string, number>();
  for (const [day, list] of byDay) {
    dayOvertime.set(day, dayOvertimeMs(list, day, settingsAt(ledger.targetHistory, day, currentSettings)));
  }
  const corrections = ledger.corrections.filter(c => c.date >= start && c.date <= referenceDate);

  const months: OvertimeBalanceMonth[] = [];
  let running = ledger.startBalanceMs;
  if (referenceDate >= start) {
    let [y, m] = start.split('-').map(Number);
    const refMonth = referenceDate.slice(0, 7);
    for (let key = monthKey(y, m); key <= refMonth; key = monthKey(y, m)) {
      let overtime = 0;
      for (const [day, ms] of dayOvertime) if (day.startsWith(key)) overtime += ms;
      const corrected = corrections.filter(c => c.date.startsWith(key)).reduce((s, c) => s + c.amountMs, 0);
      running += overtime + corrected;
      months.push({ month: key, overtimeMs: overtime, correctionsMs: corrected, endBalanceMs: running });
      if (++m > 12) {
        m = 1;
        y++;
      }
    }
  }

  let lastCountedWorkEnd: Date | null = null;
  for (const list of byDay.values()) {
    for (const e of list) {
      if (isClosedWork(e) && (lastCountedWorkEnd === null || e.workEnd!.getTime() > lastCountedWorkEnd.getTime())) {
        lastCountedWorkEnd = e.workEnd!;
      }
    }
  }

  return {
    date: referenceDate,
    balanceMs: running,
    referenceDayMs: dayOvertime.get(referenceDate) ?? 0,
    startDate: start,
    startBalanceMs: ledger.startBalanceMs,
    correctionsMs: corrections.reduce((s, c) => s + c.amountMs, 0),
    openEntryDates: [...byDay].filter(([, list]) => list.some(isOpenWork)).map(([day]) => day).sort(),
    months,
    lastCountedWorkEnd,
  };
}

/**
 * Startwert bei der Umstellung am Bezugstag `activationDate` (Plan 2.4, Entscheidung 3). Stichtag = Bezugstag. Hat der alte
 * Saldo den Tag schon enthalten (`legacyLastUpdated` liegt in `timeZone` (IANA) auf dem Bezugstag, der Tag hat abgeschlossene
 * Arbeit und jedes ihrer Enden liegt ≤ `legacyLastUpdated`), wird der Tagesanteil nach der neuen Regel abgezogen, sonst bleibt
 * der alte Saldo. Ergebnis kaufmännisch (weg von 0) auf ganze Minuten. `legacyMinutes` `null` = kein Saldo-Dokument (0).
 */
export function activateOvertimeLedger(
  entries: WorkEntry[],
  legacyMinutes: number | null,
  legacyLastUpdated: Date | null,
  activationDate: string,
  timeZone: string,
  settings: TargetSettings,
): OvertimeActivation {
  const legacy = legacyMinutes ?? 0;
  const dayEntries = entries.filter(e => entryDayKey(e) === activationDate);
  const closedWork = dayEntries.filter(isClosedWork);

  let included = false;
  if (legacyLastUpdated !== null && closedWork.length > 0) {
    included = dayInZone(legacyLastUpdated, timeZone) === activationDate
      && closedWork.every(e => e.workEnd!.getTime() <= legacyLastUpdated.getTime());
  }

  const startMs = legacy * MINUTE_MS - (included ? dayOvertimeMs(dayEntries, activationDate, settings) : 0);
  const startMinutes = roundMinutesAwayFromZero(startMs);
  return { startDate: activationDate, startMinutes, startAdjustmentMinutes: startMinutes - legacy, referenceDayIncluded: included };
}

/**
 * Überstunden eines Kalendertags nach der Saldo-Regel. `dayEntries` = alle Einträge dieses Tags, `settings` = die an diesem
 * Tag gültigen Einstellungen.
 * - Gezählt werden Arbeitseinträge mit Start und Ende; ohne Ende zählt der Eintrag nicht (auch nicht Pausen und manuelle
 *   Überstunden, Entscheidung 6), ohne Start ebenfalls nicht.
 * - Abwesenheit (Urlaub/Krank/Feiertag): der Tag zählt einmal mit dem Tagessoll als geleistet und als Soll, auch an einem
 *   freien Tag; manuelle Überstunden jedes Abwesenheitseintrags zählen.
 * - Arbeit: Summe netto (brutto − abgeschlossene Pausen), nicht bei 0 gekappt, plus manuelle Überstunden.
 * - Soll: Tagessoll, wenn Abwesenheit oder gezählte Arbeit an einem Vertrags-Wochentag; sonst 0 (Entscheidung 5).
 */
export function dayOvertimeMs(dayEntries: WorkEntry[], day: string, settings: TargetSettings): number {
  const daily = dailyTargetMs(settings);
  const absences = dayEntries.filter(e => e.type !== WorkEntryType.Work);
  const work = dayEntries.filter(isClosedWork);

  const hasAbsence = absences.length > 0;
  const target = hasAbsence || (work.length > 0 && settings.workdays.includes(isoDow(day))) ? daily : 0;
  const net = work.reduce((s, e) => s + (e.workEnd!.getTime() - e.workStart!.getTime()) - closedBreakMs(e), 0);
  const manual = [...absences, ...work].reduce((s, e) => s + (e.manualOvertimeMinutes ?? 0) * MINUTE_MS, 0);

  return (hasAbsence ? daily : 0) + net - target + manual;
}

/**
 * Einstellungen für das Soll an `day`: der jüngste Eintrag der Soll-Historie mit `from ≤ day`; liegt der Tag vor dem ersten
 * Eintrag, der früheste; ohne Historie `fallback`.
 */
export function settingsAt(history: TargetPeriod[], day: string, fallback: TargetSettings): TargetSettings {
  if (history.length === 0) return fallback;
  const ordered = [...history].sort((a, b) => (a.from < b.from ? -1 : a.from > b.from ? 1 : 0));
  const period = ordered.filter(p => p.from <= day).at(-1) ?? ordered[0];
  return { weeklyTargetHours: period.weeklyTargetHours, workdays: period.workdays };
}

// ─── Helfer ──────────────────────────────────────────────────────────────────────

/** Tagessoll wie Backend `ReportCalculator.DailyTargetMs` (gleiche Rechenreihenfolge, Minuten weg von 0 gerundet). */
function dailyTargetMs(s: TargetSettings): number {
  if (s.workdays.length === 0) return 0;
  const minutes = (s.weeklyTargetHours * 3_600_000) / s.workdays.length / MINUTE_MS;
  return Math.sign(minutes) * Math.round(Math.abs(minutes)) * MINUTE_MS;
}

/** ms → ganze Minuten, halbe Minuten weg von 0 (wie `MidpointRounding.AwayFromZero`), ohne Gleitkomma-Division. */
function roundMinutesAwayFromZero(ms: number): number {
  const sign = ms < 0 ? -1 : 1;
  const abs = Math.abs(ms);
  const whole = Math.floor(abs / MINUTE_MS);
  const rest = abs - whole * MINUTE_MS;
  const minutes = rest * 2 >= MINUTE_MS ? whole + 1 : whole;
  return minutes === 0 ? 0 : sign * minutes;
}

function isClosedWork(e: WorkEntry): boolean {
  return e.type === WorkEntryType.Work && e.workStart != null && e.workEnd != null;
}

function isOpenWork(e: WorkEntry): boolean {
  return e.type === WorkEntryType.Work && e.workStart != null && e.workEnd == null;
}

function closedBreakMs(e: WorkEntry): number {
  return e.breaks.reduce((s, b) => (b.end ? s + (b.end.getTime() - b.start.getTime()) : s), 0);
}

/** ISO-Wochentag (1 = Mo … 7 = So) eines `yyyy-MM-dd`, über UTC gerechnet (zonenunabhängig). */
function isoDow(day: string): number {
  const [y, m, d] = day.split('-').map(Number);
  const dow = new Date(Date.UTC(y, m - 1, d)).getUTCDay();
  return dow === 0 ? 7 : dow;
}

function monthKey(y: number, m: number): string {
  return `${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}`;
}

/** Kalendertag (`yyyy-MM-dd`) eines Zeitpunkts in der IANA-Zone `timeZone`. */
function dayInZone(instant: Date, timeZone: string): string {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(instant);
  const part = (type: Intl.DateTimeFormatPartTypes) => parts.find(p => p.type === type)!.value;
  return `${part('year').padStart(4, '0')}-${part('month')}-${part('day')}`;
}

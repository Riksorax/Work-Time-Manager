import { getIsoWeekNumber, calculateDailyStat, calculateWeeklyReport, calculateMonthlyReport } from './report-calculator';
import { Break, DEFAULT_SETTINGS, WorkEntry, WorkEntryType, UserSettings } from '../../shared/models/index';

// 8h daily target (40h / 5d)
const DAILY_MS = 8 * 3600000;

function makeWorkEntry(overrides: Partial<WorkEntry> & { date: Date }): WorkEntry {
  // Defaults zuerst, danach die Overrides — das abschließende Spread gewinnt.
  // Die Felder aus overrides hier zusätzlich einzeln aufzuführen wäre wirkungslos.
  return {
    id: crypto.randomUUID(),
    breaks: [],
    isManuallyEntered: false,
    description: undefined,
    type: WorkEntryType.Work,
    ...overrides,
  };
}

function d(year: number, month: number, day: number, h = 0, min = 0): Date {
  return new Date(year, month - 1, day, h, min);
}

describe('ReportCalculatorService', () => {

  // ─── getIsoWeekNumber ───────────────────────────────────────────────────────

  describe('getIsoWeekNumber', () => {
    it('returns 1 for 2024-01-01 (Monday, first week)', () => {
      expect(getIsoWeekNumber(d(2024, 1, 1))).toBe(1);
    });

    it('returns 1 for 2024-01-07 (Sunday, still week 1)', () => {
      expect(getIsoWeekNumber(d(2024, 1, 7))).toBe(1);
    });

    it('returns 2 for 2024-01-08 (Monday, second week)', () => {
      expect(getIsoWeekNumber(d(2024, 1, 8))).toBe(2);
    });

    it('returns 52 for 2023-12-31 (last week of 2023)', () => {
      expect(getIsoWeekNumber(d(2023, 12, 31))).toBe(52);
    });

    it('returns 1 for 2026-01-01 (belongs to week 1 of 2026)', () => {
      // Jan 1, 2026 is Thursday → belongs to week 1
      expect(getIsoWeekNumber(d(2026, 1, 1))).toBe(1);
    });

    it('returns 53 for 2015-12-31 (year with week 53)', () => {
      // 2015 had 53 ISO weeks
      expect(getIsoWeekNumber(d(2015, 12, 31))).toBe(53);
    });

    // Feste Daten, unabhaengig von Prozess-Zeitzone (lokale Kalenderfelder).
    // Montage direkt nach Sommerzeit-Umstellung waren frueher um eine Woche zu klein.
    it.each([
      [2026, 3, 30, 14],  // Mo nach Umstellung auf Sommerzeit
      [2026, 8, 31, 36],  // Mo in Sommerzeit
      [2026, 10, 26, 44], // Mo nach Rueckstellung auf Winterzeit
      [2026, 3, 29, 13],  // So (Umstellungstag)
      [2026, 10, 25, 43], // So (Rueckstellungstag)
      [2025, 3, 31, 14],
      [2025, 10, 27, 44],
    ])('KW fuer %i-%i-%i ist %i', (y, m, day, kw) => {
      expect(getIsoWeekNumber(d(y, m, day))).toBe(kw);
    });

    it.each([
      [2024, 12, 29, 52], [2024, 12, 30, 1], [2025, 1, 5, 1], [2025, 1, 6, 2],
      [2025, 12, 28, 52], [2025, 12, 29, 1], [2026, 1, 4, 1], [2026, 1, 5, 2],
      [2026, 12, 31, 53], [2027, 1, 1, 53], [2027, 1, 3, 53], [2027, 1, 4, 1],
      [2020, 12, 31, 53], [2021, 1, 1, 53], [2021, 1, 3, 53], [2021, 1, 4, 1],
      [2015, 12, 28, 53], [2016, 1, 3, 53], [2016, 1, 4, 1],
    ])('Jahreswechsel %i-%i-%i ist KW %i', (y, m, day, kw) => {
      expect(getIsoWeekNumber(d(y, m, day))).toBe(kw);
    });

    it('Mo-So einer Woche haben dieselbe KW (rund um beide Umstellungen)', () => {
      for (const [y, m, day] of [[2026, 3, 23], [2026, 3, 30], [2026, 10, 19], [2026, 10, 26]]) {
        const kws = new Set<number>();
        for (let i = 0; i < 7; i++) kws.add(getIsoWeekNumber(d(y, m, day + i)));
        expect(kws.size).toBe(1);
      }
    });

    it('ist unabhaengig von der Uhrzeit', () => {
      expect(getIsoWeekNumber(d(2026, 8, 31, 0, 0))).toBe(36);
      expect(getIsoWeekNumber(d(2026, 8, 31, 23, 59))).toBe(36);
      expect(getIsoWeekNumber(d(2026, 9, 6, 23, 59))).toBe(36);
    });

    it('jeder Tag 2020-2030: KW stimmt mit Donnerstag-Methode ueberein und waechst woechentlich', () => {
      let prev = -1;
      for (let t = Date.UTC(2020, 0, 1); t < Date.UTC(2031, 0, 1); t += 86400000) {
        const u = new Date(t);
        const local = new Date(u.getUTCFullYear(), u.getUTCMonth(), u.getUTCDate());
        const wd = u.getUTCDay() === 0 ? 7 : u.getUTCDay();
        const thu = new Date(Date.UTC(u.getUTCFullYear(), u.getUTCMonth(), u.getUTCDate() + 4 - wd));
        const expected = Math.floor((thu.getTime() - Date.UTC(thu.getUTCFullYear(), 0, 1)) / 86400000 / 7) + 1;
        const kw = getIsoWeekNumber(local);
        expect(kw).toBe(expected);
        if (wd === 1) prev = kw;
        else if (prev >= 0) expect(kw).toBe(prev);
      }
    });
  });

  describe('calculateWeeklyReport Wochengrenzen (DST)', () => {
    it.each([
      [2026, 3, 30], [2026, 3, 29], [2026, 4, 1], [2026, 10, 25], [2026, 10, 26], [2026, 10, 28],
    ])('%i-%i-%i: Woche beginnt Montag 0:00 und endet Sonntag (Kalendertage)', (y, m, day) => {
      const r = calculateWeeklyReport([], d(y, m, day), DEFAULT_SETTINGS);
      expect(r.start.getDay()).toBe(1);
      expect(r.end.getDay()).toBe(0);
      expect(r.start.getHours()).toBe(0);
      expect(r.end.getHours()).toBe(0);
      expect(r.weekNumber).toBe(getIsoWeekNumber(r.start));
      expect(getIsoWeekNumber(r.end)).toBe(r.weekNumber);
    });
  });

  // ─── calculateDailyStat ────────────────────────────────────────────────────

  describe('calculateDailyStat', () => {
    it('returns zeros for empty entry list', () => {
      const stat = calculateDailyStat([], d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(stat.target).toBe(DAILY_MS);
      expect(stat.worked).toBe(0);
      expect(stat.overtime).toBe(-DAILY_MS);
    });

    it('calculates net work (gross − breaks) for a normal work entry', () => {
      const entries: WorkEntry[] = [
        makeWorkEntry({
          date: d(2026, 4, 21),
          workStart: d(2026, 4, 21, 8),
          workEnd:   d(2026, 4, 21, 17),
          breaks: [{
            id: '1',
            name: 'Pause',
            start: d(2026, 4, 21, 12),
            end:   d(2026, 4, 21, 12, 30),
            isAutomatic: false,
          }],
        }),
      ];
      const stat = calculateDailyStat(entries, d(2026, 4, 21), DEFAULT_SETTINGS);
      const expected = 9 * 3600000 - 30 * 60000; // 9h − 30min Pause = 8,5h
      expect(stat.worked).toBe(expected);
    });

    it('sets worked = target for Vacation entry', () => {
      const entries: WorkEntry[] = [
        makeWorkEntry({
          date: d(2026, 4, 21),
          type: WorkEntryType.Vacation,
        }),
      ];
      const stat = calculateDailyStat(entries, d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(stat.worked).toBe(stat.target);
      expect(stat.overtime).toBe(0);
    });

    it('sets worked = target for Sick entry', () => {
      const entries: WorkEntry[] = [
        makeWorkEntry({
          date: d(2026, 4, 21),
          type: WorkEntryType.Sick,
        }),
      ];
      const stat = calculateDailyStat(entries, d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(stat.worked).toBe(stat.target);
      expect(stat.overtime).toBe(0);
    });

    it('sets worked = target for Holiday entry', () => {
      const entries: WorkEntry[] = [
        makeWorkEntry({
          date: d(2026, 4, 21),
          type: WorkEntryType.Holiday,
        }),
      ];
      const stat = calculateDailyStat(entries, d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(stat.worked).toBe(stat.target);
      expect(stat.overtime).toBe(0);
    });

    it('includes manualOvertimeMinutes in overtime', () => {
      const entries: WorkEntry[] = [
        makeWorkEntry({
          date: d(2026, 4, 21),
          workStart: d(2026, 4, 21, 8),
          workEnd:   d(2026, 4, 21, 16), // exact 8h
          manualOvertimeMinutes: 30,
        }),
      ];
      const stat = calculateDailyStat(entries, d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(stat.overtime).toBe(30 * 60000);
    });

    it('sets target = 0 for extra day beyond workdays', () => {
      // Mon–Fri already filled (5 days, workdays = [1..5])
      // Saturday → target should be 0
      const monday = d(2026, 4, 20);
      const saturday = d(2026, 4, 25);
      const entries: WorkEntry[] = [
        makeWorkEntry({ date: d(2026, 4, 20), workStart: d(2026, 4, 20, 8), workEnd: d(2026, 4, 20, 16) }),
        makeWorkEntry({ date: d(2026, 4, 21), workStart: d(2026, 4, 21, 8), workEnd: d(2026, 4, 21, 16) }),
        makeWorkEntry({ date: d(2026, 4, 22), workStart: d(2026, 4, 22, 8), workEnd: d(2026, 4, 22, 16) }),
        makeWorkEntry({ date: d(2026, 4, 23), workStart: d(2026, 4, 23, 8), workEnd: d(2026, 4, 23, 16) }),
        makeWorkEntry({ date: d(2026, 4, 24), workStart: d(2026, 4, 24, 8), workEnd: d(2026, 4, 24, 16) }),
        makeWorkEntry({ date: saturday,        workStart: d(2026, 4, 25, 8), workEnd: d(2026, 4, 25, 16) }),
      ];
      void monday;
      const stat = calculateDailyStat(entries, saturday, DEFAULT_SETTINGS);
      expect(stat.target).toBe(0);
      expect(stat.overtime).toBeGreaterThan(0);
    });

    it('Di-Sa-Vertrag: Montag hat kein Soll, Samstag hat volles Soll (Bug-Fix #217)', () => {
      const tueSatSettings: UserSettings = { ...DEFAULT_SETTINGS, workdays: [2, 3, 4, 5, 6] };
      const monday = d(2026, 4, 20);
      const saturday = d(2026, 4, 25);

      const mondayStat = calculateDailyStat([], monday, tueSatSettings);
      expect(mondayStat.target).toBe(0);

      const saturdayStat = calculateDailyStat([], saturday, tueSatSettings);
      expect(saturdayStat.target).toBe(8 * 3600000);
    });
  });

  // ─── calculateWeeklyReport ─────────────────────────────────────────────────

  describe('calculateWeeklyReport', () => {
    it('returns zero report for empty entries', () => {
      const report = calculateWeeklyReport([], d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(report.totalWorked).toBe(0);
      expect(report.overtime).toBe(0);
      expect(report.workDays).toBe(0);
    });

    it('calculates correct week boundaries (Mon–Sun)', () => {
      const report = calculateWeeklyReport([], d(2026, 4, 22), DEFAULT_SETTINGS); // Wednesday
      expect(report.start.getDay()).toBe(1); // Monday
      expect(report.end.getDay()).toBe(0);   // Sunday
    });

    it('calculates overtime for a full week', () => {
      const entries: WorkEntry[] = [1, 2, 3, 4, 5].map(day =>
        makeWorkEntry({
          date: d(2026, 4, day + 19), // Mon(20)–Fri(24)
          workStart: d(2026, 4, day + 19, 8),
          workEnd:   d(2026, 4, day + 19, 17), // 9h per day
        })
      );
      const report = calculateWeeklyReport(entries, d(2026, 4, 21), DEFAULT_SETTINGS);
      // 5 × 9h = 45h worked, 0 breaks, target 5 × 8h = 40h → overtime = 5h
      expect(report.totalWorked).toBe(5 * 9 * 3600000);
      expect(report.overtime).toBe(5 * 3600000);
      expect(report.workDays).toBe(5);
    });

    it('treats vacation days as target-hours contribution', () => {
      const entries: WorkEntry[] = [
        makeWorkEntry({ date: d(2026, 4, 21), type: WorkEntryType.Vacation }),
      ];
      const report = calculateWeeklyReport(entries, d(2026, 4, 21), DEFAULT_SETTINGS);
      // 1 day, worked = target = 8h, overtime = 0
      expect(report.overtime).toBe(0);
      expect(report.workDays).toBe(1);
    });

    it('returns correct avgPerDay', () => {
      const entries: WorkEntry[] = [
        makeWorkEntry({ date: d(2026, 4, 21), workStart: d(2026, 4, 21, 8), workEnd: d(2026, 4, 21, 16) }),
        makeWorkEntry({ date: d(2026, 4, 22), workStart: d(2026, 4, 22, 8), workEnd: d(2026, 4, 22, 17) }),
      ];
      const report = calculateWeeklyReport(entries, d(2026, 4, 21), DEFAULT_SETTINGS);
      // net: 8h + 9h = 17h, 2 days → avg = 8.5h
      expect(report.avgPerDay).toBeCloseTo(8.5 * 3600000, 0);
    });
  });

  // ─── calculateMonthlyReport ────────────────────────────────────────────────

  describe('calculateMonthlyReport', () => {
    it('returns zero report for empty entries', () => {
      const report = calculateMonthlyReport([], d(2026, 4, 1), DEFAULT_SETTINGS, 0);
      expect(report.totalWorked).toBe(0);
      expect(report.monthlyOvertime).toBe(0);
      expect(report.totalOvertime).toBe(0);
    });

    it('totalOvertime ist der gespeicherte Saldo (#535)', () => {
      const stored = 2 * 3600000; // 2h stored
      const report = calculateMonthlyReport([], d(2026, 4, 1), DEFAULT_SETTINGS, stored);
      expect(report.totalOvertime).toBe(stored);
    });

    it.each([-5_400_000, 0, 7_200_000])(
      'totalOvertime = Saldo %i, Monatsüberstunden werden nicht addiert (#535)', (stored) => {
        const entries: WorkEntry[] = [
          makeWorkEntry({ date: d(2026, 4, 20), workStart: d(2026, 4, 20, 8), workEnd: d(2026, 4, 20, 18) }), // +2h
          makeWorkEntry({ date: d(2026, 4, 21), workStart: d(2026, 4, 21, 8), workEnd: d(2026, 4, 21, 12) }), // −4h
        ];
        const report = calculateMonthlyReport(entries, d(2026, 4, 1), DEFAULT_SETTINGS, stored);
        expect(report.monthlyOvertime).toBe(-2 * 3600000);
        expect(report.totalOvertime).toBe(stored);
      });

    it('groups days into weeks and only counts days matching workdays', () => {
      // 6 work entries in a single week (Mon-Sat), only Mon-Fri are contract workdays → 5 count
      const entries: WorkEntry[] = [1, 2, 3, 4, 5, 6].map(day =>
        makeWorkEntry({
          date: d(2026, 4, day + 19), // Mon(20)–Sat(25)
          workStart: d(2026, 4, day + 19, 8),
          workEnd:   d(2026, 4, day + 19, 16),
        })
      );
      const report = calculateMonthlyReport(entries, d(2026, 4, 1), DEFAULT_SETTINGS, 0);
      // effectiveTotalWorkDays = 5 (Mon-Fri, Saturday excluded) → monthTarget = 5 × 8h = 40h
      const monthTarget = 5 * DAILY_MS;
      const netWork = 6 * 8 * 3600000; // 6 × 8h, no breaks
      expect(report.monthlyOvertime).toBe(netWork - monthTarget);
    });

    it('sets month to first of month', () => {
      const report = calculateMonthlyReport([], d(2026, 4, 15), DEFAULT_SETTINGS, 0);
      expect(report.month.getDate()).toBe(1);
      expect(report.month.getMonth()).toBe(3); // April = index 3
    });

    it('includes per-week summary in weeks array', () => {
      const entries: WorkEntry[] = [
        makeWorkEntry({ date: d(2026, 4, 21), workStart: d(2026, 4, 21, 8), workEnd: d(2026, 4, 21, 16) }),
      ];
      const report = calculateMonthlyReport(entries, d(2026, 4, 1), DEFAULT_SETTINGS, 0);
      expect(report.weeks.length).toBe(1);
      expect(report.weeks[0].totalWorked).toBe(8 * 3600000);
    });
  });

  // ─── Netto je Zeile (#551) ───────────────────────────────────────────────────
  describe('Netto je Tag und Woche (#551)', () => {
    const brk = (day: number, h: number, min: number, lenMin: number) => ({
      id: `b${day}${h}${min}`, name: 'Pause', isAutomatic: false,
      start: d(2026, 4, day, h, min), end: d(2026, 4, day, h, min + lenMin),
    });
    const entry = (day: number, breaks: Break[]) =>
      makeWorkEntry({ date: d(2026, 4, day), workStart: d(2026, 4, day, 8), workEnd: d(2026, 4, day, 17), breaks });

    it('Woche: Tag netto = brutto − Pausen, brutto bleibt', () => {
      const r = calculateWeeklyReport([entry(21, [brk(21, 12, 0, 30)])], d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(r.days[0].worked).toBe(9 * 3600000);
      expect(r.days[0].netWorked).toBe(8.5 * 3600000);
    });

    it('Woche: offene Pause zählt nicht, Tag ohne Pause netto = brutto', () => {
      const open = { id: 'o', name: 'Pause', isAutomatic: false, start: d(2026, 4, 21, 12), end: undefined };
      const r = calculateWeeklyReport([entry(21, [open]), entry(22, [])], d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(r.days.map(x => x.netWorked)).toEqual([9 * 3600000, 9 * 3600000]);
    });

    it('Woche: Pausen länger als die Arbeitszeit werden nicht bei 0 gekappt (wie das Backend)', () => {
      const e = makeWorkEntry({
        date: d(2026, 4, 21), workStart: d(2026, 4, 21, 8), workEnd: d(2026, 4, 21, 9),
        breaks: [brk(21, 8, 0, 30), brk(21, 8, 30, 30), brk(21, 9, 0, 30)],
      });
      const r = calculateWeeklyReport([e], d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(r.days[0].netWorked).toBe(-30 * 60000);
    });

    it('Woche: Urlaub zählt mit dem Tagessoll, netto = brutto', () => {
      const v = makeWorkEntry({ date: d(2026, 4, 21), type: WorkEntryType.Vacation });
      const r = calculateWeeklyReport([v], d(2026, 4, 21), DEFAULT_SETTINGS);
      expect(r.days[0].netWorked).toBe(DAILY_MS);
      expect(r.days[0].worked).toBe(DAILY_MS);
    });

    it('Monat: Tage und Wochen netto; Summe der Wochen-Netto = Gesamt − Pausen', () => {
      const entries = [entry(20, [brk(20, 12, 0, 30)]), entry(21, [brk(21, 12, 0, 45)]), entry(28, [brk(28, 12, 0, 30)])];
      const r = calculateMonthlyReport(entries, d(2026, 4, 1), DEFAULT_SETTINGS, 0);
      expect(r.days.map(x => x.netWorked)).toEqual([8.5 * 3600000, 8.25 * 3600000, 8.5 * 3600000]);
      expect(r.weeks.map(w => w.totalWorked)).toEqual([18 * 3600000, 9 * 3600000]);
      expect(r.weeks.map(w => w.netWorked)).toEqual([16.75 * 3600000, 8.5 * 3600000]);
      expect(r.weeks.reduce((s, w) => s + w.netWorked, 0)).toBe(r.totalWorked - r.totalBreaks);
    });
  });

  // ─── Abwesenheit an einem freien Tag (#535) ────────────────────────────────
  // 2026-04-25 = Samstag, 2026-04-26 = Sonntag (Mo–Fr-Vertrag: freie Tage).

  describe('Abwesenheit an einem freien Tag (#535)', () => {
    it.each([WorkEntryType.Vacation, WorkEntryType.Sick, WorkEntryType.Holiday])(
      'Tag: %s am Samstag → Soll = geleistet = Tagessoll, keine Überstunden', (type) => {
        const stat = calculateDailyStat([makeWorkEntry({ date: d(2026, 4, 25), type })], d(2026, 4, 25), DEFAULT_SETTINGS);
        expect(stat).toEqual({ target: DAILY_MS, worked: DAILY_MS, overtime: 0 });
      });

    it('Tag: manuelle Überstunden am Abwesenheits-Eintrag zählen weiter', () => {
      const entries = [makeWorkEntry({ date: d(2026, 4, 25), type: WorkEntryType.Vacation, manualOvertimeMinutes: 30 })];
      const stat = calculateDailyStat(entries, d(2026, 4, 25), DEFAULT_SETTINGS);
      expect(stat).toEqual({ target: DAILY_MS, worked: DAILY_MS, overtime: 30 * 60000 });
    });

    it('Tag: Abwesenheit am Vertrags-Wochentag unverändert', () => {
      const stat = calculateDailyStat(
        [makeWorkEntry({ date: d(2026, 4, 24), type: WorkEntryType.Sick })], d(2026, 4, 24), DEFAULT_SETTINGS);
      expect(stat).toEqual({ target: DAILY_MS, worked: DAILY_MS, overtime: 0 });
    });

    it('Tag: Arbeit am freien Tag unverändert (kein Soll, alles Überstunden)', () => {
      const entries = [makeWorkEntry({ date: d(2026, 4, 25), workStart: d(2026, 4, 25, 8), workEnd: d(2026, 4, 25, 12) })];
      const stat = calculateDailyStat(entries, d(2026, 4, 25), DEFAULT_SETTINGS);
      expect(stat).toEqual({ target: 0, worked: 4 * 3600000, overtime: 4 * 3600000 });
    });

    it('Tag: freier Tag ohne Eintrag hat kein Soll', () => {
      expect(calculateDailyStat([], d(2026, 4, 25), DEFAULT_SETTINGS)).toEqual({ target: 0, worked: 0, overtime: 0 });
    });

    it('Woche: Urlaub am Samstag und Krank am Sonntag erzeugen keine Überstunden', () => {
      const entries = [
        makeWorkEntry({ date: d(2026, 4, 20), workStart: d(2026, 4, 20, 8), workEnd: d(2026, 4, 20, 16) }),
        makeWorkEntry({ date: d(2026, 4, 25), type: WorkEntryType.Vacation }),
        makeWorkEntry({ date: d(2026, 4, 26), type: WorkEntryType.Sick }),
      ];
      const report = calculateWeeklyReport(entries, d(2026, 4, 22), DEFAULT_SETTINGS);
      expect(report.totalWorked).toBe(3 * DAILY_MS);
      expect(report.workDays).toBe(3);
      expect(report.overtime).toBe(0); // vor #535: 16h
    });

    it('Woche: Arbeit am Samstag bleibt Überstunden', () => {
      const entries = [
        makeWorkEntry({ date: d(2026, 4, 20), workStart: d(2026, 4, 20, 8), workEnd: d(2026, 4, 20, 16) }),
        makeWorkEntry({ date: d(2026, 4, 25), workStart: d(2026, 4, 25, 8), workEnd: d(2026, 4, 25, 12) }),
      ];
      const report = calculateWeeklyReport(entries, d(2026, 4, 22), DEFAULT_SETTINGS);
      expect(report.overtime).toBe(4 * 3600000);
    });

    it('Woche/Tag: Feiertag und Arbeit am selben freien Tag – Soll zählt einmal', () => {
      const entries = [
        makeWorkEntry({ date: d(2026, 4, 25), type: WorkEntryType.Holiday }),
        makeWorkEntry({ date: d(2026, 4, 25), workStart: d(2026, 4, 25, 8), workEnd: d(2026, 4, 25, 10) }),
      ];
      const report = calculateWeeklyReport(entries, d(2026, 4, 25), DEFAULT_SETTINGS);
      const stat = calculateDailyStat(entries, d(2026, 4, 25), DEFAULT_SETTINGS);
      expect(report.workDays).toBe(1);
      expect(report.overtime).toBe(2 * 3600000);
      expect(stat).toEqual({ target: DAILY_MS, worked: DAILY_MS + 2 * 3600000, overtime: 2 * 3600000 });
    });

    it('Monat: Abwesenheit am freien Tag ohne Überstunden, manuelle zählen', () => {
      const entries = [
        makeWorkEntry({ date: d(2026, 4, 25), type: WorkEntryType.Vacation, manualOvertimeMinutes: 15 }),
        makeWorkEntry({ date: d(2026, 4, 24), type: WorkEntryType.Vacation }),
      ];
      const report = calculateMonthlyReport(entries, d(2026, 4, 1), DEFAULT_SETTINGS, 0);
      expect(report.workDays).toBe(2);
      expect(report.totalWorked).toBe(2 * DAILY_MS);
      expect(report.monthlyOvertime).toBe(15 * 60000); // vor #535: 8h 15min
    });

    it('ohne eingestellte Arbeitstage: Soll und geleistet 0, kein Fehler', () => {
      const none: UserSettings = { ...DEFAULT_SETTINGS, workdays: [] };
      const entries = [makeWorkEntry({ date: d(2026, 4, 25), type: WorkEntryType.Vacation })];
      expect(calculateDailyStat(entries, d(2026, 4, 25), none)).toEqual({ target: 0, worked: 0, overtime: 0 });
      expect(calculateWeeklyReport(entries, d(2026, 4, 25), none).overtime).toBe(0);
      const month = calculateMonthlyReport(entries, d(2026, 4, 1), none, 0);
      expect(month.monthlyOvertime).toBe(0);
      expect(month.workDays).toBe(1);
    });
  });

  // ─── Offene Einträge und doppelte Abwesenheit (#536 F4, wie das Backend) ─────
  // 2026-06-03 = Mittwoch, 2026-06-04 = Donnerstag (Vertrags-Wochentage).

  describe('Offene Einträge und doppelte Abwesenheit (#536 F4)', () => {
    const closedBreak = { id: 'b', name: 'Pause', isAutomatic: false, start: d(2026, 6, 4, 12), end: d(2026, 6, 4, 12, 45) };

    it('Woche/Monat: Eintrag ohne Ende zählt nicht (kein Soll, keine Pause, keine manuellen Überstunden), Tag mit 0', () => {
      const open = makeWorkEntry({
        date: d(2026, 6, 4), workStart: d(2026, 6, 4, 9), breaks: [closedBreak], manualOvertimeMinutes: 20,
      });
      const week = calculateWeeklyReport([open], d(2026, 6, 4), DEFAULT_SETTINGS);
      expect(week.days.map(x => [x.worked, x.netWorked])).toEqual([[0, 0]]);
      expect(week.totalBreaks).toBe(0);
      expect(week.workDays).toBe(0);
      expect(week.overtime).toBe(0); // vor F4: −8h 45min
      expect(week.avgPerDay).toBe(0);

      const month = calculateMonthlyReport([open], d(2026, 6, 1), DEFAULT_SETTINGS, 0);
      expect(month.days.map(x => [x.worked, x.netWorked])).toEqual([[0, 0]]);
      expect(month.weeks.map(w => [w.totalWorked, w.netWorked])).toEqual([[0, 0]]);
      expect(month.totalBreaks).toBe(0);
      expect(month.workDays).toBe(0);
      expect(month.monthlyOvertime).toBe(0);
    });

    it('Woche: Arbeitseintrag ohne Start zählt nicht', () => {
      const noStart = makeWorkEntry({ date: d(2026, 6, 4), breaks: [closedBreak], manualOvertimeMinutes: 20 });
      const week = calculateWeeklyReport([noStart], d(2026, 6, 4), DEFAULT_SETTINGS);
      expect(week.totalBreaks).toBe(0);
      expect(week.overtime).toBe(0);
      expect(week.days[0].netWorked).toBe(0);
    });

    it('Woche: offener Eintrag neben abgeschlossenem Tag verändert nur die Tagesliste', () => {
      const entries = [
        makeWorkEntry({ date: d(2026, 6, 3), workStart: d(2026, 6, 3, 8), workEnd: d(2026, 6, 3, 17) }),
        makeWorkEntry({ date: d(2026, 6, 4), workStart: d(2026, 6, 4, 9) }),
      ];
      const week = calculateWeeklyReport(entries, d(2026, 6, 4), DEFAULT_SETTINGS);
      expect(week.workDays).toBe(1);
      expect(week.overtime).toBe(3600000);
      expect(week.avgPerDay).toBe(9 * 3600000);
      expect(week.days.map(x => x.worked)).toEqual([9 * 3600000, 0]);
    });

    it('Woche/Monat: zwei Abwesenheiten am selben Tag zählen einmal, manuelle Überstunden beider zählen', () => {
      const entries = [
        makeWorkEntry({ date: d(2026, 6, 3), type: WorkEntryType.Vacation, manualOvertimeMinutes: 10 }),
        makeWorkEntry({ date: d(2026, 6, 3), type: WorkEntryType.Sick, manualOvertimeMinutes: 5 }),
      ];
      const week = calculateWeeklyReport(entries, d(2026, 6, 3), DEFAULT_SETTINGS);
      expect(week.totalWorked).toBe(DAILY_MS);
      expect(week.days.map(x => x.worked)).toEqual([DAILY_MS]);
      expect(week.workDays).toBe(1);
      expect(week.overtime).toBe(15 * 60000); // vor F4: 8h 15min

      const month = calculateMonthlyReport(entries, d(2026, 6, 1), DEFAULT_SETTINGS, 0);
      expect(month.totalWorked).toBe(DAILY_MS);
      expect(month.weeks.map(w => w.totalWorked)).toEqual([DAILY_MS]);
      expect(month.monthlyOvertime).toBe(15 * 60000);
    });

    it('Tag: zwei Abwesenheiten einmal, manuelle Überstunden am offenen Eintrag zählen nicht', () => {
      const entries = [
        makeWorkEntry({ date: d(2026, 6, 3), type: WorkEntryType.Vacation, manualOvertimeMinutes: 10 }),
        makeWorkEntry({ date: d(2026, 6, 3), type: WorkEntryType.Sick }),
        makeWorkEntry({ date: d(2026, 6, 3), workStart: d(2026, 6, 3, 9), manualOvertimeMinutes: 30 }),
      ];
      expect(calculateDailyStat(entries, d(2026, 6, 3), DEFAULT_SETTINGS))
        .toEqual({ target: DAILY_MS, worked: DAILY_MS, overtime: 10 * 60000 });
    });
  });
});

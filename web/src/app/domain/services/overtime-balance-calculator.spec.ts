import {
  activateOvertimeLedger,
  calculateOvertimeBalance,
  dayOvertimeMs,
  settingsAt,
} from './overtime-balance-calculator';
import { OvertimeLedger } from '../models/overtime-balance.models';
import { WorkEntry, WorkEntryType } from '../../shared/models/index';

/**
 * Ergänzungen zur Saldo-Parität (#536, W2), die `cases.json` nicht abdeckt: `lastCountedWorkEnd`, Rundung negativer
 * halber Minuten (kaufmännisch weg von 0 wie `MidpointRounding.AwayFromZero`), Soll-Historie vor dem ersten Eintrag,
 * Arbeitseintrag ohne Start. Zeitpunkte sind absolute Instants, Kalendertage kommen aus der `id`: zonenunabhängig.
 */

const SETTINGS = { weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5] };

function entry(id: string, extra: Partial<WorkEntry> = {}): WorkEntry {
  const [y, m, d] = id.split('-').map(Number);
  return {
    id,
    date: new Date(y, m - 1, d),
    breaks: [],
    isManuallyEntered: false,
    type: WorkEntryType.Work,
    ...extra,
  };
}

function ledger(extra: Partial<OvertimeLedger> = {}): OvertimeLedger {
  return { startDate: '2027-01-18', startBalanceMs: 0, corrections: [], targetHistory: [], ...extra };
}

describe('overtime-balance-calculator (#536)', () => {
  it('lastCountedWorkEnd ist das späteste Ende der gezählten Arbeitseinträge', () => {
    const r = calculateOvertimeBalance(
      [
        entry('2027-01-18', { workStart: new Date('2027-01-18T08:00:00Z'), workEnd: new Date('2027-01-18T16:00:00Z') }),
        entry('2027-01-19', { workStart: new Date('2027-01-19T08:00:00Z'), workEnd: new Date('2027-01-19T17:00:00Z') }),
        entry('2027-01-20', { workStart: new Date('2027-01-20T08:00:00Z') }),
        // nach dem Bezugstag: zählt nicht
        entry('2027-01-22', { workStart: new Date('2027-01-22T08:00:00Z'), workEnd: new Date('2027-01-22T18:00:00Z') }),
      ],
      ledger(),
      '2027-01-21',
      SETTINGS,
    );
    expect(r.lastCountedWorkEnd?.toISOString()).toBe('2027-01-19T17:00:00.000Z');
    expect(r.openEntryDates).toEqual(['2027-01-20']);
  });

  it('lastCountedWorkEnd ist null ohne gezählte Arbeit', () => {
    const r = calculateOvertimeBalance([entry('2027-01-18', { type: WorkEntryType.Vacation })], ledger(), '2027-01-18', SETTINGS);
    expect(r.lastCountedWorkEnd).toBeNull();
  });

  it('Arbeitseintrag ohne Start zählt nicht und ist nicht offen', () => {
    const r = calculateOvertimeBalance(
      [entry('2027-01-18', { workEnd: new Date('2027-01-18T16:00:00Z'), manualOvertimeMinutes: 30 })],
      ledger(),
      '2027-01-18',
      SETTINGS,
    );
    expect(r.balanceMs).toBe(0);
    expect(r.openEntryDates).toEqual([]);
  });

  it('rundet einen negativen Startwert mit halber Minute weg von 0', () => {
    // Tag: 8 h 00 min 30 s Arbeit, Soll 8 h → +30 s; alter Saldo 0 → −0,5 min → −1 (nicht −0).
    const day = entry('2027-01-20', {
      workStart: new Date('2027-01-20T08:00:00Z'),
      workEnd: new Date('2027-01-20T16:00:30Z'),
    });
    const a = activateOvertimeLedger([day], 0, new Date('2027-01-20T18:00:00Z'), '2027-01-20', 'UTC', SETTINGS);
    expect(a).toEqual({ startDate: '2027-01-20', startMinutes: -1, startAdjustmentMinutes: -1, referenceDayIncluded: true });
  });

  it('ohne Saldo-Dokument und ohne lastUpdated bleibt der Startwert 0', () => {
    const day = entry('2027-01-20', { workStart: new Date('2027-01-20T08:00:00Z'), workEnd: new Date('2027-01-20T17:00:00Z') });
    expect(activateOvertimeLedger([day], null, null, '2027-01-20', 'Europe/Berlin', SETTINGS)).toEqual({
      startDate: '2027-01-20',
      startMinutes: 0,
      startAdjustmentMinutes: 0,
      referenceDayIncluded: false,
    });
  });

  it('settingsAt: vor dem ersten Eintrag gilt der früheste, ohne Historie der Rückfall', () => {
    const history = [
      { from: '2027-02-01', weeklyTargetHours: 30, workdays: [1, 2, 3] },
      { from: '2027-01-10', weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5] },
    ];
    expect(settingsAt(history, '2027-01-01', SETTINGS).weeklyTargetHours).toBe(40);
    expect(settingsAt(history, '2027-02-01', SETTINGS)).toEqual({ weeklyTargetHours: 30, workdays: [1, 2, 3] });
    expect(settingsAt([], '2027-02-01', SETTINGS)).toBe(SETTINGS);
  });

  it('dayOvertimeMs: Arbeit am freien Tag ohne Soll, laufende Pause zählt nicht', () => {
    const saturday = entry('2027-01-23', {
      workStart: new Date('2027-01-23T08:00:00Z'),
      workEnd: new Date('2027-01-23T10:00:00Z'),
      breaks: [{ id: 'b', name: 'P', isAutomatic: false, start: new Date('2027-01-23T09:00:00Z') }],
    });
    expect(dayOvertimeMs([saturday], '2027-01-23', SETTINGS)).toBe(2 * 3_600_000);
  });
});

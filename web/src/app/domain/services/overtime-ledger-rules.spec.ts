import {
  MAX_CORRECTION_MINUTES,
  applyTargetChange,
  differenceToTarget,
  isValidCorrectionMs,
  normalizeCorrectionNote,
} from './overtime-ledger-rules';

describe('applyTargetChange (#536, Gast-Soll-Historie)', () => {
  const start = '2027-01-04';
  const base = [{ from: start, weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5] }];

  it('hängt eine Änderung ab dem Tag an', () => {
    expect(applyTargetChange(base, start, '2027-02-01', { weeklyTargetHours: 30, workdays: [4, 1, 2] })).toEqual([
      ...base,
      { from: '2027-02-01', weeklyTargetHours: 30, workdays: [1, 2, 4] },
    ]);
  });

  it('gleiche Werte ergeben keinen Eintrag', () => {
    expect(applyTargetChange(base, start, '2027-02-01', { weeklyTargetHours: 40, workdays: [5, 4, 3, 2, 1] })).toEqual(base);
  });

  it('vor dem Stichtag gilt die Änderung ab dem Stichtag und ersetzt den ersten Eintrag', () => {
    expect(applyTargetChange(base, start, '2026-12-01', { weeklyTargetHours: 35, workdays: [1, 2, 3, 4, 5] })).toEqual([
      { from: start, weeklyTargetHours: 35, workdays: [1, 2, 3, 4, 5] },
    ]);
  });

  it('Einträge ab dem Tag fallen weg (gleicher Tag ersetzt)', () => {
    const history = [...base, { from: '2027-02-01', weeklyTargetHours: 30, workdays: [1, 2, 3] }];
    expect(applyTargetChange(history, start, '2027-02-01', { weeklyTargetHours: 20, workdays: [1] })).toEqual([
      ...base,
      { from: '2027-02-01', weeklyTargetHours: 20, workdays: [1] },
    ]);
  });

  it('Zurück auf den Wert davor: der spätere Eintrag fällt weg, kein neuer', () => {
    const history = [...base, { from: '2027-02-01', weeklyTargetHours: 30, workdays: [1, 2, 3] }];
    expect(applyTargetChange(history, start, '2027-02-01', { weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5] })).toEqual(base);
  });
});

describe('differenceToTarget (#536 W4, Port OvertimeLedgerRules.DifferenceToTarget)', () => {
  const MIN = 60_000;

  it('Ziel minus Saldo in ganzen Minuten', () => {
    expect(differenceToTarget(90 * MIN, 30 * MIN)).toBe(60 * MIN);
    expect(differenceToTarget(-30 * MIN, 30 * MIN)).toBe(-60 * MIN);
    expect(differenceToTarget(30 * MIN, 30 * MIN)).toBe(0);
  });

  it('rundet kaufmännisch (halbe Minute vom Nullpunkt weg)', () => {
    expect(differenceToTarget(0, -30_000)).toBe(MIN);
    expect(differenceToTarget(0, 30_000)).toBe(-MIN);
    expect(differenceToTarget(0, 29_999)).toBe(0);
    expect(differenceToTarget(0, -89_999)).toBe(MIN);
  });

  it('liefert nie -0', () => {
    expect(Object.is(differenceToTarget(0, 1), 0)).toBe(true);
  });
});

describe('isValidCorrectionMs / normalizeCorrectionNote (#536 W4)', () => {
  it('nur ganze Minuten bis 100 000 min', () => {
    expect(isValidCorrectionMs(60_000)).toBe(true);
    expect(isValidCorrectionMs(-MAX_CORRECTION_MINUTES * 60_000)).toBe(true);
    expect(isValidCorrectionMs((MAX_CORRECTION_MINUTES + 1) * 60_000)).toBe(false);
    expect(isValidCorrectionMs(30_000)).toBe(false);
  });

  it('Notiz getrimmt, leer = ohne, über 200 Zeichen = ungültig', () => {
    expect(normalizeCorrectionNote('  Urlaub  ')).toBe('Urlaub');
    expect(normalizeCorrectionNote('   ')).toBeNull();
    expect(normalizeCorrectionNote(undefined)).toBeNull();
    expect(normalizeCorrectionNote(' ' + 'x'.repeat(200) + ' ')).toBe('x'.repeat(200));
    expect(normalizeCorrectionNote('x'.repeat(201))).toBe(false);
  });
});

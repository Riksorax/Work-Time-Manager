import { applyTargetChange } from './overtime-ledger-rules';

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

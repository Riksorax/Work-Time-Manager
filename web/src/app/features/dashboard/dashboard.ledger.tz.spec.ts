import { TestBed } from '@angular/core/testing';
import { signal } from '@angular/core';
import { BehaviorSubject, defer, of } from 'rxjs';
import { DashboardService } from './dashboard.service';
import { WorkEntryService } from '../../core/services/work-entry';
import { OvertimeService } from '../../core/services/overtime';
import { SettingsService } from '../../core/services/settings';
import { AuthService } from '../../core/auth/auth';
import { WorkProfileService } from '../../core/services/work-profile';
import { createFakeWorkProfile } from '../../shared/testing/work-profile-fake';
import { ledgerBalance } from '../../shared/testing/overtime-balance-fake';
import { entryDto, mapWorkEntryDtos } from '../../shared/testing/mapped-entries';
import { DEFAULT_SETTINGS, UserSettings, WorkEntry } from '../../shared/models/index';

/**
 * Zonen-Regression (#536, W3): Der an `getBalance` gesendete Bezugstag und der Abzug des Tagesanteils hängen am
 * Kalendertag des Eintrags (aus der `id`, über den echten Mapper mit UTC-Mitternachts-`date`), nie an UTC-Feldern.
 * Westlich von UTC (Los Angeles) läge `date` sonst am Vortag. Läuft in CI zusätzlich unter LA und Auckland.
 */

const MIN = 60_000;

function setup(entry: WorkEntry) {
  const settings$ = new BehaviorSubject<UserSettings>({ ...DEFAULT_SETTINGS, bundesland: null });
  const user = signal<{ uid: string } | null>({ uid: 'u1' });
  const getBalance = vi.fn(async (date: string) => ledgerBalance(date, 120 * MIN, 30 * MIN));
  TestBed.resetTestingModule();
  TestBed.configureTestingModule({
    providers: [
      { provide: WorkEntryService, useValue: {
        getTodayEntry: () => defer(() => of(entry)),
        emptyEntry: (d: Date) => ({ ...entry, id: 'x', date: d, workStart: undefined, workEnd: undefined, breaks: [] }),
        saveEntry: vi.fn().mockResolvedValue(undefined),
        getEntriesForMonthOnce: async () => [entry],
      } },
      { provide: OvertimeService, useValue: { getBalance, saveOvertime: vi.fn(), saveLastUpdateDate: vi.fn() } },
      { provide: SettingsService, useValue: { getSettings: () => settings$.asObservable(), saveSettings: vi.fn() } },
      { provide: AuthService, useValue: { user, get uid() { return user()?.uid ?? null; } } },
      { provide: WorkProfileService, useValue: createFakeWorkProfile() },
    ],
  });
  return { svc: TestBed.inject(DashboardService), getBalance };
}

describe('DashboardService ledger: Bezugstag zonensicher (#536)', () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => {
    TestBed.resetTestingModule();
    vi.useRealTimers();
  });

  it('abgeschlossener Eintrag (Mapper, UTC-Mitternacht): Bezugstag = id-Tag, Tagesanteil wird abgezogen', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
    const [entry] = await mapWorkEntryDtos([entryDto('2026-10-05', undefined, {
      workStart: new Date(2026, 9, 5, 8, 0).toISOString(),
      workEnd: new Date(2026, 9, 5, 16, 30).toISOString(),
      breaks: [{ id: 'b', name: 'Pause', isAutomatic: false,
        start: new Date(2026, 9, 5, 12, 0).toISOString(), end: new Date(2026, 9, 5, 12, 30).toISOString() }],
    })]);
    const h = setup(entry);
    await vi.advanceTimersByTimeAsync(0);
    expect(h.getBalance).toHaveBeenCalledWith('2026-10-05', 'default');
    expect(h.svc.dailyOvertime()).toBe(0);
    expect(h.svc.totalOvertime()).toBe(90 * MIN); // 120 − 30 + 0
  });

  it('laufender Vortag nach Mitternacht: Bezugstag = heutiger lokaler Kalendertag, kein Abzug', async () => {
    vi.setSystemTime(new Date(2026, 9, 6, 0, 30));
    const [entry] = await mapWorkEntryDtos([entryDto('2026-10-05', undefined, {
      workStart: new Date(2026, 9, 5, 16, 0).toISOString(),
    })]);
    const h = setup(entry);
    await vi.advanceTimersByTimeAsync(0);
    expect(h.getBalance).toHaveBeenCalledWith('2026-10-06', 'default');
    // Live-Anteil wie bisher aus den erfassten Pausen: 16:00 bis 00:30 = 8,5 h − 8 h Soll = +30 min; Basis 120 ohne Abzug.
    expect(h.svc.totalOvertime()).toBe(150 * MIN);
  });
});

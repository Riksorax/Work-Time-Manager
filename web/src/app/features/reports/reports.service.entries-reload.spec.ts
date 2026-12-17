import { TestBed } from '@angular/core/testing';
import { signal } from '@angular/core';
import { Router } from '@angular/router';
import { BehaviorSubject, Subject, of } from 'rxjs';
import { ReportsService } from './reports.service';
import { EntriesRevisionService } from './entries-revision';
import { AuthService } from '../../core/auth/auth';
import { ProfileService } from '../../core/services/profile';
import { SettingsService } from '../../core/services/settings';
import { WorkEntryService } from '../../core/services/work-entry';
import { WorkProfileService } from '../../core/services/work-profile';
import { ApiClient } from '../../core/services/api-client';
import { LeaveBalanceService } from '../../core/services/leave-balance';
import { DEFAULT_SETTINGS, WorkEntry, WorkEntryType } from '../../shared/models/index';
import { MonthlyReport, WeeklyReport } from '../../domain/models/reports.models';
import { createFakeWorkProfile } from '../../shared/testing/work-profile-fake';

/**
 * #536 (W3): Der Saldo im Monatsbericht und der Trend kommen vom Backend und hängen an den Einträgen. Ändert sich der
 * Einträge-Snapshot des angezeigten Monats inhaltlich, laden Tages-, Wochen- und Monatsbericht neu (über
 * `EntriesRevisionService`). Der Monatsbericht sendet den heutigen lokalen Kalendertag als `date`.
 */
describe('ReportsService - Neuladen bei geänderten Einträgen (#536)', () => {
  let entries$: Subject<WorkEntry[]>;
  let api: { getDailyReport: ReturnType<typeof vi.fn>; getWeeklyReport: ReturnType<typeof vi.fn>;
    getMonthlyReport: ReturnType<typeof vi.fn> };

  const entry = (id: string, end: number): WorkEntry => ({
    id, date: new Date(2026, 9, 5), type: WorkEntryType.Work, breaks: [], isManuallyEntered: false,
    workStart: new Date(2026, 9, 5, 8, 0), workEnd: new Date(2026, 9, 5, end, 0),
  });

  function create(): ReportsService {
    entries$ = new Subject<WorkEntry[]>();
    api = {
      getDailyReport: vi.fn(() => of({ target: 0, worked: 0, overtime: 0 })),
      getWeeklyReport: vi.fn(() => of({} as WeeklyReport)),
      getMonthlyReport: vi.fn(() => of({} as MonthlyReport)),
    };
    TestBed.configureTestingModule({
      providers: [
        { provide: AuthService, useValue: { user$: new BehaviorSubject({ uid: 'u1' }), user: signal({ uid: 'u1' }) } },
        { provide: WorkProfileService, useValue: createFakeWorkProfile() },
        { provide: WorkEntryService, useValue: { getEntriesForMonth: () => entries$.asObservable() } },
        { provide: SettingsService, useValue: { getSettings: () => of({ ...DEFAULT_SETTINGS }) } },
        { provide: ProfileService, useValue: { isPremium: signal(true) } },
        { provide: ApiClient, useValue: api },
        { provide: Router, useValue: { navigate: vi.fn() } },
        { provide: LeaveBalanceService, useValue: { refresh: vi.fn() } },
      ],
    });
    const svc = TestBed.inject(ReportsService);
    TestBed.tick();
    return svc;
  }

  afterEach(() => {
    TestBed.resetTestingModule();
    vi.useRealTimers();
  });

  const calls = (): number[] => [
    api.getDailyReport.mock.calls.length, api.getWeeklyReport.mock.calls.length, api.getMonthlyReport.mock.calls.length,
  ];

  it('erster Snapshot lädt nicht zusätzlich, ein geänderter lädt alle drei Berichte neu, ein gleicher nicht', () => {
    create();
    expect(calls()).toEqual([1, 1, 1]);
    entries$.next([entry('2026-10-05', 16)]);
    TestBed.tick();
    expect(calls()).toEqual([1, 1, 1]);
    entries$.next([entry('2026-10-05', 17)]);
    TestBed.tick();
    expect(calls()).toEqual([2, 2, 2]);
    entries$.next([entry('2026-10-05', 17)]);
    TestBed.tick();
    expect(calls()).toEqual([2, 2, 2]);
  });

  it('Revision von außen (z. B. Trend-Dienst geteilt) lädt ebenfalls neu', () => {
    create();
    TestBed.inject(EntriesRevisionService).bump();
    TestBed.tick();
    expect(calls()).toEqual([2, 2, 2]);
  });

  it('Monatsbericht sendet den heutigen lokalen Kalendertag als date', () => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date(2026, 9, 5, 23, 30));
    create();
    expect(api.getMonthlyReport.mock.calls[0][3]).toBe('2026-10-05');
  });
});

import { TestBed } from '@angular/core/testing';
import { signal } from '@angular/core';
import { Router } from '@angular/router';
import { BehaviorSubject, Subject, of } from 'rxjs';
import { ReportsService } from './reports.service';
import { AuthService } from '../../core/auth/auth';
import { ProfileService } from '../../core/services/profile';
import { SettingsService } from '../../core/services/settings';
import { WorkEntryService } from '../../core/services/work-entry';
import { WorkProfileService } from '../../core/services/work-profile';
import { ApiClient } from '../../core/services/api-client';
import { LeaveBalanceService } from '../../core/services/leave-balance';
import { DEFAULT_SETTINGS, UserSettings } from '../../shared/models/index';
import { DailyStat, MonthlyReport, WeeklyReport } from '../../domain/models/reports.models';
import { createFakeWorkProfile, FakeWorkProfile } from '../../shared/testing/work-profile-fake';

/**
 * #597: Die API-Berichte hängen am Settings-Snapshot (Firestore `onSnapshot`). Er kommt erst, wenn der PATCH am Server
 * liegt; danach laden Tages-, Wochen- und Monatsbericht neu. Ein Snapshot mit unveränderten Werten lädt nicht neu.
 */
describe('ReportsService - Neuladen bei geänderten Einstellungen (#597)', () => {
  let settings$: Subject<UserSettings>;
  let profile: FakeWorkProfile;
  let api: { getDailyReport: ReturnType<typeof vi.fn>; getWeeklyReport: ReturnType<typeof vi.fn>;
    getMonthlyReport: ReturnType<typeof vi.fn> };

  const daily = (target: number): DailyStat => ({ target, worked: 0, overtime: -target });

  function create(user: { uid: string } | null = { uid: 'u1' }): ReportsService {
    settings$ = new Subject<UserSettings>();
    profile = createFakeWorkProfile();
    let n = 0;
    api = {
      getDailyReport: vi.fn(() => of(daily(++n))),
      getWeeklyReport: vi.fn(() => of({} as WeeklyReport)),
      getMonthlyReport: vi.fn(() => of({} as MonthlyReport)),
    };
    TestBed.configureTestingModule({
      providers: [
        { provide: AuthService, useValue: { user$: new BehaviorSubject(user), user: signal(user) } },
        { provide: WorkProfileService, useValue: profile },
        { provide: WorkEntryService, useValue: { getEntriesForMonth: () => of([]) } },
        { provide: SettingsService, useValue: { getSettings: () => settings$.asObservable() } },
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

  afterEach(() => TestBed.resetTestingModule());

  const calls = (): number[] => [
    api.getDailyReport.mock.calls.length, api.getWeeklyReport.mock.calls.length, api.getMonthlyReport.mock.calls.length,
  ];

  it('lädt erst mit dem ersten Snapshot (nicht mit dem Default) und genau einmal', () => {
    const svc = create();
    expect(calls()).toEqual([0, 0, 0]);
    settings$.next({ ...DEFAULT_SETTINGS, weeklyTargetHours: 35 });
    TestBed.tick();
    expect(calls()).toEqual([1, 1, 1]);
    expect(svc.dailyStat().target).toBe(1);
  });

  it('ein geänderter Snapshot lädt alle drei Berichte neu', () => {
    const svc = create();
    settings$.next({ ...DEFAULT_SETTINGS });
    TestBed.tick();
    settings$.next({ ...DEFAULT_SETTINGS, weeklyTargetHours: 30 });
    TestBed.tick();
    expect(calls()).toEqual([2, 2, 2]);
    expect(svc.dailyStat().target).toBe(2);
  });

  it('auch eine Änderung der Arbeitstage lädt neu', () => {
    create();
    settings$.next({ ...DEFAULT_SETTINGS });
    TestBed.tick();
    settings$.next({ ...DEFAULT_SETTINGS, workdays: [1, 2, 3] });
    TestBed.tick();
    expect(calls()).toEqual([2, 2, 2]);
  });

  it('ein Snapshot mit gleichen Werten (neues Objekt) lädt nicht neu', () => {
    create();
    settings$.next({ ...DEFAULT_SETTINGS });
    TestBed.tick();
    settings$.next({ ...DEFAULT_SETTINGS });
    TestBed.tick();
    expect(calls()).toEqual([1, 1, 1]);
  });

  it('lädt mit dem aktiven Profil neu', () => {
    create();
    profile.set('B');
    settings$.next({ ...DEFAULT_SETTINGS });
    TestBed.tick();
    settings$.next({ ...DEFAULT_SETTINGS, weeklyTargetHours: 20 });
    TestBed.tick();
    expect(api.getDailyReport.mock.calls.at(-1)?.[3]).toBe('B');
    expect(api.getMonthlyReport.mock.calls.at(-1)?.[2]).toBe('B');
  });

  it('ein Fehler im Settings-Stream blockiert die Berichte nicht', () => {
    create();
    settings$.error(new Error('permission-denied'));
    TestBed.tick();
    expect(calls()).toEqual([1, 1, 1]);
  });

  it('Gast: keine API-Aufrufe, auch nach Änderungen', () => {
    create(null);
    settings$.next({ ...DEFAULT_SETTINGS });
    settings$.next({ ...DEFAULT_SETTINGS, weeklyTargetHours: 30 });
    TestBed.tick();
    expect(calls()).toEqual([0, 0, 0]);
  });
});

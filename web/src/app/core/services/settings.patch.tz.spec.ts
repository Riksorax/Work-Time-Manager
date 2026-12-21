import { TestBed } from '@angular/core/testing';
import { Firestore } from '@angular/fire/firestore';
import { of } from 'rxjs';
import { SettingsService } from './settings';
import { AuthService } from '../auth/auth';
import { ApiClient } from './api-client';
import { WorkProfileService } from './work-profile';
import { createFakeWorkProfile } from '../../shared/testing/work-profile-fake';

/**
 * Zonen-Regressionstest (#597): `effectiveDate` ist der lokale Kalendertag, nie der UTC-Tag (`toISOString`).
 * Kurz nach Mitternacht (Auckland: UTC noch Vortag) und kurz vor Mitternacht (Los Angeles: UTC schon Folgetag)
 * würde eine UTC-Ableitung den falschen Tag liefern. Behauptet wird nur über lokale Konstruktoren.
 */
describe('SettingsService.updateSettings effectiveDate (Zonen, #597)', () => {
  let patchSettings: ReturnType<typeof vi.fn>;

  function setup(): SettingsService {
    patchSettings = vi.fn().mockResolvedValue(undefined);
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: Firestore, useValue: {} },
        { provide: AuthService, useValue: { user$: of(null), uid: 'u1' } },
        { provide: ApiClient, useValue: { patchSettings } },
        { provide: WorkProfileService, useValue: createFakeWorkProfile() },
      ],
    });
    return TestBed.inject(SettingsService);
  }

  beforeEach(() => vi.useFakeTimers({ toFake: ['Date'] }));
  afterEach(() => { vi.useRealTimers(); TestBed.resetTestingModule(); });

  it.each([
    ['00:30 am 01.03.2026', new Date(2026, 2, 1, 0, 30), '2026-03-01'],
    ['23:30 am 28.02.2026', new Date(2026, 1, 28, 23, 30), '2026-02-28'],
    ['23:59 am 31.12.2026', new Date(2026, 11, 31, 23, 59), '2026-12-31'],
    ['00:00 am 01.01.2027', new Date(2027, 0, 1, 0, 0), '2027-01-01'],
  ])('lokal %s → %s', async (_label, now, expected) => {
    vi.setSystemTime(now);
    const svc = setup();
    await svc.updateSettings({ weeklyTargetHours: 38.5 });
    expect(patchSettings.mock.calls[0][0]).toEqual({ weeklyTargetHours: 38.5, effectiveDate: expected });
  });

  it('der Tag wird beim Aufruf festgehalten, nicht beim Senden', async () => {
    vi.setSystemTime(new Date(2026, 2, 1, 23, 59));
    const svc = setup();
    let release!: () => void;
    patchSettings.mockReturnValueOnce(new Promise<void>(r => (release = r)));
    const a = svc.updateSettings({ notifyBreaks: true });
    const b = svc.updateSettings({ workdays: [1, 2] });
    vi.setSystemTime(new Date(2026, 2, 2, 0, 1));
    release();
    await Promise.all([a, b]);
    expect(patchSettings.mock.calls[1][0]).toEqual({ workdays: [1, 2], effectiveDate: '2026-03-01' });
  });
});

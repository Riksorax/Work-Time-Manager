import { TestBed } from '@angular/core/testing';
import { Firestore } from '@angular/fire/firestore';
import { firstValueFrom, of } from 'rxjs';
import { SettingsService } from './settings';
import { AuthService } from '../auth/auth';
import { ApiClient } from './api-client';
import { WorkProfileService } from './work-profile';
import { createFakeWorkProfile, FakeWorkProfile } from '../../shared/testing/work-profile-fake';

/** Steuerbares Promise: der PATCH bleibt offen, bis der Test ihn auflöst oder scheitern lässt. */
function deferred(): { promise: Promise<void>; resolve: () => void; reject: (e: unknown) => void } {
  let resolve!: () => void;
  let reject!: (e: unknown) => void;
  const promise = new Promise<void>((res, rej) => { resolve = res; reject = rej; });
  return { promise, resolve, reject };
}

/** Microtasks abarbeiten, ohne `setTimeout` (im Vollauf kann dort ein fremder Fake-Timer stehen, siehe `settings.service.spec.ts`). */
async function flush(): Promise<void> {
  for (let i = 0; i < 20; i++) await Promise.resolve();
}

describe('SettingsService.updateSettings (#597)', () => {
  let patchSettings: ReturnType<typeof vi.fn>;
  let saveSettings: ReturnType<typeof vi.fn>;
  let profile: FakeWorkProfile;

  function setup(uid: string | null): SettingsService {
    patchSettings = vi.fn().mockResolvedValue(undefined);
    saveSettings = vi.fn().mockResolvedValue(undefined);
    profile = createFakeWorkProfile();
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: Firestore, useValue: {} },
        { provide: AuthService, useValue: { user$: of(null), uid } },
        { provide: ApiClient, useValue: { patchSettings, saveSettings } },
        { provide: WorkProfileService, useValue: profile },
      ],
    });
    return TestBed.inject(SettingsService);
  }

  beforeEach(() => {
    localStorage.clear();
    vi.useFakeTimers({ toFake: ['Date'] });
    // Fester lokaler Zeitpunkt (nur über den lokalen Konstruktor, zonenunabhängig): Do 12.11.2026, 09:00.
    vi.setSystemTime(new Date(2026, 10, 12, 9, 0));
  });

  afterEach(() => {
    vi.useRealTimers();
    localStorage.clear();
    TestBed.resetTestingModule();
  });

  it('eingeloggt: sendet nur das geänderte Feld, nie das ganze Objekt (kein PUT)', async () => {
    const svc = setup('u1');
    await svc.updateSettings({ notifyBreaks: true });
    expect(patchSettings).toHaveBeenCalledTimes(1);
    expect(patchSettings).toHaveBeenCalledWith({ notifyBreaks: true }, undefined);
    expect(saveSettings).not.toHaveBeenCalled();
  });

  it('Wochenstunden und Arbeitstage tragen effectiveDate = heutiger lokaler Kalendertag', async () => {
    const svc = setup('u1');
    await svc.updateSettings({ weeklyTargetHours: 30 });
    await svc.updateSettings({ workdays: [1, 2, 3] });
    expect(patchSettings.mock.calls[0][0]).toEqual({ weeklyTargetHours: 30, effectiveDate: '2026-11-12' });
    expect(patchSettings.mock.calls[1][0]).toEqual({ workdays: [1, 2, 3], effectiveDate: '2026-11-12' });
  });

  it('andere Felder senden kein effectiveDate', async () => {
    const svc = setup('u1');
    await svc.updateSettings({ vacationDaysPerYear: 25 });
    await svc.updateSettings({ showHomeOfficeOnDashboard: false });
    await svc.updateSettings({ bundesland: 'bayern' });
    for (const [body] of patchSettings.mock.calls) expect(body).not.toHaveProperty('effectiveDate');
  });

  it('bundesland null (Abwahl) wird als "" gesendet, ein Wert unverändert', async () => {
    const svc = setup('u1');
    await svc.updateSettings({ bundesland: null });
    await svc.updateSettings({ bundesland: 'hessen' });
    expect(patchSettings.mock.calls[0][0]).toEqual({ bundesland: '' });
    expect(patchSettings.mock.calls[1][0]).toEqual({ bundesland: 'hessen' });
  });

  it('zwei schnelle Änderungen verschiedener Felder: zwei PATCHes nacheinander, keiner trägt den Wert des anderen', async () => {
    const svc = setup('u1');
    const first = deferred();
    patchSettings.mockReturnValueOnce(first.promise);

    const a = svc.updateSettings({ weeklyTargetHours: 30 });
    const b = svc.updateSettings({ workdays: [1, 2, 3, 4] });
    await flush();
    // Serialisiert: der zweite PATCH startet erst, wenn der erste beantwortet ist.
    expect(patchSettings).toHaveBeenCalledTimes(1);

    first.resolve();
    await Promise.all([a, b]);
    expect(patchSettings).toHaveBeenCalledTimes(2);
    expect(patchSettings.mock.calls[0][0]).toEqual({ weeklyTargetHours: 30, effectiveDate: '2026-11-12' });
    expect(patchSettings.mock.calls[1][0]).toEqual({ workdays: [1, 2, 3, 4], effectiveDate: '2026-11-12' });
    expect(patchSettings.mock.calls[1][0]).not.toHaveProperty('weeklyTargetHours');
  });

  it('Fehler: der Aufrufer bekommt ihn, die Warteschlange läuft weiter', async () => {
    const svc = setup('u1');
    patchSettings.mockRejectedValueOnce(new Error('400'));
    const a = svc.updateSettings({ weeklyTargetHours: 500 });
    const b = svc.updateSettings({ notifyWorkEnd: true });
    await expect(a).rejects.toThrow('400');
    await expect(b).resolves.toBeUndefined();
    expect(patchSettings).toHaveBeenCalledTimes(2);
    expect(patchSettings.mock.calls[1][0]).toEqual({ notifyWorkEnd: true });
  });

  it('Profil: schreibt in das beim Aufruf aktive Profil, auch wenn vor dem Senden gewechselt wird', async () => {
    const svc = setup('u1');
    profile.set('B');
    const first = deferred();
    patchSettings.mockReturnValueOnce(first.promise);

    const a = svc.updateSettings({ notifyBreaks: true });
    const b = svc.updateSettings({ notifyWorkStart: true });
    profile.set('C');
    const c = svc.updateSettings({ notifyWorkEnd: true });
    first.resolve();
    await Promise.all([a, b, c]);

    expect(patchSettings.mock.calls.map(call => call[1])).toEqual(['B', 'B', 'C']);
  });

  it('Standard-Profil: profileId undefined', async () => {
    const svc = setup('u1');
    await svc.updateSettings({ notifyBreaks: true });
    expect(patchSettings.mock.calls[0][1]).toBeUndefined();
  });

  it('Gast: merged lokal ohne API, zwei Änderungen bleiben beide erhalten', async () => {
    const svc = setup(null);
    localStorage.setItem('user_settings', JSON.stringify({ weeklyTargetHours: 35, bundesland: 'bayern' }));
    await svc.updateSettings({ weeklyTargetHours: 30 });
    await svc.updateSettings({ workdays: [1, 2, 3] });
    await svc.updateSettings({ bundesland: null });

    const stored = JSON.parse(localStorage.getItem('user_settings')!);
    expect(stored.weeklyTargetHours).toBe(30);
    expect(stored.workdays).toEqual([1, 2, 3]);
    expect(stored.bundesland).toBeNull();
    expect(stored).not.toHaveProperty('effectiveDate');
    expect(patchSettings).not.toHaveBeenCalled();
    const current = await firstValueFrom(svc.getSettings());
    expect(current.weeklyTargetHours).toBe(30);
    expect(current.workdays).toEqual([1, 2, 3]);
  });
});

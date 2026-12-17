import { TestBed } from '@angular/core/testing';
import { Router } from '@angular/router';
import { signal } from '@angular/core';
import { of } from 'rxjs';
import { SettingsPageService } from './settings.service';
import { AuthService } from '../../core/auth/auth';
import { ProfileService } from '../../core/services/profile';
import { SettingsService } from '../../core/services/settings';
import { OvertimeService } from '../../core/services/overtime';
import { ThemeService } from '../../core/services/theme';
import { LanguageService } from '../../core/services/language';
import { DataSyncService } from '../../core/services/data-sync';
import { WebPremiumService } from '../../core/services/web-premium';
import { LeaveBalanceService } from '../../core/services/leave-balance';
import { WorkProfileService } from '../../core/services/work-profile';
import { createFakeWorkProfile } from '../../shared/testing/work-profile-fake';
import { ledgerBalance } from '../../shared/testing/overtime-balance-fake';
import { DashboardService } from '../dashboard/dashboard.service';
import { DEFAULT_SETTINGS } from '../../shared/models/index';
import { OvertimeBalance } from '../../domain/models/overtime-balance.models';
import { legacyBalance } from '../../core/services/overtime';

/** Einstellungsseite (#536, W3): Saldo und Modus aus `getBalance`; im Ledger kein PUT, „Saldo anpassen“ gesperrt (Korrektur-UI: W4). */
describe('SettingsPageService Gleitzeit-Modus (#536)', () => {
  function create(balance: OvertimeBalance) {
    const updateInitialOvertime = vi.fn().mockResolvedValue(undefined);
    const getBalance = vi.fn().mockResolvedValue(balance);
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: SettingsService, useValue: { getSettings: () => of(DEFAULT_SETTINGS), updateSettings: vi.fn() } },
        { provide: LeaveBalanceService, useValue: { refresh: vi.fn() } },
        { provide: AuthService, useValue: { user: signal({ uid: 'u1' }) } },
        { provide: ProfileService, useValue: { isPremium: signal(false) } },
        { provide: OvertimeService, useValue: { getBalance } },
        { provide: ThemeService, useValue: { isDarkMode: signal(false) } },
        { provide: LanguageService, useValue: { locale: signal('de') } },
        { provide: DataSyncService, useValue: { isSyncing: signal(false) } },
        { provide: WebPremiumService, useValue: {
          isConfigured: signal(false), isRestoring: signal(false), isPurchasing: signal(false) } },
        { provide: WorkProfileService, useValue: createFakeWorkProfile() },
        { provide: DashboardService, useValue: { updateInitialOvertime } },
        { provide: Router, useValue: { navigate: vi.fn() } },
      ],
    });
    const svc = TestBed.inject(SettingsPageService);
    TestBed.tick();
    return { svc, updateInitialOvertime, getBalance };
  }

  afterEach(() => TestBed.resetTestingModule());

  it('ledger: Saldo angezeigt, nicht anpassbar, setOvertime schreibt nichts', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * 60_000, 0));
    await Promise.resolve();
    await Promise.resolve();
    expect(h.getBalance).toHaveBeenCalledTimes(1);
    expect(h.getBalance.mock.calls[0][1]).toBe('default');
    expect(h.svc.overtimeAdjustable()).toBe(false);
    await h.svc.setOvertime(5 * 60_000);
    expect(h.updateInitialOvertime).not.toHaveBeenCalled();
  });

  it('legacy: anpassbar, setOvertime schreibt wie bisher', async () => {
    const h = create(legacyBalance('2026-10-05', 60_000, null));
    await Promise.resolve();
    await Promise.resolve();
    expect(h.svc.overtimeAdjustable()).toBe(true);
    await h.svc.setOvertime(5 * 60_000);
    expect(h.updateInitialOvertime).toHaveBeenCalledWith(5 * 60_000, 'default');
  });
});

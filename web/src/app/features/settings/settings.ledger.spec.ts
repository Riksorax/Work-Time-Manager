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
import { OvertimeCorrectionError } from '../../core/services/overtime-correction-error';
import { createFakeWorkProfile } from '../../shared/testing/work-profile-fake';
import { correctionEntry, ledgerBalance } from '../../shared/testing/overtime-balance-fake';
import { DashboardService } from '../dashboard/dashboard.service';
import { DEFAULT_SETTINGS } from '../../shared/models/index';
import { OvertimeBalance } from '../../domain/models/overtime-balance.models';
import { legacyBalance } from '../../core/services/overtime';

/**
 * Einstellungsseite (#536, W3/W4): Saldo und Modus aus `getBalance`; im Ledger kein PUT, sondern Korrekturen (Liste, Buchung
 * übernehmen, Löschen mit Neuladen, Modus-Wechsel); legacy unverändert ohne Liste.
 */
const MIN = 60_000;
const flush = async () => { for (let i = 0; i < 5; i++) await Promise.resolve(); };

describe('SettingsPageService Gleitzeit-Modus (#536)', () => {
  const entry = (id: string) => correctionEntry(id, '2026-10-05', 30 * MIN);

  function create(balance: OvertimeBalance) {
    const updateInitialOvertime = vi.fn().mockResolvedValue(undefined);
    const applyLedgerBalance = vi.fn();
    const refreshLedgerBalance = vi.fn().mockResolvedValue(undefined);
    const reloadAfterRetroClose = vi.fn().mockResolvedValue(undefined);
    const getBalance = vi.fn().mockResolvedValue(balance);
    const getCorrections = vi.fn().mockResolvedValue([entry('a')]);
    const deleteCorrection = vi.fn().mockResolvedValue(undefined);
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: SettingsService, useValue: { getSettings: () => of(DEFAULT_SETTINGS), updateSettings: vi.fn() } },
        { provide: LeaveBalanceService, useValue: { refresh: vi.fn() } },
        { provide: AuthService, useValue: { user: signal({ uid: 'u1' }) } },
        { provide: ProfileService, useValue: { isPremium: signal(false) } },
        { provide: OvertimeService, useValue: { getBalance, getCorrections, deleteCorrection } },
        { provide: ThemeService, useValue: { isDarkMode: signal(false) } },
        { provide: LanguageService, useValue: { locale: signal('de') } },
        { provide: DataSyncService, useValue: { isSyncing: signal(false) } },
        { provide: WebPremiumService, useValue: {
          isConfigured: signal(false), isRestoring: signal(false), isPurchasing: signal(false) } },
        { provide: WorkProfileService, useValue: createFakeWorkProfile() },
        { provide: DashboardService, useValue: {
          updateInitialOvertime, applyLedgerBalance, refreshLedgerBalance, reloadAfterRetroClose } },
        { provide: Router, useValue: { navigate: vi.fn() } },
      ],
    });
    const svc = TestBed.inject(SettingsPageService);
    TestBed.tick();
    return {
      svc, updateInitialOvertime, getBalance, getCorrections, deleteCorrection, applyLedgerBalance,
      refreshLedgerBalance, reloadAfterRetroClose,
    };
  }

  afterEach(() => TestBed.resetTestingModule());

  it('ledger: Saldo angezeigt, Korrekturen geladen, setOvertime schreibt nichts', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * MIN, 0));
    await flush();
    expect(h.getBalance).toHaveBeenCalledTimes(1);
    expect(h.getBalance.mock.calls[0][1]).toBe('default');
    expect(h.svc.overtimeMode()).toBe('ledger');
    expect(h.getCorrections).toHaveBeenCalledWith('default');
    expect(h.svc.correctionsStatus()).toBe('data');
    expect(h.svc.corrections().map(c => c.id)).toEqual(['a']);
    await h.svc.setOvertime(5 * MIN);
    expect(h.updateInitialOvertime).not.toHaveBeenCalled();
  });

  it('legacy: setOvertime schreibt wie bisher, keine Korrekturen', async () => {
    const h = create(legacyBalance('2026-10-05', MIN, null));
    await flush();
    expect(h.svc.overtimeMode()).toBe('legacy');
    expect(h.getCorrections).not.toHaveBeenCalled();
    expect(h.svc.correctionsStatus()).toBe('idle');
    await h.svc.setOvertime(5 * MIN);
    expect(h.updateInitialOvertime).toHaveBeenCalledWith(5 * MIN, 'default');
  });

  it('Buchung: Saldo der Antwort übernommen, Dashboard informiert, Liste neu geladen', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * MIN, 0));
    await flush();
    const balance = ledgerBalance('2026-10-05', 30 * MIN, 0);
    h.svc.applyCorrection({ correction: entry('b'), balance }, 'default');
    expect(h.svc.overtimeMs()).toBe(30 * MIN);
    expect(h.applyLedgerBalance).toHaveBeenCalledWith(balance, 'default');
    expect(h.getCorrections).toHaveBeenCalledTimes(2);
    expect(h.getBalance).toHaveBeenCalledTimes(1);
  });

  it('Differenz 0: Saldo übernommen, Liste nicht neu geladen; anderes Profil: Seite unverändert', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * MIN, 0));
    await flush();
    h.svc.applyCorrection({ correction: null, balance: ledgerBalance('2026-10-05', 90 * MIN, 0) }, 'default');
    expect(h.getCorrections).toHaveBeenCalledTimes(1);
    h.svc.applyCorrection({ correction: entry('x'), balance: ledgerBalance('2026-10-05', 1, 0) }, 'B');
    expect(h.svc.overtimeMs()).toBe(90 * MIN);
    expect(h.applyLedgerBalance).toHaveBeenCalledTimes(2);
  });

  it('Löschen: im angezeigten Profil, danach Saldo, Liste und Dashboard neu', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * MIN, 0));
    await flush();
    expect(await h.svc.deleteCorrection('a')).toBe('deleted');
    expect(h.deleteCorrection).toHaveBeenCalledWith('a', 'default');
    await flush();
    expect(h.getBalance).toHaveBeenCalledTimes(2);
    expect(h.getCorrections).toHaveBeenCalledTimes(2);
    expect(h.refreshLedgerBalance).toHaveBeenCalledWith('default');
  });

  it('Löschen: not_found = schon gelöscht (mit Neuladen), andere Fehler werden geworfen', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * MIN, 0));
    await flush();
    h.deleteCorrection.mockRejectedValueOnce(new OvertimeCorrectionError('not_found'));
    expect(await h.svc.deleteCorrection('a')).toBe('notFound');
    expect(h.refreshLedgerBalance).toHaveBeenCalled();
    h.deleteCorrection.mockRejectedValueOnce(new OvertimeCorrectionError('network'));
    await expect(h.svc.deleteCorrection('a')).rejects.toMatchObject({ code: 'network' });
  });

  it('Liste: Fehler → error, erneut versuchen lädt neu', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * MIN, 0));
    h.getCorrections.mockRejectedValueOnce(new OvertimeCorrectionError('network'));
    await flush();
    expect(h.svc.correctionsStatus()).toBe('error');
    h.svc.retryCorrections();
    await flush();
    expect(h.svc.correctionsStatus()).toBe('data');
  });

  it('Liste: ledger_inactive → Modus legacy, Dashboard lädt neu (keine Schleife)', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * MIN, 0));
    h.getCorrections.mockRejectedValueOnce(new OvertimeCorrectionError('ledger_inactive'));
    await flush();
    expect(h.svc.overtimeMode()).toBe('legacy');
    expect(h.svc.correctionsStatus()).toBe('idle');
    expect(h.reloadAfterRetroClose).toHaveBeenCalledWith('default');
    expect(h.getBalance).toHaveBeenCalledTimes(1);
  });

  it('onLedgerInactive (aus dem Dialog): Saldo der Seite und Dashboard neu', async () => {
    const h = create(ledgerBalance('2026-10-05', 90 * MIN, 0));
    await flush();
    h.getBalance.mockResolvedValueOnce(legacyBalance('2026-10-05', 5 * MIN, null));
    h.svc.onLedgerInactive();
    await flush();
    expect(h.svc.overtimeMode()).toBe('legacy');
    expect(h.svc.overtimeMs()).toBe(5 * MIN);
    expect(h.reloadAfterRetroClose).toHaveBeenCalledWith('default');
  });
});

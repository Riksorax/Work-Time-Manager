import { TestBed } from '@angular/core/testing';
import { of } from 'rxjs';
import { DataSyncService } from './data-sync';
import { WorkEntryService } from './work-entry';
import { OvertimeService } from './overtime';
import { SettingsService } from './settings';
import { LeaveBalanceService } from './leave-balance';
import { AuthService } from '../auth/auth';
import { DEFAULT_SETTINGS, WorkEntry, WorkEntryType } from '../../shared/models/index';
import { OvertimeMode } from '../../domain/models/overtime-balance.models';

/**
 * Datenübernahme und Saldo (#536, W3, R6): der Saldo-Abruf ist während der Übernahme gesperrt (Umstellung erst danach,
 * Gast-Saldo steckt dann im Startwert); ein bekannt umgestelltes Konto bekommt keinen Saldo; der Gast-Saldo kommt aus
 * `localTransferMs` (mit Gast-Ledger gerechnet) und wird danach lokal gelöscht.
 */
describe('DataSyncService Saldo (#536)', () => {
  let log: string[];
  let known: OvertimeMode | undefined;
  let localMs: number;
  let saveOvertime: ReturnType<typeof vi.fn>;
  let clearLocal: ReturnType<typeof vi.fn>;

  function create(): DataSyncService {
    const entry: WorkEntry = {
      id: '2027-01-04', date: new Date(2027, 0, 4), breaks: [], isManuallyEntered: false, type: WorkEntryType.Work,
    };
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: WorkEntryService, useValue: {
          getAllLocalEntries: () => [entry],
          saveEntry: async () => { log.push('entry'); },
        } },
        { provide: OvertimeService, useValue: {
          holdBalance: () => { log.push('hold'); return () => log.push('release'); },
          knownMode: () => known,
          localTransferMs: (date: string) => { log.push(`local:${/^\d{4}-\d{2}-\d{2}$/.test(date)}`); return localMs; },
          saveOvertime, clearLocal,
        } },
        { provide: SettingsService, useValue: {
          getSettings: () => of(DEFAULT_SETTINGS),
          saveSettings: async () => { log.push('settings'); },
        } },
        { provide: AuthService, useValue: { uid: 'u1' } },
        { provide: LeaveBalanceService, useValue: { refresh: () => undefined } },
      ],
    });
    return TestBed.inject(DataSyncService);
  }

  beforeEach(() => {
    localStorage.clear();
    log = [];
    known = undefined;
    localMs = 0;
    saveOvertime = vi.fn(async () => { log.push('overtime'); });
    clearLocal = vi.fn();
    localStorage.setItem('user_settings', JSON.stringify({ weeklyTargetHours: 35 }));
  });
  afterEach(() => { TestBed.resetTestingModule(); localStorage.clear(); });

  it('Modus unbekannt: Gast-Saldo per altem PUT, alles zwischen Sperre und Freigabe, danach lokal gelöscht', async () => {
    localMs = 95 * 60_000;
    const result = await create().syncAll();
    expect(saveOvertime).toHaveBeenCalledWith(95 * 60_000);
    expect(clearLocal).toHaveBeenCalledTimes(1);
    expect(result.overtimeSynced).toBe(true);
    expect(log).toEqual(['hold', 'entry', 'local:true', 'overtime', 'settings', 'release']);
  });

  it('Konto bekannt umgestellt (ledger): kein Saldo-PUT, lokale Werte bleiben', async () => {
    known = 'ledger';
    localMs = 95 * 60_000;
    const result = await create().syncAll();
    expect(saveOvertime).not.toHaveBeenCalled();
    expect(clearLocal).not.toHaveBeenCalled();
    expect(result.overtimeSynced).toBe(true);
    expect(log).toEqual(['hold', 'entry', 'settings', 'release']);
  });

  it('Saldo 0: kein PUT', async () => {
    await create().syncAll();
    expect(saveOvertime).not.toHaveBeenCalled();
  });

  it('Fehler beim Saldo: Freigabe trotzdem, lokale Werte bleiben', async () => {
    localMs = 60_000;
    saveOvertime.mockRejectedValue(new Error('x'));
    const result = await create().syncAll();
    expect(result.errors.length).toBe(1);
    expect(clearLocal).not.toHaveBeenCalled();
    expect(log.at(-1)).toBe('release');
  });

  it('holdBalance reicht an den OvertimeService durch (Anmeldung, R6)', () => {
    const release = create().holdBalance();
    release();
    expect(log).toEqual(['hold', 'release']);
  });
});

import { TestBed } from '@angular/core/testing';
import { signal } from '@angular/core';
import { MatDialog } from '@angular/material/dialog';
import { MatSnackBar } from '@angular/material/snack-bar';
import { TranslateService } from '@ngx-translate/core';
import { of } from 'rxjs';
import { SettingsComponent } from './settings';
import { SettingsPageService } from './settings.service';
import { LeaveBalanceService } from '../../core/services/leave-balance';
import { OvertimeCorrectionError } from '../../core/services/overtime-correction-error';
import { ledgerBalance } from '../../shared/testing/overtime-balance-fake';
import { DEFAULT_SETTINGS } from '../../shared/models/index';
import { OvertimeMode } from '../../domain/models/overtime-balance.models';
import { ConfirmDeleteCorrectionDialogComponent } from './components/overtime-corrections-list/overtime-corrections-list';

/** Einstellungsseite, „Saldo anpassen“ und Korrekturliste (#536, W4): Dialog je Modus, Ergebnis, Löschen mit Bestätigung. */
const MIN = 60_000;

describe('SettingsComponent Korrekturen (#536 W4)', () => {
  let open: ReturnType<typeof vi.fn>;
  let snackOpen: ReturnType<typeof vi.fn>;
  let svc: Record<string, unknown> & {
    setOvertime: ReturnType<typeof vi.fn>; applyCorrection: ReturnType<typeof vi.fn>;
    onLedgerInactive: ReturnType<typeof vi.fn>; deleteCorrection: ReturnType<typeof vi.fn>;
  };
  let cmp: SettingsComponent;

  function create(mode: OvertimeMode, dialogResult: unknown): void {
    open = vi.fn(() => ({ afterClosed: () => of(dialogResult) }));
    snackOpen = vi.fn();
    svc = {
      settings: signal(DEFAULT_SETTINGS), overtimeMs: signal(45 * MIN), overtimeMode: signal(mode),
      overtimeProfileId: 'p1', locale: signal('de'),
      setOvertime: vi.fn().mockResolvedValue(undefined), applyCorrection: vi.fn(), onLedgerInactive: vi.fn(),
      deleteCorrection: vi.fn().mockResolvedValue('deleted'),
    };
    TestBed.resetTestingModule();
    TestBed.overrideComponent(SettingsComponent, { set: { template: '', imports: [] } });
    TestBed.configureTestingModule({
      providers: [
        { provide: SettingsPageService, useValue: svc },
        { provide: MatDialog, useValue: { open } },
        { provide: MatSnackBar, useValue: { open: snackOpen } },
        { provide: TranslateService, useValue: { instant: (k: string) => k } },
        { provide: LeaveBalanceService, useValue: {} },
      ],
    });
    cmp = TestBed.createComponent(SettingsComponent).componentInstance;
  }
  // Nur Mikrotasks (kein setTimeout: im Vollauf können Fake-Timer anderer Specs aktiv sein).
  const settle = async () => { for (let i = 0; i < 10; i++) await Promise.resolve(); };

  afterEach(() => TestBed.resetTestingModule());

  it('legacy: alter Dialog ohne Modus, Wert über setOvertime', async () => {
    create('legacy', { overtimeMs: 30 * MIN });
    cmp.openAdjustOvertimeDialog();
    await settle();
    expect(open.mock.calls[0][1].data).toEqual({ currentOvertimeMs: 45 * MIN });
    expect(svc.setOvertime).toHaveBeenCalledWith(30 * MIN);
    expect(svc.applyCorrection).not.toHaveBeenCalled();
  });

  it('ledger: Dialog im Modus ledger mit Profil; Buchung übernommen und gemeldet', async () => {
    const ledger = { correction: { id: 'c', date: '2027-01-05', amountMs: MIN, note: null, createdAt: null },
      balance: ledgerBalance('2027-01-05', 46 * MIN) };
    create('ledger', { ledger });
    cmp.openAdjustOvertimeDialog();
    await settle();
    expect(open.mock.calls[0][1].data).toEqual({ currentOvertimeMs: 45 * MIN, mode: 'ledger', profileId: 'p1' });
    expect(svc.applyCorrection).toHaveBeenCalledWith(ledger, 'p1');
    expect(svc.setOvertime).not.toHaveBeenCalled();
    expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.booked');
  });

  it('ledger, Differenz 0: Hinweis „Saldo unverändert“', async () => {
    create('ledger', { ledger: { correction: null, balance: ledgerBalance('2027-01-05', 45 * MIN) } });
    cmp.openAdjustOvertimeDialog();
    await settle();
    expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.unchanged');
  });

  it('ledgerInactive: Saldo neu laden und Hinweis', async () => {
    create('ledger', 'ledgerInactive');
    cmp.openAdjustOvertimeDialog();
    await settle();
    expect(svc.onLedgerInactive).toHaveBeenCalled();
    expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.modeChanged');
  });

  it('Löschen: Bestätigung mit Datum/Betrag, dann löschen und melden', async () => {
    create('ledger', true);
    await cmp.onDeleteCorrection({ id: 'a', date: '2027-01-07', amountMs: -30 * MIN, note: null, createdAt: null });
    expect(open.mock.calls[0][0]).toBe(ConfirmDeleteCorrectionDialogComponent);
    expect(open.mock.calls[0][1].data).toEqual({ date: '07.01.2027', amount: '−0:30' });
    expect(svc.deleteCorrection).toHaveBeenCalledWith('a');
    expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.deleted');
  });

  it('Löschen abgebrochen: nichts', async () => {
    create('ledger', undefined);
    await cmp.onDeleteCorrection({ id: 'a', date: '2027-01-07', amountMs: MIN, note: null, createdAt: null });
    expect(svc.deleteCorrection).not.toHaveBeenCalled();
  });

  it.each([
    ['network', 'settings.corrections.errorOffline'],
    ['concurrent_update', 'settings.corrections.errorConcurrent'],
    ['ledger_inactive', 'settings.corrections.modeChanged'],
    ['unknown', 'settings.corrections.deleteError'],
  ] as const)('Löschen-Fehler %s: Snackbar %s', async (code, key) => {
    create('ledger', true);
    svc.deleteCorrection.mockRejectedValueOnce(new OvertimeCorrectionError(code));
    await cmp.onDeleteCorrection({ id: 'a', date: '2027-01-07', amountMs: MIN, note: null, createdAt: null });
    expect(snackOpen.mock.calls[0][0]).toBe(key);
  });

  it('schon gelöscht: eigener Hinweis', async () => {
    create('ledger', true);
    svc.deleteCorrection.mockResolvedValueOnce('notFound');
    await cmp.onDeleteCorrection({ id: 'a', date: '2027-01-07', amountMs: MIN, note: null, createdAt: null });
    expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.alreadyDeleted');
  });
});

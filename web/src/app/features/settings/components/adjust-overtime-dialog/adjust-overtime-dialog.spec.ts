import { ComponentFixture, TestBed } from '@angular/core/testing';
import { MAT_DIALOG_DATA, MatDialogRef } from '@angular/material/dialog';
import { MatSnackBar } from '@angular/material/snack-bar';
import { provideTranslateService } from '@ngx-translate/core';
import { AdjustOvertimeDialogComponent, AdjustOvertimeDialogData } from './adjust-overtime-dialog';
import { OvertimeService } from '../../../../core/services/overtime';
import { OvertimeCorrectionError } from '../../../../core/services/overtime-correction-error';
import { ledgerBalance } from '../../../../shared/testing/overtime-balance-fake';
import { toDateKey } from '../../../../shared/utils/german-holidays.util';

/**
 * Dialog „Saldo anpassen“ (#536, W4): legacy unverändert (Ergebnis `{ overtimeMs }`/`'reset'`, kein Aufruf), Ledger bucht
 * `targetBalanceMs` mit Datum heute und Notiz, bleibt bei Fehlern offen und zeigt sie am Feld bzw. im Dialog.
 */
const MIN = 60_000;

describe('AdjustOvertimeDialogComponent (#536 W4)', () => {
  let fixture: ComponentFixture<AdjustOvertimeDialogComponent>;
  let close: ReturnType<typeof vi.fn>;
  let addCorrection: ReturnType<typeof vi.fn>;
  let snackOpen: ReturnType<typeof vi.fn>;

  async function create(data: AdjustOvertimeDialogData): Promise<void> {
    close = vi.fn();
    addCorrection = vi.fn(async (req: { date: string }) => ({
      correction: { id: 'c', date: req.date, amountMs: 30 * MIN, note: null, createdAt: null },
      balance: ledgerBalance(req.date, 90 * MIN),
    }));
    snackOpen = vi.fn();
    TestBed.resetTestingModule();
    await TestBed.configureTestingModule({
      imports: [AdjustOvertimeDialogComponent],
      providers: [
        provideTranslateService(),
        { provide: MAT_DIALOG_DATA, useValue: data },
        { provide: MatDialogRef, useValue: { close, disableClose: false } },
        { provide: OvertimeService, useValue: { addCorrection } },
        { provide: MatSnackBar, useValue: { open: snackOpen } },
      ],
    }).compileComponents();
    fixture = TestBed.createComponent(AdjustOvertimeDialogComponent);
    fixture.detectChanges();
  }

  const el = () => fixture.nativeElement as HTMLElement;
  const q = <T extends Element>(sel: string) => el().querySelector(sel) as T;
  function type(sel: string, value: string): void {
    const input = q<HTMLInputElement | HTMLTextAreaElement>(sel);
    input.value = value;
    input.dispatchEvent(new Event('input'));
    fixture.detectChanges();
  }
  const save = () => q<HTMLButtonElement>('button.save-btn');
  async function submit(): Promise<void> {
    save().click();
    await fixture.whenStable();
    fixture.detectChanges();
  }

  afterEach(() => TestBed.resetTestingModule());

  describe('legacy (wie bisher)', () => {
    it('kein Notizfeld, Speichern liefert den Wert, keine Buchung', async () => {
      await create({ currentOvertimeMs: -90 * MIN });
      expect(q('textarea')).toBeNull();
      expect((q<HTMLInputElement>('input[formcontrolname="hours"]')).value).toBe('1');
      await submit();
      expect(close).toHaveBeenCalledWith({ overtimeMs: -90 * MIN });
      expect(addCorrection).not.toHaveBeenCalled();
    });

    it('Zurücksetzen liefert reset', async () => {
      await create({ currentOvertimeMs: 0 });
      q<HTMLButtonElement>('button.reset-btn').click();
      expect(close).toHaveBeenCalledWith('reset');
    });
  });

  describe('ledger', () => {
    it('bucht targetBalanceMs mit Datum heute und Notiz im Profil, Ergebnis = Antwort', async () => {
      await create({ currentOvertimeMs: 60 * MIN, mode: 'ledger', profileId: 'p1' });
      expect(q('textarea')).not.toBeNull();
      q<HTMLButtonElement>('button.sign-negative').click();
      fixture.detectChanges();
      type('input[formcontrolname="hours"]', '2');
      type('input[formcontrolname="minutes"]', '15');
      type('textarea', '  Abgleich mit HR  ');
      await submit();
      expect(addCorrection).toHaveBeenCalledWith(
        { date: toDateKey(new Date()), targetBalanceMs: -135 * MIN, note: 'Abgleich mit HR' }, 'p1',
      );
      const result = close.mock.calls[0][0];
      expect(result.ledger.balance.balanceMs).toBe(90 * MIN);
    });

    it('Auf 0 setzen bucht Zielwert 0 (ohne Notiz: note null)', async () => {
      await create({ currentOvertimeMs: 60 * MIN, mode: 'ledger', profileId: 'default' });
      q<HTMLButtonElement>('button.reset-btn').click();
      await fixture.whenStable();
      expect(addCorrection.mock.calls[0][0]).toMatchObject({ targetBalanceMs: 0, note: null });
    });

    it('Zielwert über 100 000 min: Fehler am Feld, keine Buchung', async () => {
      await create({ currentOvertimeMs: 0, mode: 'ledger', profileId: 'default' });
      type('input[formcontrolname="hours"]', '1666');
      type('input[formcontrolname="minutes"]', '41');
      await submit();
      expect(addCorrection).not.toHaveBeenCalled();
      expect(el().querySelector('mat-error')?.textContent).toContain('settings.corrections.errorAmount');
    });

    it('invalid_amount vom Backend: Dialog bleibt offen, Fehler am Stundenfeld; Eingabe räumt ihn', async () => {
      await create({ currentOvertimeMs: 0, mode: 'ledger', profileId: 'default' });
      addCorrection.mockRejectedValueOnce(new OvertimeCorrectionError('invalid_amount', 'targetBalanceMs'));
      await submit();
      expect(close).not.toHaveBeenCalled();
      const err = el().querySelector('.hours-field mat-error');
      expect(err?.textContent).toContain('settings.corrections.errorAmount');
      type('input[formcontrolname="hours"]', '3');
      expect(el().querySelector('.hours-field mat-error')).toBeNull();
    });

    it('invalid_note: Fehler am Notizfeld', async () => {
      await create({ currentOvertimeMs: 0, mode: 'ledger', profileId: 'default' });
      addCorrection.mockRejectedValueOnce(new OvertimeCorrectionError('invalid_note', 'note'));
      await submit();
      expect(el().querySelector('.note-field mat-error')?.textContent).toContain('settings.corrections.errorNote');
    });

    it.each([
      ['concurrent_update', 'settings.corrections.errorConcurrent'],
      ['before_start', 'settings.corrections.errorBeforeStart'],
      ['too_many_corrections', 'settings.corrections.errorTooMany'],
      ['invalid_date', 'settings.corrections.errorDate'],
    ] as const)('%s: Meldung im Dialog (role=alert), bleibt offen', async (code, key) => {
      await create({ currentOvertimeMs: 0, mode: 'ledger', profileId: 'default' });
      addCorrection.mockRejectedValueOnce(new OvertimeCorrectionError(code));
      await submit();
      expect(close).not.toHaveBeenCalled();
      expect(q('[role="alert"]').textContent).toContain(key);
      expect(save().disabled).toBe(false);
    });

    it('offline: Snackbar, Dialog bleibt offen; unbekannter Fehler: allgemeine Meldung', async () => {
      await create({ currentOvertimeMs: 0, mode: 'ledger', profileId: 'default' });
      addCorrection.mockRejectedValueOnce(new OvertimeCorrectionError('network'));
      await submit();
      expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.errorOffline');
      addCorrection.mockRejectedValueOnce(new Error('boom'));
      await submit();
      expect(snackOpen.mock.calls[1][0]).toBe('settings.corrections.errorSave');
      expect(close).not.toHaveBeenCalled();
    });

    it('ledger_inactive: Dialog schließt mit ledgerInactive', async () => {
      await create({ currentOvertimeMs: 0, mode: 'ledger', profileId: 'default' });
      addCorrection.mockRejectedValueOnce(new OvertimeCorrectionError('ledger_inactive'));
      await submit();
      expect(close).toHaveBeenCalledWith('ledgerInactive');
    });

    it('während der Buchung gesperrt (kein Doppelklick)', async () => {
      await create({ currentOvertimeMs: 0, mode: 'ledger', profileId: 'default' });
      let release!: () => void;
      addCorrection.mockImplementationOnce(() => new Promise(r => {
        release = () => r({ correction: null, balance: ledgerBalance('2027-01-01', 0) });
      }));
      save().click();
      fixture.detectChanges();
      expect(save().disabled).toBe(true);
      save().click();
      expect(addCorrection).toHaveBeenCalledTimes(1);
      release();
      await fixture.whenStable();
      expect(close).toHaveBeenCalledTimes(1);
    });
  });
});

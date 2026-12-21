import { TestBed } from '@angular/core/testing';
import { signal } from '@angular/core';
import { MatDialog } from '@angular/material/dialog';
import { MatSnackBar } from '@angular/material/snack-bar';
import { Router } from '@angular/router';
import { provideTranslateService } from '@ngx-translate/core';
import { of } from 'rxjs';
import { DashboardComponent } from './dashboard';
import { DashboardService } from './dashboard.service';
import { OpenEntryService } from './open-entry';
import { createFakeOpenEntry } from '../../shared/testing/open-entry-fake';
import { ledgerBalance } from '../../shared/testing/overtime-balance-fake';
import { OvertimeMode } from '../../domain/models/overtime-balance.models';

/** Dashboard „Überstunden anpassen“ (#536, W4): legacy alter Weg, ledger Dialog mit Korrektur und Übernahme des Saldos. */
const MIN = 60_000;

describe('DashboardComponent Saldo anpassen (#536 W4)', () => {
  let open: ReturnType<typeof vi.fn>;
  let snackOpen: ReturnType<typeof vi.fn>;
  let svc: Record<string, unknown> & {
    updateInitialOvertime: ReturnType<typeof vi.fn>; applyLedgerBalance: ReturnType<typeof vi.fn>;
    reloadAfterRetroClose: ReturnType<typeof vi.fn>;
  };
  let cmp: DashboardComponent;

  function create(mode: OvertimeMode, dialogResult: unknown): void {
    open = vi.fn(() => ({ afterClosed: () => of(dialogResult) }));
    snackOpen = vi.fn();
    svc = {
      balanceMode: signal(mode), totalOvertime: signal(70 * MIN), ledgerAdjustBaseMs: signal(50 * MIN),
      loadedProfileId: 'p1', grossDuration: signal(0), breaks: signal([]), workEntry: signal({ type: 'work' }),
      updateInitialOvertime: vi.fn().mockResolvedValue(undefined), applyLedgerBalance: vi.fn(),
      reloadAfterRetroClose: vi.fn().mockResolvedValue(undefined),
    };
    TestBed.resetTestingModule();
    TestBed.overrideComponent(DashboardComponent, { set: { template: '', imports: [] } });
    TestBed.configureTestingModule({
      providers: [
        provideTranslateService(),
        { provide: DashboardService, useValue: svc },
        { provide: OpenEntryService, useValue: createFakeOpenEntry() },
        { provide: Router, useValue: { navigate: vi.fn() } },
        { provide: MatDialog, useValue: { open } },
        { provide: MatSnackBar, useValue: { open: snackOpen } },
      ],
    });
    cmp = TestBed.createComponent(DashboardComponent).componentInstance;
  }
  // Nur Mikrotasks (kein setTimeout: im Vollauf können Fake-Timer anderer Specs aktiv sein).
  const settle = async () => { for (let i = 0; i < 10; i++) await Promise.resolve(); };

  afterEach(() => TestBed.resetTestingModule());

  it('legacy: Gesamtsaldo als Vorschlag, alter Weg über updateInitialOvertime', async () => {
    create('legacy', { overtimeMs: 10 * MIN });
    cmp.openAdjustOvertimeDialog();
    await settle();
    expect(open.mock.calls[0][1].data).toEqual({ currentOvertimeMs: 70 * MIN });
    expect(svc.updateInitialOvertime).toHaveBeenCalledWith(10 * MIN);
  });

  it('ledger: Vorschlag ohne Live-Anteil, Profil des Dashboards; Saldo der Antwort übernommen', async () => {
    const balance = ledgerBalance('2027-01-05', 20 * MIN);
    create('ledger', { ledger: { correction: { id: 'c', date: '2027-01-05', amountMs: -30 * MIN, note: null, createdAt: null }, balance } });
    cmp.openAdjustOvertimeDialog();
    await settle();
    expect(open.mock.calls[0][1].data).toEqual({ currentOvertimeMs: 50 * MIN, mode: 'ledger', profileId: 'p1' });
    expect(svc.applyLedgerBalance).toHaveBeenCalledWith(balance, 'p1');
    expect(svc.updateInitialOvertime).not.toHaveBeenCalled();
    expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.booked');
  });

  it('ledger, Differenz 0 und ledgerInactive', async () => {
    create('ledger', { ledger: { correction: null, balance: ledgerBalance('2027-01-05', 50 * MIN) } });
    cmp.openAdjustOvertimeDialog();
    await settle();
    expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.unchanged');

    create('ledger', 'ledgerInactive');
    cmp.openAdjustOvertimeDialog();
    await settle();
    expect(svc.reloadAfterRetroClose).toHaveBeenCalledWith('p1');
    expect(snackOpen.mock.calls[0][0]).toBe('settings.corrections.modeChanged');
  });
});

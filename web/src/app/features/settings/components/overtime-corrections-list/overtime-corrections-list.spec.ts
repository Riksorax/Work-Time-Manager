import { ComponentFixture, TestBed } from '@angular/core/testing';
import { MAT_DIALOG_DATA, MatDialogRef } from '@angular/material/dialog';
import { provideTranslateService } from '@ngx-translate/core';
import {
  ConfirmDeleteCorrectionDialogComponent,
  CorrectionsStatus,
  OvertimeCorrectionsListComponent,
  formatCorrectionAmount,
  formatCorrectionDate,
} from './overtime-corrections-list';
import { OvertimeCorrectionEntry } from '../../../../domain/models/overtime-balance.models';

/** Korrekturliste in den Einstellungen (#536, W4): Datum, Betrag (+/−, h:mm), Notiz, Löschen, leerer Zustand, Fehler. */
const MIN = 60_000;

describe('formatCorrectionAmount / formatCorrectionDate (#536 W4)', () => {
  it('Betrag mit Vorzeichen als h:mm', () => {
    expect(formatCorrectionAmount(90 * MIN)).toBe('+1:30');
    expect(formatCorrectionAmount(-45 * MIN)).toBe('−0:45');
    expect(formatCorrectionAmount(-125 * 60 * MIN - 5 * MIN)).toBe('−125:05');
    expect(formatCorrectionAmount(0)).toBe('0:00');
  });

  it('Datum aus dem Kalendertag in der App-Sprache, ohne Zeitzone', () => {
    expect(formatCorrectionDate('2027-01-05', 'de')).toBe('05.01.2027');
    expect(formatCorrectionDate('2027-01-05', 'en')).toBe('01/05/2027');
    expect(formatCorrectionDate('kaputt', 'de')).toBe('kaputt');
  });
});

describe('OvertimeCorrectionsListComponent (#536 W4)', () => {
  let fixture: ComponentFixture<OvertimeCorrectionsListComponent>;
  const items: OvertimeCorrectionEntry[] = [
    { id: 'a', date: '2027-01-07', amountMs: -30 * MIN, note: 'Arzttermin', createdAt: null },
    { id: 'b', date: '2027-01-05', amountMs: 150 * MIN, note: null, createdAt: null },
  ];

  async function create(status: CorrectionsStatus, corrections: OvertimeCorrectionEntry[] = []): Promise<void> {
    await TestBed.configureTestingModule({
      imports: [OvertimeCorrectionsListComponent],
      providers: [provideTranslateService()],
    }).compileComponents();
    fixture = TestBed.createComponent(OvertimeCorrectionsListComponent);
    fixture.componentRef.setInput('status', status);
    fixture.componentRef.setInput('corrections', corrections);
    fixture.componentRef.setInput('locale', 'de');
    fixture.detectChanges();
  }
  const el = () => fixture.nativeElement as HTMLElement;

  afterEach(() => TestBed.resetTestingModule());

  it('gefüllt: je Zeile Datum, Betrag, Notiz und Löschen-Button mit Datum im Namen', async () => {
    await create('data', items);
    const rows = el().querySelectorAll('li.correction');
    expect(rows).toHaveLength(2);
    expect(rows[0].textContent).toContain('07.01.2027');
    expect(rows[0].textContent).toContain('−0:30');
    expect(rows[0].textContent).toContain('Arzttermin');
    expect(rows[1].textContent).toContain('+2:30');
    expect(rows[1].querySelector('.correction-note')).toBeNull();
    const del = rows[0].querySelector('button') as HTMLButtonElement;
    expect(del.getAttribute('aria-label')).toBe('settings.corrections.deleteAria');
  });

  it('Löschen meldet die Korrektur', async () => {
    await create('data', items);
    const spy = vi.fn();
    fixture.componentInstance.deleteRequested.subscribe(spy);
    (el().querySelectorAll('li.correction button')[1] as HTMLButtonElement).click();
    expect(spy).toHaveBeenCalledWith(items[1]);
  });

  it('leer: kurzer Text, keine Liste', async () => {
    await create('data', []);
    expect(el().querySelector('ul')).toBeNull();
    expect(el().textContent).toContain('settings.corrections.listEmpty');
  });

  it('Fehler: Meldung mit „Erneut versuchen“', async () => {
    await create('error');
    const spy = vi.fn();
    fixture.componentInstance.retry.subscribe(spy);
    expect(el().textContent).toContain('settings.corrections.listError');
    (el().querySelector('button.retry-btn') as HTMLButtonElement).click();
    expect(spy).toHaveBeenCalled();
  });

  it('laden: Spinner', async () => {
    await create('loading');
    expect(el().querySelector('mat-spinner')).not.toBeNull();
  });
});

describe('ConfirmDeleteCorrectionDialogComponent (#536 W4)', () => {
  it('Bestätigen schließt mit true', async () => {
    const close = vi.fn();
    await TestBed.configureTestingModule({
      imports: [ConfirmDeleteCorrectionDialogComponent],
      providers: [
        provideTranslateService(),
        { provide: MAT_DIALOG_DATA, useValue: { date: '07.01.2027', amount: '−0:30' } },
        { provide: MatDialogRef, useValue: { close } },
      ],
    }).compileComponents();
    const f = TestBed.createComponent(ConfirmDeleteCorrectionDialogComponent);
    f.detectChanges();
    (f.nativeElement.querySelector('button.confirm-btn') as HTMLButtonElement).click();
    expect(close).toHaveBeenCalledWith(true);
    TestBed.resetTestingModule();
  });
});

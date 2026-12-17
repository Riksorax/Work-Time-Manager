import { TestBed } from '@angular/core/testing';
import { HttpErrorResponse, provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ApiClient } from './api-client';

/** Korrekturbuchungen des Gleitzeit-Saldos (#536, W4): GET/POST/DELETE `/api/overtime/corrections`. */
describe('ApiClient Korrekturbuchungen (#536 W4)', () => {
  let api: ApiClient;
  let http: HttpTestingController;
  const balanceDto = {
    mode: 'ledger', date: '2027-02-03', balanceMs: 7_200_000, referenceDayMs: 0, startDate: '2027-01-04',
    startBalanceMs: 0, correctionsMs: 7_200_000, openEntryDates: [], months: [], lastUpdated: null,
  };

  beforeEach(() => {
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    api = TestBed.inject(ApiClient);
    http = TestBed.inject(HttpTestingController);
  });

  afterEach(() => http.verify());

  it('GET mit profileId: Liste 1:1, createdAt als Zeitpunkt, fehlende Notiz = null', async () => {
    const done = api.getOvertimeCorrections('p1');
    const req = http.expectOne(r => r.url.endsWith('/api/overtime/corrections'));
    expect(req.request.method).toBe('GET');
    expect(req.request.params.get('profileId')).toBe('p1');
    req.flush([
      { id: 'a', date: '2027-02-03', amountMs: -1_800_000, note: 'Arzt', createdAt: '2027-02-03T09:00:00Z' },
      { id: 'b', date: '2027-01-20', amountMs: 3_600_000, createdAt: '2027-01-20T09:00:00Z' },
    ]);
    const list = await done;
    expect(list).toEqual([
      { id: 'a', date: '2027-02-03', amountMs: -1_800_000, note: 'Arzt', createdAt: new Date('2027-02-03T09:00:00Z') },
      { id: 'b', date: '2027-01-20', amountMs: 3_600_000, note: null, createdAt: new Date('2027-01-20T09:00:00Z') },
    ]);
  });

  it('GET ohne profileId sendet keinen Parameter; null-Antwort = leere Liste', async () => {
    const done = api.getOvertimeCorrections();
    const req = http.expectOne(r => r.url.endsWith('/api/overtime/corrections'));
    expect(req.request.params.has('profileId')).toBe(false);
    req.flush(null);
    expect(await done).toEqual([]);
  });

  it('POST sendet nur gesetzte Felder und liefert Buchung + Saldo', async () => {
    const done = api.addOvertimeCorrection({ date: '2027-02-03', targetBalanceMs: 7_200_000, note: 'Abgleich' }, 'p1');
    const req = http.expectOne(r => r.url.endsWith('/api/overtime/corrections'));
    expect(req.request.method).toBe('POST');
    expect(req.request.params.get('profileId')).toBe('p1');
    expect(req.request.body).toEqual({ date: '2027-02-03', targetBalanceMs: 7_200_000, note: 'Abgleich' });
    req.flush({
      correction: { id: 'c', date: '2027-02-03', amountMs: 3_600_000, note: 'Abgleich', createdAt: '2027-02-03T10:00:00Z' },
      balance: balanceDto,
    }, { status: 201, statusText: 'Created' });
    const r = await done;
    expect(r.correction).toEqual({
      id: 'c', date: '2027-02-03', amountMs: 3_600_000, note: 'Abgleich', createdAt: new Date('2027-02-03T10:00:00Z'),
    });
    expect(r.balance.mode).toBe('ledger');
    expect(r.balance.balanceMs).toBe(7_200_000);
  });

  it('POST ohne Notiz sendet kein note-Feld; Differenz 0 = correction null', async () => {
    const done = api.addOvertimeCorrection({ date: '2027-02-03', amountMs: 60_000 });
    const req = http.expectOne(r => r.url.endsWith('/api/overtime/corrections'));
    expect(req.request.body).toEqual({ date: '2027-02-03', amountMs: 60_000 });
    req.flush({ correction: null, balance: balanceDto });
    expect((await done).correction).toBeNull();
  });

  it('POST-Fehler wird als HttpErrorResponse mit Problem-Details geworfen', async () => {
    const done = api.addOvertimeCorrection({ date: '2027-02-03', targetBalanceMs: 0 });
    http.expectOne(r => r.url.endsWith('/api/overtime/corrections')).flush(
      { code: 'invalid_amount', field: 'targetBalanceMs' }, { status: 400, statusText: 'Bad Request' },
    );
    const e = await done.catch((x: unknown) => x);
    expect(e).toBeInstanceOf(HttpErrorResponse);
    expect((e as HttpErrorResponse).error).toEqual({ code: 'invalid_amount', field: 'targetBalanceMs' });
  });

  it('DELETE mit kodierter ID und profileId', async () => {
    const done = api.deleteOvertimeCorrection('a/b', 'p1');
    const req = http.expectOne(r => r.url.endsWith('/api/overtime/corrections/a%2Fb'));
    expect(req.request.method).toBe('DELETE');
    expect(req.request.params.get('profileId')).toBe('p1');
    req.flush(null, { status: 204, statusText: 'No Content' });
    await expect(done).resolves.toBeUndefined();
  });
});

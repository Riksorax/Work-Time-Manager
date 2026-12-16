import { TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { firstValueFrom } from 'rxjs';
import { ApiClient } from './api-client';

describe('ApiClient Gleitzeit-Saldo (#536)', () => {
  let api: ApiClient;
  let http: HttpTestingController;

  beforeEach(() => {
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    api = TestBed.inject(ApiClient);
    http = TestBed.inject(HttpTestingController);
  });

  afterEach(() => http.verify());

  it('GET /overtime/balance mit date, tz und profileId; ledger-Antwort 1:1', async () => {
    const done = api.getOvertimeBalance('2027-02-03', 'America/Los_Angeles', 'p1');
    const req = http.expectOne(r => r.url.endsWith('/api/overtime/balance'));
    expect(req.request.method).toBe('GET');
    expect(req.request.params.get('date')).toBe('2027-02-03');
    expect(req.request.params.get('tz')).toBe('America/Los_Angeles');
    expect(req.request.params.get('profileId')).toBe('p1');
    const months = [{ month: '2027-01', overtimeMs: 3600000, correctionsMs: 0, endBalanceMs: 48840000 }];
    req.flush({
      mode: 'ledger', date: '2027-02-03', balanceMs: 45240000, referenceDayMs: 1800000, startDate: '2027-01-20',
      startBalanceMs: 45240000, correctionsMs: 5400000, openEntryDates: ['2027-02-01'], months, lastUpdated: null,
    });
    expect(await done).toEqual({
      mode: 'ledger', date: '2027-02-03', balanceMs: 45240000, referenceDayMs: 1800000, startDate: '2027-01-20',
      startBalanceMs: 45240000, correctionsMs: 5400000, openEntryDates: ['2027-02-01'], months, lastUpdated: null,
    });
  });

  it('legacy-Antwort: lastUpdated als Zeitpunkt, fehlende Listen leer, ohne profileId', async () => {
    const done = api.getOvertimeBalance('2026-12-16', 'Europe/Berlin');
    const req = http.expectOne(r => r.url.endsWith('/api/overtime/balance'));
    expect(req.request.params.has('profileId')).toBe(false);
    req.flush({ mode: 'legacy', date: '2026-12-16', balanceMs: 7500000, referenceDayMs: 0, lastUpdated: '2026-12-15T17:00:00Z' });
    const b = await done;
    expect(b.mode).toBe('legacy');
    expect(b.lastUpdated?.getTime()).toBe(Date.parse('2026-12-15T17:00:00Z'));
    expect(b.openEntryDates).toEqual([]);
    expect(b.months).toEqual([]);
    expect(b.startDate).toBeNull();
  });

  it('unbekannter Modus gilt als legacy', async () => {
    const done = api.getOvertimeBalance('2026-12-16', 'Europe/Berlin');
    http.expectOne(r => r.url.endsWith('/api/overtime/balance')).flush({ mode: 'x', date: '2026-12-16', balanceMs: 0, referenceDayMs: 0 });
    expect((await done).mode).toBe('legacy');
  });

  it('Monatsbericht sendet den Bezugstag als date (nur wenn gesetzt)', async () => {
    const empty = { month: '2027-02-01T00:00:00Z', totalWorkedMs: 0, totalBreaksMs: 0, workDays: 0, avgPerDayMs: 0,
      avgPerWeekMs: 0, monthlyOvertimeMs: 0, totalOvertimeMs: 0, weeks: [], days: [] };
    const withDate = firstValueFrom(api.getMonthlyReport(2027, 2, 'p1', '2027-02-03'));
    const r1 = http.expectOne(r => r.url.endsWith('/api/reports/monthly/2027/2'));
    expect(r1.request.params.get('date')).toBe('2027-02-03');
    expect(r1.request.params.get('profileId')).toBe('p1');
    r1.flush(empty);
    await withDate;
    const without = firstValueFrom(api.getMonthlyReport(2027, 2));
    const r2 = http.expectOne(r => r.url.endsWith('/api/reports/monthly/2027/2'));
    expect(r2.request.params.keys()).toEqual([]);
    r2.flush(empty);
    await without;
  });
});

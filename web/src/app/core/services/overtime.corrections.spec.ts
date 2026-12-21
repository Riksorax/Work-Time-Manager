import { TestBed } from '@angular/core/testing';
import { HttpErrorResponse } from '@angular/common/http';
import { OvertimeService } from './overtime';
import { AuthService } from '../auth/auth';
import { ApiClient } from './api-client';
import { WorkProfileService } from './work-profile';
import { WorkEntryService } from './work-entry';
import { readGuestLedger, writeGuestLedger, GuestLedgerDoc } from './guest-overtime-ledger';
import { OvertimeCorrectionError } from './overtime-correction-error';
import { createFakeWorkProfile } from '../../shared/testing/work-profile-fake';
import { ledgerBalance } from '../../shared/testing/overtime-balance-fake';
import { WorkEntry, WorkEntryType } from '../../shared/models';

/**
 * Korrekturbuchungen im OvertimeService (#536, W4): eingeloggt über die API (Profil, Fehler nach `code`, Modus aus der
 * Antwort), Gast lokal im Gast-Ledger (Differenz zum lokal gerechneten Saldo, Prüfungen wie das Backend, Löschen).
 * Bezugstage werden übergeben, kein echtes Datum.
 */

const MIN = 60_000;

function work(day: string, start: string, end?: string): WorkEntry {
  const [y, m, d] = day.split('-').map(Number);
  const at = (t: string) => { const [h, mi] = t.split(':').map(Number); return new Date(y, m - 1, d, h, mi); };
  return {
    id: day, date: new Date(y, m - 1, d), workStart: at(start), workEnd: end ? at(end) : undefined,
    breaks: [], isManuallyEntered: false, type: WorkEntryType.Work,
  };
}

function guestDoc(extra: Partial<GuestLedgerDoc> = {}): GuestLedgerDoc {
  return {
    version: 1, startDate: '2027-01-04', startMinutes: 60, activatedAt: '2027-01-04T08:00:00.000Z',
    legacyMinutes: 60, legacyLastUpdated: null, startAdjustmentMinutes: 0, corrections: [],
    targetHistory: [{ from: '2027-01-04', weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5] }],
    ...extra,
  };
}

function httpError(status: number, error: unknown): HttpErrorResponse {
  return new HttpErrorResponse({ status, error });
}

async function rejection(p: Promise<unknown>): Promise<OvertimeCorrectionError> {
  const e = await p.then(() => null, (x: unknown) => x);
  expect(e).toBeInstanceOf(OvertimeCorrectionError);
  return e as OvertimeCorrectionError;
}

describe('OvertimeService Korrekturbuchungen (#536 W4)', () => {
  let api: {
    getOvertimeBalance: ReturnType<typeof vi.fn>;
    getOvertimeCorrections: ReturnType<typeof vi.fn>;
    addOvertimeCorrection: ReturnType<typeof vi.fn>;
    deleteOvertimeCorrection: ReturnType<typeof vi.fn>;
  };
  let entries: WorkEntry[];

  function setup(uid: string | null): OvertimeService {
    api = {
      getOvertimeBalance: vi.fn(async (date: string) => ledgerBalance(date, 42 * MIN, 0)),
      getOvertimeCorrections: vi.fn().mockResolvedValue([]),
      addOvertimeCorrection: vi.fn(async (req: { date: string }) => ({
        correction: null, balance: ledgerBalance(req.date, 90 * MIN, 0),
      })),
      deleteOvertimeCorrection: vi.fn().mockResolvedValue(undefined),
    };
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: AuthService, useValue: { uid } },
        { provide: ApiClient, useValue: api },
        { provide: WorkProfileService, useValue: createFakeWorkProfile('B') },
        { provide: WorkEntryService, useValue: { getAllLocalEntries: () => entries } },
      ],
    });
    return TestBed.inject(OvertimeService);
  }

  beforeEach(() => { localStorage.clear(); entries = []; });
  afterEach(() => { TestBed.resetTestingModule(); localStorage.clear(); });

  describe('eingeloggt', () => {
    it('Liste, Buchen und Löschen gehen mit dem Profil an die API (Standard-Profil ohne profileId)', async () => {
      const svc = setup('u1');
      await svc.getCorrections('A');
      expect(api.getOvertimeCorrections).toHaveBeenCalledWith('A');
      await svc.addCorrection({ date: '2027-02-03', targetBalanceMs: 90 * MIN, note: 'x' }, 'default');
      expect(api.addOvertimeCorrection).toHaveBeenCalledWith({ date: '2027-02-03', targetBalanceMs: 90 * MIN, note: 'x' }, undefined);
      await svc.deleteCorrection('c1');
      expect(api.deleteOvertimeCorrection).toHaveBeenCalledWith('c1', 'B'); // ohne Argument: aktives Profil
    });

    it('Buchen merkt den Modus aus dem Saldo der Antwort', async () => {
      const svc = setup('u1');
      expect(svc.knownMode('A')).toBeUndefined();
      const r = await svc.addCorrection({ date: '2027-02-03', targetBalanceMs: 90 * MIN }, 'A');
      expect(r.balance.balanceMs).toBe(90 * MIN);
      expect(svc.knownMode('A')).toBe('ledger');
    });

    it('Problem-Details werden zu OvertimeCorrectionError mit code und field', async () => {
      const svc = setup('u1');
      api.addOvertimeCorrection.mockRejectedValueOnce(httpError(400, { code: 'invalid_amount', field: 'targetBalanceMs' }));
      const e = await rejection(svc.addCorrection({ date: '2027-02-03', targetBalanceMs: 0 }, 'A'));
      expect(e.code).toBe('invalid_amount');
      expect(e.field).toBe('targetBalanceMs');
    });

    it('concurrent_update und not_found behalten ihren Code', async () => {
      const svc = setup('u1');
      api.addOvertimeCorrection.mockRejectedValueOnce(httpError(409, { code: 'concurrent_update', field: null }));
      expect((await rejection(svc.addCorrection({ date: '2027-02-03', amountMs: MIN }, 'A'))).code).toBe('concurrent_update');
      api.deleteOvertimeCorrection.mockRejectedValueOnce(httpError(404, { code: 'not_found', field: null }));
      expect((await rejection(svc.deleteCorrection('x', 'A'))).code).toBe('not_found');
    });

    it('ledger_inactive setzt den gemerkten Modus auf legacy', async () => {
      const svc = setup('u1');
      await svc.getBalance('2027-02-03', 'A');
      expect(svc.knownMode('A')).toBe('ledger');
      api.getOvertimeCorrections.mockRejectedValueOnce(httpError(409, { code: 'ledger_inactive', field: null }));
      expect((await rejection(svc.getCorrections('A'))).code).toBe('ledger_inactive');
      expect(svc.knownMode('A')).toBe('legacy');
    });

    it('ohne Verbindung (Status 0) = network, sonstige Fehler ohne code = unknown', async () => {
      const svc = setup('u1');
      api.getOvertimeCorrections.mockRejectedValueOnce(httpError(0, new ProgressEvent('error')));
      expect((await rejection(svc.getCorrections('A'))).code).toBe('network');
      api.getOvertimeCorrections.mockRejectedValueOnce(httpError(500, 'boom'));
      expect((await rejection(svc.getCorrections('A'))).code).toBe('unknown');
      api.getOvertimeCorrections.mockRejectedValueOnce(new Error('kaputt'));
      expect((await rejection(svc.getCorrections('A'))).code).toBe('unknown');
    });
  });

  describe('Gast (lokales Gast-Ledger)', () => {
    it('ohne Gast-Ledger (Gast vor dem Stichtag) = ledger_inactive', async () => {
      const svc = setup(null);
      expect((await rejection(svc.getCorrections())).code).toBe('ledger_inactive');
      expect((await rejection(svc.addCorrection({ date: '2026-12-30', targetBalanceMs: 0 }))).code).toBe('ledger_inactive');
    });

    it('Saldo anpassen bucht die Differenz zum Saldo am Ende des Tages und liefert den neuen Saldo', async () => {
      writeGuestLedger(guestDoc());
      entries = [work('2027-01-04', '08:00', '17:00')]; // +60 min → Saldo 120 min
      const svc = setup(null);
      const r = await svc.addCorrection({ date: '2027-01-05', targetBalanceMs: 30 * MIN, note: '  Abgleich  ' });
      expect(r.correction).toMatchObject({ date: '2027-01-05', amountMs: -90 * MIN, note: 'Abgleich' });
      expect(r.correction!.id).toMatch(/^[0-9a-f]{32}$/);
      expect(r.balance.mode).toBe('ledger');
      expect(r.balance.balanceMs).toBe(30 * MIN);
      expect(r.balance.correctionsMs).toBe(-90 * MIN);
      const stored = readGuestLedger()!.corrections;
      expect(stored).toHaveLength(1);
      expect(stored[0]).toMatchObject({ date: '2027-01-05', minutes: -90, note: 'Abgleich' });
      expect((await svc.getBalance('2027-01-05')).balanceMs).toBe(30 * MIN);
    });

    it('Differenz 0: nichts gebucht, correction null, Saldo unverändert', async () => {
      writeGuestLedger(guestDoc());
      const svc = setup(null);
      const r = await svc.addCorrection({ date: '2027-01-05', targetBalanceMs: 60 * MIN });
      expect(r.correction).toBeNull();
      expect(r.balance.balanceMs).toBe(60 * MIN);
      expect(readGuestLedger()!.corrections).toEqual([]);
    });

    it('Differenz kaufmännisch auf Minuten gerundet', async () => {
      writeGuestLedger(guestDoc({ startMinutes: 0 }));
      // 08:00:00–16:00:30 = 8 h + 30 s → Saldo +30 s; Ziel 0 → −1 min (halbe Minute vom Nullpunkt weg)
      const e = work('2027-01-04', '08:00', '16:00');
      e.workEnd = new Date(e.workEnd!.getTime() + 30_000);
      entries = [e];
      const svc = setup(null);
      const r = await svc.addCorrection({ date: '2027-01-04', targetBalanceMs: 0 });
      expect(r.correction!.amountMs).toBe(-MIN);
    });

    it('Prüfungen wie das Backend: Datum, Betrag, Notiz, Stichtag, Höchstzahl', async () => {
      writeGuestLedger(guestDoc());
      const svc = setup(null);
      const check = async (req: Parameters<OvertimeService['addCorrection']>[0], code: string, field: string | null) => {
        const e = await rejection(svc.addCorrection(req));
        expect([e.code, e.field]).toEqual([code, field]);
      };
      await check({ date: '2027-02-30', targetBalanceMs: 0 }, 'invalid_date', 'date');
      await check({ date: '2027-01-05' }, 'invalid_amount', null);
      await check({ date: '2027-01-05', amountMs: MIN, targetBalanceMs: 0 }, 'invalid_amount', null);
      await check({ date: '2027-01-05', amountMs: 0 }, 'invalid_amount', 'amountMs');
      await check({ date: '2027-01-05', amountMs: 30_000 }, 'invalid_amount', 'amountMs');
      await check({ date: '2027-01-05', targetBalanceMs: 100_001 * MIN }, 'invalid_amount', 'targetBalanceMs');
      await check({ date: '2027-01-05', targetBalanceMs: 0, note: 'x'.repeat(201) }, 'invalid_note', 'note');
      await check({ date: '2027-01-03', targetBalanceMs: 0 }, 'before_start', 'date');
      // Differenz über 100 000 min
      await check({ date: '2027-01-05', targetBalanceMs: -100_000 * MIN }, 'invalid_amount', 'targetBalanceMs');
      writeGuestLedger(guestDoc({
        corrections: Array.from({ length: 500 }, (_, i) => ({
          id: `c${i}`, date: '2027-01-04', minutes: 1, createdAt: '2027-01-04T08:00:00.000Z',
        })),
      }));
      await check({ date: '2027-01-05', amountMs: MIN }, 'too_many_corrections', null);
      expect(readGuestLedger()!.corrections).toHaveLength(500);
    });

    it('Betrag direkt buchen (amountMs)', async () => {
      writeGuestLedger(guestDoc());
      const svc = setup(null);
      const r = await svc.addCorrection({ date: '2027-01-05', amountMs: 15 * MIN });
      expect(r.correction!.amountMs).toBe(15 * MIN);
      expect(r.correction!.note).toBeNull();
      expect(r.balance.balanceMs).toBe(75 * MIN);
    });

    it('Liste absteigend nach Datum, dann Buchungszeit; Löschen entfernt lokal, unbekannt = not_found', async () => {
      writeGuestLedger(guestDoc({
        corrections: [
          { id: 'a', date: '2027-01-05', minutes: 10, createdAt: '2027-01-05T08:00:00.000Z' },
          { id: 'b', date: '2027-01-07', minutes: -5, note: 'n', createdAt: '2027-01-07T08:00:00.000Z' },
          { id: 'c', date: '2027-01-05', minutes: 20, createdAt: '2027-01-05T09:00:00.000Z' },
        ],
      }));
      const svc = setup(null);
      const list = await svc.getCorrections();
      expect(list.map(c => c.id)).toEqual(['b', 'c', 'a']);
      expect(list[0]).toEqual({
        id: 'b', date: '2027-01-07', amountMs: -5 * MIN, note: 'n', createdAt: new Date('2027-01-07T08:00:00.000Z'),
      });
      expect(list[1].note).toBeNull();
      await svc.deleteCorrection('c');
      expect(readGuestLedger()!.corrections.map(c => c.id)).toEqual(['a', 'b']);
      expect((await rejection(svc.deleteCorrection('c'))).code).toBe('not_found');
    });
  });
});

import { TestBed } from '@angular/core/testing';
import { HttpErrorResponse } from '@angular/common/http';
import { GUEST_LEDGER_START, OvertimeService, legacyBalance } from './overtime';
import { AuthService } from '../auth/auth';
import { ApiClient } from './api-client';
import { WorkProfileService } from './work-profile';
import { WorkEntryService } from './work-entry';
import { LS_OVERTIME_LEDGER, readGuestLedger, recordGuestTargetChange } from './guest-overtime-ledger';
import { createFakeWorkProfile } from '../../shared/testing/work-profile-fake';
import { ledgerBalance } from '../../shared/testing/overtime-balance-fake';
import { WorkEntry, WorkEntryType } from '../../shared/models';

/**
 * OvertimeService mit Modus (#536, W3): Saldo-Abruf eingeloggt (Profil, Bezugstag, Zone, Modus-Cache, Rückfall bei
 * älterer API, Sperre während der Datenübernahme R6) und Gast-Umstellung ab dem festen Stichtag (F10, vor/an/nach).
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

describe('OvertimeService Saldo mit Modus (#536)', () => {
  let api: {
    getOvertimeBalance: ReturnType<typeof vi.fn>;
    getOvertimeMs: ReturnType<typeof vi.fn>;
    getOvertimeLastUpdate: ReturnType<typeof vi.fn>;
    saveOvertimeMs: ReturnType<typeof vi.fn>;
  };
  let entries: WorkEntry[];

  function setup(uid: string | null, start?: string): OvertimeService {
    api = {
      getOvertimeBalance: vi.fn(async (date: string) => ledgerBalance(date, 42 * MIN, 0)),
      getOvertimeMs: vi.fn().mockResolvedValue(30 * MIN),
      getOvertimeLastUpdate: vi.fn().mockResolvedValue(null),
      saveOvertimeMs: vi.fn().mockResolvedValue(undefined),
    };
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: AuthService, useValue: { uid } },
        { provide: ApiClient, useValue: api },
        { provide: WorkProfileService, useValue: createFakeWorkProfile('B') },
        { provide: WorkEntryService, useValue: { getAllLocalEntries: () => entries } },
        ...(start ? [{ provide: GUEST_LEDGER_START, useValue: start }] : []),
      ],
    });
    return TestBed.inject(OvertimeService);
  }

  beforeEach(() => { localStorage.clear(); entries = []; });
  afterEach(() => { TestBed.resetTestingModule(); localStorage.clear(); });

  describe('eingeloggt', () => {
    it('ruft GET /overtime/balance mit Bezugstag, Gerätezone und Profil und merkt den Modus', async () => {
      const svc = setup('u1');
      expect(svc.knownMode('A')).toBeUndefined();
      const b = await svc.getBalance('2027-02-03', 'A');
      expect(api.getOvertimeBalance).toHaveBeenCalledWith('2027-02-03', Intl.DateTimeFormat().resolvedOptions().timeZone, 'A');
      expect(b.mode).toBe('ledger');
      expect(svc.knownMode('A')).toBe('ledger');
      expect(svc.knownMode('default')).toBeUndefined();
      expect(await svc.getMode('A')).toBe('ledger');
      expect(api.getOvertimeBalance).toHaveBeenCalledTimes(1);
    });

    it('Standard-Profil: profileId fehlt (undefined)', async () => {
      const svc = setup('u1');
      await svc.getBalance('2027-02-03', 'default');
      expect(api.getOvertimeBalance.mock.calls[0][2]).toBeUndefined();
    });

    it('ältere API ohne Endpunkt (404): alter Weg, Modus legacy', async () => {
      const svc = setup('u1');
      api.getOvertimeBalance.mockRejectedValue(new HttpErrorResponse({ status: 404 }));
      const last = new Date(2026, 11, 1, 18, 0);
      api.getOvertimeLastUpdate.mockResolvedValue(last);
      expect(await svc.getBalance('2026-12-16', 'A')).toEqual(legacyBalance('2026-12-16', 30 * MIN, last));
      expect(svc.knownMode('A')).toBe('legacy');
    });

    it('andere Fehler werden geworfen', async () => {
      const svc = setup('u1');
      api.getOvertimeBalance.mockRejectedValue(new HttpErrorResponse({ status: 500 }));
      await expect(svc.getBalance('2026-12-16')).rejects.toBeInstanceOf(HttpErrorResponse);
    });

    it('holdBalance hält den Abruf bis zur letzten Freigabe an (R6)', async () => {
      const svc = setup('u1');
      const r1 = svc.holdBalance();
      const r2 = svc.holdBalance();
      let done = false;
      const p = svc.getBalance('2027-02-03').then(() => { done = true; });
      await Promise.resolve();
      await Promise.resolve();
      expect(api.getOvertimeBalance).not.toHaveBeenCalled();
      r1();
      r1(); // doppelte Freigabe wirkt nur einmal
      await Promise.resolve();
      expect(api.getOvertimeBalance).not.toHaveBeenCalled();
      r2();
      await p;
      expect(done).toBe(true);
      expect(api.getOvertimeBalance).toHaveBeenCalledTimes(1);
    });
  });

  describe('Gast-Umstellung (F10, fester Stichtag)', () => {
    it('vor dem Stichtag: legacy aus overtime_value, kein Ledger', async () => {
      localStorage.setItem('overtime_value', '125');
      const svc = setup(null);
      const b = await svc.getBalance('2026-12-31');
      expect(b.mode).toBe('legacy');
      expect(b.balanceMs).toBe(125 * MIN);
      expect(localStorage.getItem(LS_OVERTIME_LEDGER)).toBeNull();
      expect(svc.knownMode()).toBeUndefined();
    });

    it('am Stichtag: Umstellung mit Startwert = alter Saldo, Ledger gespeichert, Zahl unverändert', async () => {
      localStorage.setItem('overtime_value', '125');
      entries = [work('2026-12-30', '08:00', '18:00')]; // vor dem Stichtag: zählt nicht
      const svc = setup(null);
      const b = await svc.getBalance('2027-01-01');
      expect(b.mode).toBe('ledger');
      expect(b.balanceMs).toBe(125 * MIN);
      const doc = readGuestLedger()!;
      expect(doc.startDate).toBe('2027-01-01');
      expect(doc.startMinutes).toBe(125);
      expect(doc.legacyMinutes).toBe(125);
      expect(doc.targetHistory).toEqual([{ from: '2027-01-01', weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5] }]);
      expect(svc.knownMode()).toBe('ledger');
    });

    it('nach dem Stichtag: Einträge ab dem Stichtag zählen, offene nicht; Tagesanteil des Bezugstags', async () => {
      localStorage.setItem('overtime_value', '60');
      const svc = setup(null);
      await svc.getBalance('2027-01-04'); // Umstellung am Montag
      entries = [
        work('2027-01-04', '08:00', '17:00'), // +60 min (9 h, keine Pause erfasst)
        work('2027-01-05', '08:00', '15:00'), // −60 min
        work('2027-01-06', '08:00'),          // offen: zählt nicht
      ];
      const b = await svc.getBalance('2027-01-05');
      expect(b.balanceMs).toBe(60 * MIN);
      expect(b.referenceDayMs).toBe(-60 * MIN);
      const later = await svc.getBalance('2027-01-06');
      expect(later.balanceMs).toBe(60 * MIN);
      expect(later.openEntryDates).toEqual(['2027-01-06']);
      expect(readGuestLedger()!.startDate).toBe('2027-01-04'); // keine zweite Umstellung
    });

    it('Stichtag injizierbar (Token)', async () => {
      const svc = setup(null, '2026-06-01');
      expect((await svc.getBalance('2026-06-01')).mode).toBe('ledger');
    });

    it('Soll-Änderung als Gast gilt ab dem Änderungstag (Soll-Historie)', async () => {
      const svc = setup(null);
      await svc.getBalance('2027-01-04');
      recordGuestTargetChange({ weeklyTargetHours: 20, workdays: [1, 2, 3, 4, 5] }, '2027-01-05');
      entries = [work('2027-01-04', '08:00', '16:00'), work('2027-01-05', '08:00', '12:00')];
      // Montag 8 h Soll → 0; Dienstag 4 h Soll → 0. Mit rückwirkendem Soll wäre Montag +4 h.
      expect((await svc.getBalance('2027-01-05')).balanceMs).toBe(0);
    });
  });

  describe('Datenübernahme', () => {
    it('localTransferMs: ohne Ledger overtime_value, mit Ledger der gerechnete Saldo; clearLocal räumt alles', async () => {
      localStorage.setItem('overtime_value', '30');
      const svc = setup(null);
      expect(svc.localTransferMs('2026-12-20')).toBe(30 * MIN);
      await svc.getBalance('2027-01-04');
      entries = [work('2027-01-04', '08:00', '17:00')];
      expect(svc.localTransferMs('2027-01-04')).toBe(90 * MIN);
      localStorage.setItem('overtime_last_update', new Date(2027, 0, 4).toISOString());
      svc.clearLocal();
      expect(localStorage.getItem('overtime_value')).toBeNull();
      expect(localStorage.getItem('overtime_last_update')).toBeNull();
      expect(localStorage.getItem(LS_OVERTIME_LEDGER)).toBeNull();
    });
  });
});

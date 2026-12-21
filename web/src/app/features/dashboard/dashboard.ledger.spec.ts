import { TestBed } from '@angular/core/testing';
import { signal } from '@angular/core';
import { BehaviorSubject, defer, of } from 'rxjs';
import { DashboardService } from './dashboard.service';
import { WorkEntryService } from '../../core/services/work-entry';
import { OvertimeService, legacyBalance } from '../../core/services/overtime';
import { SettingsService } from '../../core/services/settings';
import { AuthService } from '../../core/auth/auth';
import { WorkProfileService } from '../../core/services/work-profile';
import { createFakeWorkProfile } from '../../shared/testing/work-profile-fake';
import { ledgerBalance } from '../../shared/testing/overtime-balance-fake';
import { toDateKey } from '../../shared/utils/german-holidays.util';
import { DEFAULT_SETTINGS, UserSettings, WorkEntry, WorkEntryType } from '../../shared/models/index';
import { OvertimeBalance } from '../../domain/models/overtime-balance.models';

/**
 * Dashboard im Saldo-Modus ledger (#536, W3, Plan 2.3): Basis = `balanceMs − referenceDayMs` (nur wenn der angezeigte
 * Eintrag am Bezugstag liegt) + Live-Anteil; kein Saldo-Write; nach einer Aktion Saldo vom Backend; Tageswechsel (#372)
 * und Fortsetzen (#385). Gegenprobe legacy: der alte Weg schreibt weiter. Soll: 40 h Mo–Fr = 8 h.
 */

const MIN = 60_000;
const H = 60 * MIN;

function mkEntry(y: number, m: number, d: number, extra: Partial<WorkEntry> = {}): WorkEntry {
  const date = new Date(y, m, d);
  return { id: toDateKey(date), date, breaks: [], isManuallyEntered: false, type: WorkEntryType.Work, ...extra };
}

function setup(entries: WorkEntry[], balances: (date: string) => Promise<OvertimeBalance>) {
  const store = new Map<string, WorkEntry>(entries.map(e => [e.id, e]));
  const settings$ = new BehaviorSubject<UserSettings>({ ...DEFAULT_SETTINGS, bundesland: null });
  const user = signal<{ uid: string } | null>({ uid: 'u1' });
  const saveEntry = vi.fn(async (e: WorkEntry) => { store.set(e.id, e); });
  const getTodayEntry = vi.fn(() => defer(() => of(store.get(toDateKey(new Date())) ?? null)));
  const getBalance = vi.fn((date: string) => balances(date));
  const saveOvertime = vi.fn().mockResolvedValue(undefined);
  const saveLastUpdateDate = vi.fn().mockResolvedValue(undefined);
  const getOvertime = vi.fn().mockResolvedValue(0);
  TestBed.resetTestingModule();
  TestBed.configureTestingModule({
    providers: [
      { provide: WorkEntryService, useValue: {
        getTodayEntry,
        emptyEntry: (d: Date) => mkEntry(d.getFullYear(), d.getMonth(), d.getDate()),
        saveEntry,
        getEntriesForMonthOnce: async (y: number, m: number) =>
          [...store.values()].filter(e => e.date.getFullYear() === y && e.date.getMonth() + 1 === m),
      } },
      { provide: OvertimeService, useValue: { getBalance, saveOvertime, saveLastUpdateDate, getOvertime } },
      { provide: SettingsService, useValue: { getSettings: () => settings$.asObservable(), saveSettings: vi.fn() } },
      { provide: AuthService, useValue: { user, get uid() { return user()?.uid ?? null; } } },
      { provide: WorkProfileService, useValue: createFakeWorkProfile() },
    ],
  });
  const svc = TestBed.inject(DashboardService);
  return { svc, store, saveEntry, getBalance, saveOvertime, saveLastUpdateDate, getOvertime, getTodayEntry };
}

describe('DashboardService Saldo-Modus ledger (#536)', () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    TestBed.resetTestingModule();
    vi.useRealTimers();
  });

  it('Basis-Formel: abgeschlossener heutiger Eintrag, Basis = Saldo − Tagesanteil, Gesamt = Basis + lokaler Tag', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 18, 0)); // Montag
    const e = mkEntry(2026, 9, 5, {
      workStart: new Date(2026, 9, 5, 8, 0), workEnd: new Date(2026, 9, 5, 17, 0),
      breaks: [{ id: 'b', name: 'Pause', start: new Date(2026, 9, 5, 12, 0), end: new Date(2026, 9, 5, 12, 30), isAutomatic: false }],
    });
    // Lokaler Tag: 8,5 h − 8 h = +30 min. Backend meldet zusätzlich +5 min (andere Regel) → Basis 120 − 35 = 85 min.
    const h = setup([e], async date => ledgerBalance(date, 120 * MIN, 35 * MIN));
    await vi.advanceTimersByTimeAsync(0);
    expect(h.getBalance).toHaveBeenCalledWith('2026-10-05', 'default');
    expect(h.svc.balanceMode()).toBe('ledger');
    expect(h.svc.dailyOvertime()).toBe(30 * MIN);
    expect(h.svc.totalOvertime()).toBe(85 * MIN + 30 * MIN);
    expect(h.getOvertime).not.toHaveBeenCalled();
  });

  it('Tagesanteil eines anderen Bezugstags wird nicht abgezogen', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
    const e = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 8, 0), workEnd: new Date(2026, 9, 5, 16, 0) });
    const h = setup([e], async () => ledgerBalance('2026-10-04', 60 * MIN, 15 * MIN));
    await vi.advanceTimersByTimeAsync(0);
    expect(h.svc.totalOvertime()).toBe(60 * MIN);
  });

  it('laufender Eintrag: Basis = Saldo (zählt im Backend 0), live dazu', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 12, 0));
    const e = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 8, 0) });
    const h = setup([e], async date => ledgerBalance(date, 100 * MIN, 0));
    await vi.advanceTimersByTimeAsync(1000);
    expect(h.svc.isTimerRunning()).toBe(true);
    const live = Date.now() - new Date(2026, 9, 5, 8, 0).getTime() - 8 * H;
    expect(h.svc.totalOvertime()).toBe(100 * MIN + live);
  });

  it('Stop: Eintrag gespeichert, kein Saldo-PUT, danach Saldo vom Backend übernommen', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 16, 30));
    const e = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 8, 0) });
    let call = 0;
    const h = setup([e], async date => (++call === 1 ? ledgerBalance(date, 100 * MIN, 0) : ledgerBalance(date, 110 * MIN, 10 * MIN)));
    await vi.advanceTimersByTimeAsync(0);
    await h.svc.startOrStopTimer();
    expect(h.saveEntry).toHaveBeenCalledTimes(1);
    expect(h.saveOvertime).not.toHaveBeenCalled();
    expect(h.saveLastUpdateDate).not.toHaveBeenCalled();
    expect(h.getBalance).toHaveBeenCalledTimes(2);
    expect(h.getBalance.mock.calls[1][0]).toBe('2026-10-05');
    // 8,5 h brutto − 30 min Pflichtpause − 8 h Soll = 0; Basis aus dem Backend: 110 − 10.
    expect(h.svc.dailyOvertime()).toBe(0);
    expect(h.svc.totalOvertime()).toBe(100 * MIN);
  });

  it('Stop: scheitert das Nachladen, bleibt der optimistische Wert (kein Fehler)', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 17, 0));
    const e = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 8, 0) });
    let call = 0;
    const h = setup([e], async date => {
      if (++call > 1) throw new Error('offline');
      return ledgerBalance(date, 100 * MIN, 0);
    });
    await vi.advanceTimersByTimeAsync(0);
    await expect(h.svc.startOrStopTimer()).resolves.toBeUndefined();
    // 9 h brutto − 45 min Pflichtpause − 8 h = +15 min
    expect(h.svc.totalOvertime()).toBe(115 * MIN);
    expect(h.saveOvertime).not.toHaveBeenCalled();
  });

  it('manuelle Endzeit und Pause löschen schreiben keinen Saldo', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
    const e = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 8, 0), workEnd: new Date(2026, 9, 5, 16, 0) });
    const h = setup([e], async date => ledgerBalance(date, 50 * MIN, 0));
    await vi.advanceTimersByTimeAsync(0);
    await h.svc.setManualEndTime('17:00');
    expect(h.saveEntry).toHaveBeenCalled();
    expect(h.saveOvertime).not.toHaveBeenCalled();
  });

  it('„Überstunden anpassen" schreibt im Modus ledger nichts und ändert die Anzeige nicht', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
    const h = setup([], async date => ledgerBalance(date, 50 * MIN, 0));
    await vi.advanceTimersByTimeAsync(0);
    await h.svc.updateInitialOvertime(999 * MIN);
    expect(h.saveOvertime).not.toHaveBeenCalled();
    expect(h.svc.totalOvertime()).toBe(50 * MIN);
  });

  it('Tageswechsel mit laufendem Timer (#372): kein Reinit, Basis zum neuen Bezugstag, Soll des Eintragstags', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 23, 59, 0));
    const e = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 20, 0) });
    const h = setup([e], async date => (date === '2026-10-05'
      ? ledgerBalance(date, 100 * MIN, 0)
      : ledgerBalance(date, 130 * MIN, 50 * MIN))); // neuer Tag: Korrektur +30; Tagesanteil gehört nicht zum Eintrag
    await vi.advanceTimersByTimeAsync(1000);
    const reads = h.getTodayEntry.mock.calls.length;
    await vi.advanceTimersByTimeAsync(65_000);
    expect(Date.now()).toBeGreaterThan(new Date(2026, 9, 6).getTime());
    expect(h.getBalance.mock.calls.map(c => c[0])).toEqual(['2026-10-05', '2026-10-06']);
    expect(h.getTodayEntry.mock.calls.length).toBe(reads);
    expect(h.svc.isTimerRunning()).toBe(true);
    const live = Date.now() - new Date(2026, 9, 5, 20, 0).getTime() - 8 * H; // Soll des Montags
    expect(h.svc.totalOvertime()).toBe(130 * MIN + live);
  });

  it('Stop eines Vortags nach Mitternacht: Nachladen zum Eintragstag, danach neuer Tag mit vollem Saldo', async () => {
    vi.setSystemTime(new Date(2026, 9, 6, 0, 30));
    const e = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 16, 0) });
    const h = setup([e], async date => ledgerBalance(date, date === '2026-10-05' ? 90 * MIN : 120 * MIN, date === '2026-10-05' ? 30 * MIN : 0));
    // Eintrag des Vortags ist im Dashboard (laufend über Mitternacht): Start am Vortag laden.
    h.getTodayEntry.mockImplementationOnce(() => defer(() => of(e)));
    await vi.advanceTimersByTimeAsync(0);
    await h.svc.startOrStopTimer();
    await vi.advanceTimersByTimeAsync(0);
    expect(h.saveOvertime).not.toHaveBeenCalled();
    const dates = h.getBalance.mock.calls.map(c => c[0]);
    expect(dates.slice(1)).toEqual(['2026-10-05', '2026-10-06']);
    expect(h.svc.workEntry().id).toBe('2026-10-06');
    expect(h.svc.totalOvertime()).toBe(120 * MIN);
  });

  it('Fortsetzen eines offenen Vortags (#385): Basis = Saldo, offener Eintrag zählt im Backend 0', async () => {
    vi.setSystemTime(new Date(2026, 9, 6, 7, 0));
    const past = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 22, 0) });
    const h = setup([past], async date => ledgerBalance(date, 75 * MIN, 0));
    await vi.advanceTimersByTimeAsync(0);
    expect(h.svc.todayIsEmpty()).toBe(true);
    expect(await h.svc.resumePastEntry(past, 'default')).toBe(true);
    expect(h.getBalance.mock.calls.at(-1)![0]).toBe('2026-10-06');
    const live = Date.now() - new Date(2026, 9, 5, 22, 0).getTime() - 8 * H;
    expect(h.svc.totalOvertime()).toBe(75 * MIN + live);
    expect(h.saveOvertime).not.toHaveBeenCalled();
  });

  it('Gegenprobe legacy: derselbe Stop schreibt den Saldo wie bisher und lädt ihn nicht neu', async () => {
    vi.setSystemTime(new Date(2026, 9, 5, 16, 30));
    const e = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 8, 0) });
    const h = setup([e], async date => legacyBalance(date, 100 * MIN, null));
    await vi.advanceTimersByTimeAsync(0);
    await h.svc.startOrStopTimer();
    expect(h.svc.balanceMode()).toBe('legacy');
    expect(h.saveOvertime).toHaveBeenCalledWith(100 * MIN, 'default');
    expect(h.saveLastUpdateDate).toHaveBeenCalledTimes(1);
    expect(h.getBalance).toHaveBeenCalledTimes(1);
  });

  describe('Korrekturbuchung (#536 W4)', () => {
    const closed = () => mkEntry(2026, 9, 5, {
      workStart: new Date(2026, 9, 5, 8, 0), workEnd: new Date(2026, 9, 5, 17, 0),
      breaks: [{ id: 'b', name: 'Pause', start: new Date(2026, 9, 5, 12, 0), end: new Date(2026, 9, 5, 12, 30), isAutomatic: false }],
    });

    it('Saldo der Antwort wird übernommen (Basis = Saldo − Tagesanteil + lokaler Tag), ohne Nachladen', async () => {
      vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
      const h = setup([closed()], async date => ledgerBalance(date, 120 * MIN, 35 * MIN));
      await vi.advanceTimersByTimeAsync(0);
      expect(h.svc.loadedProfileId).toBe('default');
      h.svc.applyLedgerBalance(ledgerBalance('2026-10-05', 200 * MIN, 35 * MIN), 'default');
      expect(h.svc.totalOvertime()).toBe(165 * MIN + 30 * MIN);
      expect(h.getBalance).toHaveBeenCalledTimes(1);
    });

    it('anderes Profil oder Modus legacy: keine Änderung', async () => {
      vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
      const h = setup([closed()], async date => ledgerBalance(date, 120 * MIN, 35 * MIN));
      await vi.advanceTimersByTimeAsync(0);
      const before = h.svc.totalOvertime();
      h.svc.applyLedgerBalance(ledgerBalance('2026-10-05', 500 * MIN, 0), 'B');
      h.svc.applyLedgerBalance(legacyBalance('2026-10-05', 500 * MIN, null), 'default');
      expect(h.svc.totalOvertime()).toBe(before);
    });

    it('anderer Bezugstag in der Antwort: Saldo wird zum eigenen Bezugstag nachgeladen', async () => {
      vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
      let call = 0;
      const h = setup([closed()], async date => ledgerBalance(date, (++call === 1 ? 120 : 140) * MIN, 35 * MIN));
      await vi.advanceTimersByTimeAsync(0);
      h.svc.applyLedgerBalance(ledgerBalance('2026-10-04', 999 * MIN, 0), 'default');
      await vi.advanceTimersByTimeAsync(0);
      expect(h.getBalance).toHaveBeenCalledTimes(2);
      expect(h.getBalance.mock.calls[1][0]).toBe('2026-10-05');
      expect(h.svc.totalOvertime()).toBe(105 * MIN + 30 * MIN);
    });

    it('refreshLedgerBalance lädt den Saldo neu (nur geladenes Profil im Ledger)', async () => {
      vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
      let call = 0;
      const h = setup([closed()], async date => ledgerBalance(date, (++call === 1 ? 120 : 60) * MIN, 35 * MIN));
      await vi.advanceTimersByTimeAsync(0);
      await h.svc.refreshLedgerBalance('B');
      expect(h.getBalance).toHaveBeenCalledTimes(1);
      await h.svc.refreshLedgerBalance('default');
      expect(h.getBalance).toHaveBeenCalledTimes(2);
      expect(h.svc.totalOvertime()).toBe(25 * MIN + 30 * MIN);
    });

    it('Vorschlagswert des Dialogs: beendet = angezeigter Saldo, laufend = Saldo ohne Live-Anteil', async () => {
      vi.setSystemTime(new Date(2026, 9, 5, 18, 0));
      const h = setup([closed()], async date => ledgerBalance(date, 120 * MIN, 35 * MIN));
      await vi.advanceTimersByTimeAsync(0);
      expect(h.svc.ledgerAdjustBaseMs()).toBe(h.svc.totalOvertime());

      vi.setSystemTime(new Date(2026, 9, 5, 12, 0));
      const running = mkEntry(2026, 9, 5, { workStart: new Date(2026, 9, 5, 8, 0) });
      const r = setup([running], async date => ledgerBalance(date, 100 * MIN, 0));
      await vi.advanceTimersByTimeAsync(1000);
      expect(r.svc.isTimerRunning()).toBe(true);
      expect(r.svc.ledgerAdjustBaseMs()).toBe(100 * MIN);
    });
  });
});

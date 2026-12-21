import { InjectionToken, Injectable, Injector, inject } from '@angular/core';
import { HttpErrorResponse } from '@angular/common/http';
import { AuthService } from '../auth/auth';
import { ApiClient } from './api-client';
import { WorkProfileService } from './work-profile';
import { WorkEntryService } from './work-entry';
import { readLocalSettings } from './settings';
import {
  GuestLedgerCorrection,
  GuestLedgerDoc,
  clearGuestLedger,
  guestLedgerInput,
  readGuestLedger,
  writeGuestLedger,
} from './guest-overtime-ledger';
import { profileIdForApi } from '../../shared/utils/work-profile-path.util';
import { toStoredMinutes } from '../../shared/utils/time-precision.util';
import { toDateKey } from '../../shared/utils/german-holidays.util';
import {
  OvertimeBalance,
  OvertimeCorrectionEntry,
  OvertimeCorrectionRequest,
  OvertimeCorrectionResult,
  OvertimeMode,
} from '../../domain/models/overtime-balance.models';
import {
  MAX_CORRECTIONS,
  differenceToTarget,
  isValidCorrectionMs,
  normalizeCorrectionNote,
} from '../../domain/services/overtime-ledger-rules';
import { OvertimeCorrectionError, toCorrectionError } from './overtime-correction-error';
import { activateOvertimeLedger, calculateOvertimeBalance } from '../../domain/services/overtime-balance-calculator';
import { WorkEntry } from '../../shared/models';

const LS_OVERTIME    = 'overtime_value';
const LS_LAST_UPDATE = 'overtime_last_update';

/**
 * Umstellungstag des Gast-Modus (#536, F10, `yyyy-MM-dd`): ab diesem lokalen Kalendertag rechnet der Gast mit dem Ledger.
 * Als Token, damit Tests ihn setzen können (der Bezugstag selbst kommt immer vom Aufrufer). Literal im Factory (Vite-SSR-Falle).
 */
export const GUEST_LEDGER_START = new InjectionToken<string>('GUEST_LEDGER_START', {
  providedIn: 'root',
  factory: () => '2027-01-01',
});

/** IANA-Zone des Geräts (für die Umstellung im Backend und im Gast-Modus). */
export function deviceTimeZone(): string {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || 'Europe/Berlin';
  } catch {
    return 'Europe/Berlin';
  }
}

@Injectable({ providedIn: 'root' })
export class OvertimeService {
  private readonly auth        = inject(AuthService);
  private readonly api         = inject(ApiClient);
  private readonly workProfile = inject(WorkProfileService);
  /** Nur lazy (Gast-Ledger): `WorkEntryService` braucht Firestore, die meisten Aufrufer nicht. */
  private readonly injector    = inject(Injector);
  private readonly guestStart  = inject(GUEST_LEDGER_START);

  /** Zuletzt gemeldeter Modus je `uid|profil` (#536). Ein umgestelltes Profil bleibt umgestellt (Plan 1.2). */
  private readonly _modes = new Map<string, OvertimeMode>();
  /** Offene Sperren für den Saldo-Abruf (R6: Datenübernahme nach der Anmeldung), siehe `holdBalance`. */
  private _holds = 0;
  private _released: Promise<void> = Promise.resolve();
  private _release: (() => void) | null = null;

  // ─── Saldo mit Modus (#536) ───────────────────────────────────────────────

  /**
   * Saldo zum Bezugstag `date` (lokaler Kalendertag `yyyy-MM-dd`) mit Modus. Eingeloggt `GET /api/overtime/balance` (stellt
   * ein berechtigtes Profil um, deshalb erst nach einer laufenden Datenübernahme, `holdBalance`); kennt die API den Endpunkt
   * nicht (404/405, älterer Stand), gilt der alte Weg (`GET /api/overtime`, Modus `legacy`). Gast: vor `GUEST_LEDGER_START`
   * der lokale Saldo (`legacy`), ab dann der lokale Ledger (Umstellung beim ersten Abruf, Plan 2.4/2.6).
   */
  async getBalance(date: string, profileId?: string): Promise<OvertimeBalance> {
    if (!this.auth.uid) return this._guestBalance(date);
    while (this._holds > 0) await this._released;
    const uid = this.auth.uid;
    if (!uid) return this._guestBalance(date);
    const apiProfile = this._apiProfile(profileId);
    let balance: OvertimeBalance;
    try {
      balance = await this.api.getOvertimeBalance(date, deviceTimeZone(), apiProfile);
    } catch (e) {
      if (!(e instanceof HttpErrorResponse) || (e.status !== 404 && e.status !== 405)) throw e;
      const [ms, lastUpdated] = await Promise.all([
        this.api.getOvertimeMs(apiProfile),
        this.api.getOvertimeLastUpdate(apiProfile),
      ]);
      balance = legacyBalance(date, ms, lastUpdated);
    }
    this._modes.set(this._modeKey(uid, apiProfile), balance.mode);
    return balance;
  }

  /** Zuletzt bekannter Modus des Profils (ohne Abruf); `undefined` = in dieser Sitzung noch nicht geladen. */
  knownMode(profileId?: string): OvertimeMode | undefined {
    const uid = this.auth.uid;
    if (!uid) return readGuestLedger() ? 'ledger' : undefined;
    return this._modes.get(this._modeKey(uid, this._apiProfile(profileId)));
  }

  /** Modus des Profils: bekannt oder per Saldo-Abruf zum heutigen lokalen Kalendertag. */
  async getMode(profileId?: string): Promise<OvertimeMode> {
    const known = this.knownMode(profileId);
    if (known) return known;
    if (!this.auth.uid) return toDateKey(new Date()) >= this.guestStart ? 'ledger' : 'legacy';
    return (await this.getBalance(toDateKey(new Date()), profileId)).mode;
  }

  /**
   * Hält `getBalance` (eingeloggt) an, bis die zurückgegebene Freigabe aufgerufen ist (R6): nach einer Anmeldung darf der
   * Saldo erst nach der Datenübernahme abgerufen werden, sonst stellt das Backend um, bevor der Gast-Saldo per altem `PUT`
   * im Startwert steckt. Mehrfach aufrufbar; jede Freigabe wirkt einmal.
   */
  holdBalance(): () => void {
    if (this._holds === 0) this._released = new Promise<void>(r => { this._release = r; });
    this._holds++;
    let done = false;
    return () => {
      if (done) return;
      done = true;
      this._holds--;
      if (this._holds === 0) {
        this._release?.();
        this._release = null;
      }
    };
  }

  // ─── Korrekturbuchungen (#536, W4) ────────────────────────────────────────

  /**
   * Korrekturen des Profils, absteigend nach Datum, dann Buchungszeit. Eingeloggt `GET /api/overtime/corrections`, Gast aus dem
   * Gast-Ledger. Fehler als `OvertimeCorrectionError` (`ledger_inactive`: Profil nicht umgestellt, der gemerkte Modus wird legacy).
   */
  async getCorrections(profileId?: string): Promise<OvertimeCorrectionEntry[]> {
    if (!this.auth.uid) {
      const doc = readGuestLedger();
      if (!doc) throw new OvertimeCorrectionError('ledger_inactive');
      return doc.corrections.map(guestCorrectionEntry).sort(byDateThenCreatedDesc);
    }
    return this._apiCorrection(profileId, p => this.api.getOvertimeCorrections(p));
  }

  /**
   * Korrektur buchen („Saldo anpassen“ mit `targetBalanceMs`, F8). Eingeloggt `POST /api/overtime/corrections`; der Modus wird
   * aus dem Saldo der Antwort gemerkt. Gast: Buchung im Gast-Ledger mit denselben Prüfungen und derselben Differenzregel wie
   * das Backend (Saldo am Ende von `date`, kaufmännisch auf Minuten). `correction` `null` = Differenz 0, nichts gebucht.
   */
  async addCorrection(req: OvertimeCorrectionRequest, profileId?: string): Promise<OvertimeCorrectionResult> {
    if (!this.auth.uid) return this._guestAddCorrection(req);
    const uid = this.auth.uid;
    const result = await this._apiCorrection(profileId, p => this.api.addOvertimeCorrection(req, p));
    this._modes.set(this._modeKey(uid, this._apiProfile(profileId)), result.balance.mode);
    return result;
  }

  /** Korrektur löschen. Eingeloggt `DELETE /api/overtime/corrections/{id}`, Gast lokal; unbekannte ID = `not_found`. */
  async deleteCorrection(id: string, profileId?: string): Promise<void> {
    if (!this.auth.uid) {
      const doc = readGuestLedger();
      if (!doc) throw new OvertimeCorrectionError('ledger_inactive');
      if (!doc.corrections.some(c => c.id === id)) throw new OvertimeCorrectionError('not_found');
      writeGuestLedger({ ...doc, corrections: doc.corrections.filter(c => c.id !== id) });
      return;
    }
    await this._apiCorrection(profileId, p => this.api.deleteOvertimeCorrection(id, p));
  }

  private async _apiCorrection<T>(profileId: string | undefined, call: (apiProfile?: string) => Promise<T>): Promise<T> {
    const uid = this.auth.uid!;
    const apiProfile = this._apiProfile(profileId);
    try {
      return await call(apiProfile);
    } catch (e) {
      const err = toCorrectionError(e);
      if (err.code === 'ledger_inactive') this._modes.set(this._modeKey(uid, apiProfile), 'legacy');
      throw err;
    }
  }

  /** Gast-Buchung, Prüfreihenfolge wie Backend (`OvertimeCorrectionRequest`, dann `AddCorrectionAsync`). */
  private _guestAddCorrection(req: OvertimeCorrectionRequest): OvertimeCorrectionResult {
    const doc = readGuestLedger();
    if (!doc) throw new OvertimeCorrectionError('ledger_inactive');
    if (!isCalendarDay(req.date)) throw new OvertimeCorrectionError('invalid_date', 'date');
    const hasAmount = req.amountMs !== undefined && req.amountMs !== null;
    const hasTarget = req.targetBalanceMs !== undefined && req.targetBalanceMs !== null;
    if (hasAmount === hasTarget) throw new OvertimeCorrectionError('invalid_amount', null);
    if (hasAmount && (!isValidCorrectionMs(req.amountMs!) || req.amountMs === 0)) {
      throw new OvertimeCorrectionError('invalid_amount', 'amountMs');
    }
    if (hasTarget && !isValidCorrectionMs(req.targetBalanceMs!)) {
      throw new OvertimeCorrectionError('invalid_amount', 'targetBalanceMs');
    }
    const note = normalizeCorrectionNote(req.note);
    if (note === false) throw new OvertimeCorrectionError('invalid_note', 'note');
    if (req.date < doc.startDate) throw new OvertimeCorrectionError('before_start', 'date');
    if (doc.corrections.length >= MAX_CORRECTIONS) throw new OvertimeCorrectionError('too_many_corrections', null);

    let amountMs = req.amountMs ?? 0;
    if (hasTarget) {
      const before = this._guestLedgerBalance(doc, req.date);
      amountMs = differenceToTarget(req.targetBalanceMs!, before.balanceMs);
      if (amountMs === 0) return { correction: null, balance: before };
      if (!isValidCorrectionMs(amountMs)) throw new OvertimeCorrectionError('invalid_amount', 'targetBalanceMs');
    }
    const stored = {
      id: newCorrectionId(),
      date: req.date,
      minutes: amountMs / 60_000,
      ...(note ? { note } : {}),
      createdAt: new Date().toISOString(),
    };
    const updated = { ...doc, corrections: [...doc.corrections, stored] };
    writeGuestLedger(updated);
    return { correction: guestCorrectionEntry(stored), balance: this._guestLedgerBalance(updated, req.date) };
  }

  // ─── Datenübernahme (DataSyncService) ─────────────────────────────────────

  /**
   * Gast-Saldo für die Übernahme nach der Anmeldung: mit Gast-Ledger der Saldo am Ende von `date` (lokale Einträge und
   * Einstellungen), sonst der gespeicherte Wert (`overtime_value`). Liest nur localStorage, auch eingeloggt.
   */
  localTransferMs(date: string): number {
    const doc = readGuestLedger();
    if (!doc) return this._localGetOvertime();
    return this._guestLedgerBalance(doc, date).balanceMs;
  }

  /** Entfernt den Gast-Saldo (Wert, Datum, Ledger) nach der Übernahme. */
  clearLocal(): void {
    localStorage.removeItem(LS_OVERTIME);
    localStorage.removeItem(LS_LAST_UPDATE);
    clearGuestLedger();
  }

  // ─── Alter Weg (Modus legacy) ─────────────────────────────────────────────

  /**
   * Alle drei Profil-Methoden nehmen optional eine Profil-ID (`'default'` oder ID, #380). Ohne Argument gilt das
   * aktive Profil zum Aufrufzeitpunkt. Anonym wird das Argument ignoriert (localStorage kennt nur das Standard-Profil).
   */
  async getOvertime(profileId?: string): Promise<number> {
    if (this.auth.uid) return this.api.getOvertimeMs(this._apiProfile(profileId));
    return this._localGetOvertime();
  }

  async getLastUpdateDate(profileId?: string): Promise<Date | null> {
    if (this.auth.uid) return this.api.getOvertimeLastUpdate(this._apiProfile(profileId));
    return this._localGetLastUpdate();
  }

  /**
   * `opts.keepLastUpdated` (#385, Backend ab #408): `lastUpdated` nicht anfassen (nachträgliches Beenden eines
   * Vortagseintrags). Nur eingeloggt relevant: lokal schreibt `saveOvertime` ohnehin nie `overtime_last_update`.
   * Nur im Modus `legacy` aufrufen (#536): ein umgestelltes Profil nimmt das Backend an, wendet es aber nicht an.
   */
  async saveOvertime(ms: number, profileId?: string, opts?: { keepLastUpdated?: boolean }): Promise<void> {
    if (this.auth.uid) {
      // Backend setzt lastUpdated automatisch beim Speichern (außer mit keepLastUpdated).
      // Auf Minuten gerundet wird im ApiClient — das Backend nimmt bereits int entgegen.
      const apiProfile = this._apiProfile(profileId);
      if (opts) await this.api.saveOvertimeMs(ms, apiProfile, opts);
      else      await this.api.saveOvertimeMs(ms, apiProfile);
    } else {
      localStorage.setItem(LS_OVERTIME, String(toStoredMinutes(ms)));
    }
  }

  async saveLastUpdateDate(date: Date): Promise<void> {
    if (this.auth.uid) {
      // No-op: lastUpdated wird vom Backend bereits in saveOvertime gesetzt (= jetzt).
      return;
    }
    localStorage.setItem(LS_LAST_UPDATE, date.toISOString());
  }

  private _apiProfile(profileId: string | undefined): string | undefined {
    return profileId === undefined ? this.workProfile.activeProfileIdForApi : profileIdForApi(profileId);
  }

  private _modeKey(uid: string, apiProfile: string | undefined): string {
    return `${uid}|${apiProfile ?? 'default'}`;
  }

  // ─── Gast (localStorage) ──────────────────────────────────────────────────

  private _guestBalance(date: string): OvertimeBalance {
    let doc = readGuestLedger();
    if (!doc && date < this.guestStart) {
      return legacyBalance(date, this._localGetOvertime(), this._localGetLastUpdate());
    }
    if (!doc) {
      doc = this._activateGuest(date);
      writeGuestLedger(doc);
    }
    return this._guestLedgerBalance(doc, date);
  }

  /** Umstellung des Gasts am Bezugstag `date` (Plan 2.4): Startwert aus `overtime_value`, Stichtag `date`. */
  private _activateGuest(date: string): GuestLedgerDoc {
    const raw = localStorage.getItem(LS_OVERTIME);
    const legacyMinutes = raw !== null && Number.isFinite(Number(raw)) ? Number(raw) : null;
    const legacyLastUpdated = this._localGetLastUpdate();
    const settings = readLocalSettings();
    const target = { weeklyTargetHours: settings.weeklyTargetHours, workdays: [...settings.workdays] };
    const activation = activateOvertimeLedger(
      this._localEntries(), legacyMinutes, legacyLastUpdated, date, deviceTimeZone(), target,
    );
    return {
      version: 1,
      startDate: activation.startDate,
      startMinutes: activation.startMinutes,
      activatedAt: new Date().toISOString(),
      legacyMinutes,
      legacyLastUpdated: legacyLastUpdated?.toISOString() ?? null,
      startAdjustmentMinutes: activation.startAdjustmentMinutes,
      corrections: [],
      targetHistory: [{ from: activation.startDate, ...target }],
    };
  }

  private _guestLedgerBalance(doc: GuestLedgerDoc, date: string): OvertimeBalance {
    const settings = readLocalSettings();
    const result = calculateOvertimeBalance(
      this._localEntries(), guestLedgerInput(doc), date,
      { weeklyTargetHours: settings.weeklyTargetHours, workdays: settings.workdays },
    );
    return {
      mode: 'ledger',
      date,
      balanceMs: result.balanceMs,
      referenceDayMs: result.referenceDayMs,
      startDate: result.startDate,
      startBalanceMs: result.startBalanceMs,
      correctionsMs: result.correctionsMs,
      openEntryDates: result.openEntryDates,
      months: result.months,
      lastUpdated: null,
    };
  }

  private _localEntries(): WorkEntry[] {
    return this.injector.get(WorkEntryService).getAllLocalEntries();
  }

  private _localGetOvertime(): number {
    const raw = localStorage.getItem(LS_OVERTIME);
    return raw ? Number(raw) * 60 * 1000 : 0;
  }

  private _localGetLastUpdate(): Date | null {
    const raw = localStorage.getItem(LS_LAST_UPDATE);
    return raw ? new Date(raw) : null;
  }
}

/** Gültiger Kalendertag `yyyy-MM-dd` (2000–2100, mit Round-Trip wie `DateOnly.TryParseExact` im Backend). */
function isCalendarDay(s: string): boolean {
  if (typeof s !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
  const [y, m, d] = s.split('-').map(Number);
  if (y < 2000 || y > 2100) return false;
  const dt = new Date(Date.UTC(y, m - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d;
}

/** ID wie das Backend (`Guid` ohne Bindestriche, 32 Hex-Zeichen). */
function newCorrectionId(): string {
  const c = globalThis.crypto;
  if (c?.randomUUID) return c.randomUUID().replace(/-/g, '');
  const bytes = new Uint8Array(16);
  c.getRandomValues(bytes);
  return Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
}

function guestCorrectionEntry(c: GuestLedgerCorrection): OvertimeCorrectionEntry {
  return {
    id: c.id,
    date: c.date,
    amountMs: c.minutes * 60_000,
    note: c.note?.trim() ? c.note : null,
    createdAt: c.createdAt ? new Date(c.createdAt) : null,
  };
}

/** Absteigend nach `date`, dann `createdAt` (wie `GET /api/overtime/corrections`). */
function byDateThenCreatedDesc(a: OvertimeCorrectionEntry, b: OvertimeCorrectionEntry): number {
  if (a.date !== b.date) return a.date < b.date ? 1 : -1;
  return (b.createdAt?.getTime() ?? 0) - (a.createdAt?.getTime() ?? 0);
}

/** Antwort im Modus `legacy` aus gespeichertem Saldo und `lastUpdated` (wie das Backend ohne Umstellung). */
export function legacyBalance(date: string, balanceMs: number, lastUpdated: Date | null): OvertimeBalance {
  return {
    mode: 'legacy',
    date,
    balanceMs,
    referenceDayMs: 0,
    startDate: null,
    startBalanceMs: null,
    correctionsMs: 0,
    openEntryDates: [],
    months: [],
    lastUpdated,
  };
}

import { OvertimeLedger, TargetPeriod, TargetSettings } from '../../domain/models/overtime-balance.models';
import { applyTargetChange } from '../../domain/services/overtime-ledger-rules';

/**
 * Gast-Ablage des Saldo-Ledgers (#536, Plan 2.6): `localStorage['overtime_ledger']`, nur Standard-Profil, Format angelehnt
 * an `overtime/ledger` des Backends (Minuten statt ms). Existiert der Schlüssel, ist der Gast umgestellt. Bleibt wie die
 * anderen Gast-Schlüssel bei Kontolöschung stehen; `DataSyncService` löscht ihn nach der Übernahme.
 */
export const LS_OVERTIME_LEDGER = 'overtime_ledger';

/** Fester Umstellungstag des Gast-Modus (F10): ab diesem lokalen Kalendertag rechnet der Gast mit dem Ledger. */
export const GUEST_LEDGER_START_DATE = '2027-01-01';

export interface GuestLedgerCorrection {
  id: string;
  /** `yyyy-MM-dd` */
  date: string;
  minutes: number;
  note?: string;
  /** ISO-Zeitpunkt */
  createdAt: string;
}

export interface GuestLedgerDoc {
  version: 1;
  /** Stichtag `yyyy-MM-dd` */
  startDate: string;
  startMinutes: number;
  /** ISO-Zeitpunkt der Umstellung */
  activatedAt: string;
  /** Alter Saldo (`overtime_value`) bei der Umstellung, `null` = keiner gespeichert (Nachweis). */
  legacyMinutes: number | null;
  legacyLastUpdated: string | null;
  startAdjustmentMinutes: number;
  corrections: GuestLedgerCorrection[];
  targetHistory: TargetPeriod[];
}

export function readGuestLedger(): GuestLedgerDoc | null {
  const raw = localStorage.getItem(LS_OVERTIME_LEDGER);
  if (!raw) return null;
  try {
    const doc = JSON.parse(raw) as Partial<GuestLedgerDoc>;
    if (typeof doc.startDate !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(doc.startDate)) return null;
    if (typeof doc.startMinutes !== 'number' || !Number.isFinite(doc.startMinutes)) return null;
    return {
      version: 1,
      startDate: doc.startDate,
      startMinutes: doc.startMinutes,
      activatedAt: doc.activatedAt ?? '',
      legacyMinutes: doc.legacyMinutes ?? null,
      legacyLastUpdated: doc.legacyLastUpdated ?? null,
      startAdjustmentMinutes: doc.startAdjustmentMinutes ?? 0,
      corrections: Array.isArray(doc.corrections) ? doc.corrections : [],
      targetHistory: Array.isArray(doc.targetHistory) ? doc.targetHistory : [],
    };
  } catch {
    return null;
  }
}

export function writeGuestLedger(doc: GuestLedgerDoc): void {
  localStorage.setItem(LS_OVERTIME_LEDGER, JSON.stringify(doc));
}

export function clearGuestLedger(): void {
  localStorage.removeItem(LS_OVERTIME_LEDGER);
}

/** Eingabe für `calculateOvertimeBalance` (Beträge in ms). */
export function guestLedgerInput(doc: GuestLedgerDoc): OvertimeLedger {
  return {
    startDate: doc.startDate,
    startBalanceMs: doc.startMinutes * 60_000,
    corrections: doc.corrections.map(c => ({ id: c.id, date: c.date, amountMs: c.minutes * 60_000, note: c.note })),
    targetHistory: doc.targetHistory,
  };
}

/**
 * Soll-Historie des Gasts (Plan 1.5): ändert der Gast Wochenstunden oder Arbeitstage, gelten sie ab `from` (heutiger lokaler
 * Kalendertag). Ohne Gast-Ledger (noch nicht umgestellt) ein No-op.
 */
export function recordGuestTargetChange(settings: TargetSettings, from: string): void {
  const doc = readGuestLedger();
  if (!doc) return;
  const targetHistory = applyTargetChange(doc.targetHistory, doc.startDate, from, settings);
  writeGuestLedger({ ...doc, targetHistory });
}

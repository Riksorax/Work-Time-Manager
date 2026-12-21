import { legacyBalance } from '../../core/services/overtime';
import { OvertimeBalance, OvertimeCorrectionEntry, OvertimeMode } from '../../domain/models/overtime-balance.models';

/** Alter Weg eines OvertimeService-Fakes (Saldo + `lastUpdated` je Profil); `unknown`, damit auch `vi.fn()`-Mocks passen. */
export interface LegacyOvertimeSource {
  getOvertime: unknown;
  getLastUpdateDate: unknown;
}

type Read<T> = (pid?: string) => Promise<T>;

export interface BalanceFakeMethods {
  getBalance(date: string, pid?: string): Promise<OvertimeBalance>;
  getMode(pid?: string): Promise<OvertimeMode>;
  knownMode(pid?: string): OvertimeMode | undefined;
}

/**
 * Ergänzt einen OvertimeService-Fake um den Saldo-Abruf (#536) im Modus `legacy`, abgeleitet aus `getOvertime` und
 * `getLastUpdateDate` (in dieser Reihenfolge, späte Bindung: geänderte Mocks wirken). So prüfen die bestehenden
 * Dashboard-Tests den alten Weg unverändert. Ohne `vi` (wird von `tsconfig.app.json` mitkompiliert).
 */
export function withLegacyBalance<T extends LegacyOvertimeSource>(svc: T): T & BalanceFakeMethods {
  return Object.assign(svc, {
    getBalance: async (date: string, pid?: string) =>
      legacyBalance(
        date, await (svc.getOvertime as Read<number>)(pid), await (svc.getLastUpdateDate as Read<Date | null>)(pid),
      ),
    getMode: async (): Promise<OvertimeMode> => 'legacy',
    knownMode: (): OvertimeMode | undefined => undefined,
  });
}

/** Antwort im Modus `ledger` für Tests (Felder außer Saldo und Tagesanteil leer). */
export function ledgerBalance(date: string, balanceMs: number, referenceDayMs = 0): OvertimeBalance {
  return {
    mode: 'ledger', date, balanceMs, referenceDayMs, startDate: date, startBalanceMs: balanceMs,
    correctionsMs: 0, openEntryDates: [], months: [], lastUpdated: null,
  };
}

/** Korrekturbuchung für Tests (#536, W4); Notiz und Buchungszeit optional. */
export function correctionEntry(
  id: string, date: string, amountMs: number, note: string | null = null, createdAt: Date | null = null,
): OvertimeCorrectionEntry {
  return { id, date, amountMs, note, createdAt };
}

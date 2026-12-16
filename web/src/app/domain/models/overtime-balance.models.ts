/**
 * Gleitzeit-Saldo (#536), 1:1 zu den Records des Backend-`OvertimeBalanceCalculator`
 * (`server/src/WorkTimeManager.Api/Domain/OvertimeBalanceCalculator.cs`). Kalendertage sind `yyyy-MM-dd`-Strings
 * (zonenunabhängig, wie `DateOnly`), Beträge in ms.
 */

/** Einstellungen, die das Soll bestimmen (Teilmenge von `UserSettings`). */
export interface TargetSettings {
  weeklyTargetHours: number;
  /** ISO-Wochentage (1 = Mo … 7 = So). */
  workdays: number[];
}

/** Korrekturbuchung (Entscheidung 2). Betrag in ms, darf negativ sein. */
export interface OvertimeCorrection {
  id: string;
  /** `yyyy-MM-dd` */
  date: string;
  amountMs: number;
  note?: string;
}

/** Eintrag der Soll-Historie: gilt ab `from` (`yyyy-MM-dd`) bis zum nächsten Eintrag. */
export interface TargetPeriod extends TargetSettings {
  from: string;
}

/** Eingaben des Saldos: Stichtag, Startwert, Korrekturen, Soll-Historie (fachliche Felder von `overtime/ledger`). */
export interface OvertimeLedger {
  /** Stichtag `yyyy-MM-dd` */
  startDate: string;
  startBalanceMs: number;
  corrections: OvertimeCorrection[];
  targetHistory: TargetPeriod[];
}

/** Saldo-Verlauf eines Kalendermonats (`yyyy-MM`); `endBalanceMs` = Stand am Monatsende bzw. am Bezugstag. */
export interface OvertimeBalanceMonth {
  month: string;
  overtimeMs: number;
  correctionsMs: number;
  endBalanceMs: number;
}

/** Ergebnis von `calculateOvertimeBalance` (Backend `OvertimeBalanceResult`). */
export interface OvertimeBalanceResult {
  /** Bezugstag `yyyy-MM-dd` */
  date: string;
  balanceMs: number;
  referenceDayMs: number;
  startDate: string;
  startBalanceMs: number;
  correctionsMs: number;
  /** Tage (`yyyy-MM-dd`, aufsteigend) mit einem Arbeitseintrag mit Start ohne Ende. */
  openEntryDates: string[];
  months: OvertimeBalanceMonth[];
  /** Spätestes `workEnd` der gezählten Arbeitseinträge, sonst `null`. */
  lastCountedWorkEnd: Date | null;
}

/** Startwert bei der Umstellung (Plan 2.4). `startAdjustmentMinutes` = `startMinutes − legacyMinutes`. */
export interface OvertimeActivation {
  startDate: string;
  startMinutes: number;
  startAdjustmentMinutes: number;
  /** Der alte Saldo enthielt den Umstellungstag schon. */
  referenceDayIncluded: boolean;
}

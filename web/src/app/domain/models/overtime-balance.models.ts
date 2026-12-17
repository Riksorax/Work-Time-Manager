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

/** Modus des Saldos (#536, Plan 0.1): `legacy` = Clients schreiben den Saldo wie bisher, `ledger` = das Backend rechnet. */
export type OvertimeMode = 'legacy' | 'ledger';

/**
 * Antwort von `GET /api/overtime/balance` (Backend `OvertimeBalanceDto`) bzw. der Gast-Rechnung. Kalendertage `yyyy-MM-dd`,
 * Beträge in ms. Im Modus `legacy` ist `balanceMs` der gespeicherte Saldo, `referenceDayMs` 0 und `lastUpdated` der
 * gespeicherte Zeitpunkt; im Modus `ledger` ist `balanceMs` der Saldo am Ende von `date`, `referenceDayMs` dessen Tagesanteil
 * (Basis fürs Live-Rechnen: `balanceMs − referenceDayMs`) und `lastUpdated` `null`.
 */
export interface OvertimeBalance {
  mode: OvertimeMode;
  /** Bezugstag `yyyy-MM-dd` (Echo der Anfrage). */
  date: string;
  balanceMs: number;
  referenceDayMs: number;
  /** Nur ledger: Stichtag. */
  startDate: string | null;
  /** Nur ledger: Startwert. */
  startBalanceMs: number | null;
  correctionsMs: number;
  openEntryDates: string[];
  months: OvertimeBalanceMonth[];
  /** Nur legacy: `lastUpdated` aus `overtime/balance`. */
  lastUpdated: Date | null;
}

/**
 * Korrekturbuchung aus `GET/POST /api/overtime/corrections` (#536, W4; Backend `OvertimeCorrectionDto`) bzw. aus dem
 * Gast-Ledger. `date` Kalendertag `yyyy-MM-dd`, Betrag in ms (ganze Minuten, darf negativ sein), `note` `null` = ohne Notiz.
 */
export interface OvertimeCorrectionEntry {
  id: string;
  date: string;
  amountMs: number;
  note: string | null;
  createdAt: Date | null;
}

/** Body von `POST /api/overtime/corrections`: genau eins von `amountMs` und `targetBalanceMs`. */
export interface OvertimeCorrectionRequest {
  /** Lokaler Kalendertag des Clients `yyyy-MM-dd` („heute“, F8). */
  date: string;
  amountMs?: number;
  targetBalanceMs?: number;
  note?: string | null;
}

/** Antwort von `POST /api/overtime/corrections`: `correction` `null` = Differenz 0, nichts gebucht. */
export interface OvertimeCorrectionResult {
  correction: OvertimeCorrectionEntry | null;
  balance: OvertimeBalance;
}

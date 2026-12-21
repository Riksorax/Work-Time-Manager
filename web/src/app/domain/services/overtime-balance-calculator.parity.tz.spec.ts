import { activateOvertimeLedger, calculateOvertimeBalance } from './overtime-balance-calculator';
import { OvertimeLedger } from '../models/overtime-balance.models';
import { WorkEntry } from '../../shared/models/index';
import { EntryDtoFixture, mapWorkEntryDtos } from '../../shared/testing/mapped-entries';
import parityFile from '../../../../../testdata/report-parity/cases.json';

/**
 * Gemeinsame Saldo-Testfälle (#536, Teil W2): dieselbe Datei prüft das Backend (`ReportParityTests.cs`,
 * `OvertimeBalanceCalculator`). Geprüft werden alle Fälle aus `cases` mit `ledger` (`expected.balance`), alle `balanceCases`
 * und alle `activation`-Fälle; die erwarteten Werte stammen aus dem Backend (`testdata/report-parity/README.md`).
 *
 * Zonen-Regressionstest (`*.tz.spec.ts`, läuft in CI auch unter Los Angeles und Auckland): Die Einträge laufen durch den
 * echten Mapper (`ApiClient.fromDto`), der Kalendertag kommt also über die echte Lesegrenze. Die Zeitpunkte werden danach
 * sekundengenau aus dem DTO übernommen: Der Mapper schneidet sie auf volle Minuten ab (die App erfasst minutengenau), der
 * Fall `activation-sekunden-gerundet` prüft aber die Minutenrundung des Backends mit einem Ende auf :30 s. Einträge werden
 * nie nach `id` zusammengefasst (`saldo-zwei-abwesenheiten-am-selben-tag` hat zwei Einträge mit derselben `id`).
 */

interface LedgerJson {
  startDate: string;
  startMinutes: number;
  corrections?: { id: string; date: string; minutes: number; note?: string | null }[];
  targetHistory?: { from: string; weeklyTargetHours: number; workdays: number[] }[];
}

interface BalanceJson {
  date: string;
  balanceMs: number;
  referenceDayMs: number;
  startDate: string;
  startBalanceMs: number;
  correctionsMs: number;
  openEntryDates: string[];
  months: { month: string; overtimeMs: number; correctionsMs: number; endBalanceMs: number }[];
}

interface BalanceCase {
  name: string;
  settings: { weeklyTargetHours: number; workdays: number[] };
  referenceDate: string;
  entries: EntryDtoFixture[];
  ledger?: LedgerJson;
  expected: { balance?: BalanceJson };
}

interface ActivationCase {
  name: string;
  settings: { weeklyTargetHours: number; workdays: number[] };
  activationDate: string;
  tz: string;
  legacyMinutes: number | null;
  legacyLastUpdated: string | null;
  entries: EntryDtoFixture[];
  expected: {
    startDate: string;
    startMinutes: number;
    startAdjustmentMinutes: number;
    referenceDayIncluded: boolean;
    balanceMs: number;
  };
}

const file = parityFile as unknown as { cases: BalanceCase[]; balanceCases?: BalanceCase[]; activation?: ActivationCase[] };
const reportCasesWithLedger = file.cases.filter(c => c.ledger !== undefined);
const balanceCases = file.balanceCases ?? [];
const activationCases = file.activation ?? [];

function exact(iso: string | null | undefined): Date | undefined {
  return iso ? new Date(iso) : undefined;
}

/** Einträge über den echten Mapper (Kalendertag), Zeitpunkte sekundengenau aus dem DTO (siehe Dateikommentar). */
async function entriesOf(dtos: EntryDtoFixture[]): Promise<WorkEntry[]> {
  const mapped = await mapWorkEntryDtos(dtos);
  expect(mapped.length).toBe(dtos.length);
  return mapped.map((e, i) => ({
    ...e,
    workStart: exact(dtos[i].workStart),
    workEnd: exact(dtos[i].workEnd),
    breaks: e.breaks.map((b, j) => ({ ...b, start: new Date(dtos[i].breaks![j].start), end: exact(dtos[i].breaks![j].end) })),
  }));
}

function ledgerOf(l: LedgerJson): OvertimeLedger {
  return {
    startDate: l.startDate,
    startBalanceMs: l.startMinutes * 60_000,
    corrections: (l.corrections ?? []).map(c => ({ id: c.id, date: c.date, amountMs: c.minutes * 60_000, note: c.note ?? undefined })),
    targetHistory: (l.targetHistory ?? []).map(t => ({ from: t.from, weeklyTargetHours: t.weeklyTargetHours, workdays: [...t.workdays] })),
  };
}

async function balanceOf(c: BalanceCase): Promise<BalanceJson> {
  const r = calculateOvertimeBalance(await entriesOf(c.entries), ledgerOf(c.ledger!), c.referenceDate, c.settings);
  return {
    date: r.date,
    balanceMs: r.balanceMs,
    referenceDayMs: r.referenceDayMs,
    startDate: r.startDate,
    startBalanceMs: r.startBalanceMs,
    correctionsMs: r.correctionsMs,
    openEntryDates: r.openEntryDates,
    months: r.months,
  };
}

describe('Saldo-Parität Web ↔ Backend (#536, testdata/report-parity)', () => {
  it('lädt die gemeinsamen Saldo-Fälle', () => {
    expect(reportCasesWithLedger.length).toBeGreaterThanOrEqual(5);
    expect(balanceCases.length).toBeGreaterThanOrEqual(10);
    expect(activationCases.length).toBeGreaterThanOrEqual(5);
    for (const c of [...reportCasesWithLedger, ...balanceCases]) expect(c.expected.balance, c.name).toBeDefined();
  });

  describe('cases mit ledger', () => {
    for (const c of reportCasesWithLedger) {
      it(c.name, async () => {
        expect(await balanceOf(c)).toEqual(c.expected.balance);
      });
    }
  });

  describe('balanceCases', () => {
    for (const c of balanceCases) {
      it(c.name, async () => {
        expect(await balanceOf(c)).toEqual(c.expected.balance);
      });
    }
  });

  describe('activation', () => {
    for (const c of activationCases) {
      it(c.name, async () => {
        const entries = await entriesOf(c.entries);
        const a = activateOvertimeLedger(
          entries,
          c.legacyMinutes,
          c.legacyLastUpdated ? new Date(c.legacyLastUpdated) : null,
          c.activationDate,
          c.tz,
          c.settings,
        );
        // Saldo am Umstellungstag mit diesem Startwert (ohne Korrekturen und Soll-Historie), wie der Backend-Test.
        const balance = calculateOvertimeBalance(
          entries,
          { startDate: a.startDate, startBalanceMs: a.startMinutes * 60_000, corrections: [], targetHistory: [] },
          c.activationDate,
          c.settings,
        );
        expect({ ...a, balanceMs: balance.balanceMs }).toEqual(c.expected);
        if (a.referenceDayIncluded) {
          const legacyMs = (c.legacyMinutes ?? 0) * 60_000;
          expect(Math.abs(balance.balanceMs - legacyMs)).toBeLessThanOrEqual(30_000);
        }
      });
    }
  });
});

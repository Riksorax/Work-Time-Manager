import { HttpErrorResponse } from '@angular/common/http';

/**
 * Fehlercodes der Korrekturbuchungen (#536, W4): die `code`-Werte der Problem-Details aus dem Backend
 * (`server/CLAUDE.md`, „Korrekturbuchungen“) plus `network` (keine Verbindung, Status 0) und `unknown` (alles andere).
 */
export type OvertimeCorrectionErrorCode =
  | 'invalid_json' | 'unknown_field' | 'invalid_date' | 'invalid_amount' | 'invalid_note' | 'before_start'
  | 'too_many_corrections' | 'not_found' | 'ledger_inactive' | 'concurrent_update' | 'network' | 'unknown';

const KNOWN_CODES: readonly string[] = [
  'invalid_json', 'unknown_field', 'invalid_date', 'invalid_amount', 'invalid_note', 'before_start',
  'too_many_corrections', 'not_found', 'ledger_inactive', 'concurrent_update',
];

/** Fehler einer Korrekturbuchung mit `code` und betroffenem Feld (`date`, `amountMs`, `targetBalanceMs`, `note` oder `null`). */
export class OvertimeCorrectionError extends Error {
  constructor(
    readonly code: OvertimeCorrectionErrorCode,
    readonly field: string | null = null,
    options?: { cause?: unknown },
  ) {
    super(`overtime correction: ${code}`, options);
    this.name = 'OvertimeCorrectionError';
  }
}

/** Wandelt einen beliebigen Fehler (meist `HttpErrorResponse` mit Problem-Details) in einen `OvertimeCorrectionError`. */
export function toCorrectionError(e: unknown): OvertimeCorrectionError {
  if (e instanceof OvertimeCorrectionError) return e;
  if (e instanceof HttpErrorResponse) {
    if (e.status === 0) return new OvertimeCorrectionError('network', null, { cause: e });
    const body = e.error as { code?: unknown; field?: unknown } | null;
    const code = body && typeof body === 'object' && typeof body.code === 'string' ? body.code : null;
    if (code && KNOWN_CODES.includes(code)) {
      const field = typeof body?.field === 'string' ? body.field : null;
      return new OvertimeCorrectionError(code as OvertimeCorrectionErrorCode, field, { cause: e });
    }
  }
  return new OvertimeCorrectionError('unknown', null, { cause: e });
}

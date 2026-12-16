import { Injectable, signal } from '@angular/core';

/**
 * Zähler für geänderte Einträge der Berichtsseite (#536, W3). `ReportsService` erhöht ihn, wenn der Einträge-Snapshot des
 * angezeigten Monats sich inhaltlich ändert (Bearbeiten, Löschen, Schnelleintrag/Batch, ein anderes Gerät). Die API-Berichte
 * und der Trend laden daraufhin neu: Saldo (`totalOvertimeMs`, Prognose) und Summen rechnet das Backend aus den Einträgen.
 * Eigener Dienst ohne Abhängigkeiten, damit `TrendViewService` ihn ohne `ReportsService` nutzen kann.
 */
@Injectable({ providedIn: 'root' })
export class EntriesRevisionService {
  private readonly _revision = signal(0);
  readonly revision = this._revision.asReadonly();

  bump(): void {
    this._revision.update(n => n + 1);
  }
}

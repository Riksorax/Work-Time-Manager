import { ChangeDetectionStrategy, Component, inject, input, output } from '@angular/core';
import { MAT_DIALOG_DATA, MatDialogModule, MatDialogRef } from '@angular/material/dialog';
import { MatButtonModule } from '@angular/material/button';
import { MatIconModule } from '@angular/material/icon';
import { MatProgressSpinnerModule } from '@angular/material/progress-spinner';
import { TranslatePipe } from '@ngx-translate/core';
import { OvertimeCorrectionEntry } from '../../../../domain/models/overtime-balance.models';

export type CorrectionsStatus = 'idle' | 'loading' | 'error' | 'data';

/** Betrag einer Korrektur mit Vorzeichen als `h:mm` (`+1:30`, `−0:45`, `0:00`; Minus als U+2212). */
export function formatCorrectionAmount(ms: number): string {
  const abs = Math.round(Math.abs(ms) / 60_000);
  const text = `${Math.floor(abs / 60)}:${String(abs % 60).padStart(2, '0')}`;
  if (abs === 0) return text;
  return (ms < 0 ? '\u2212' : '+') + text;
}

/** Kalendertag `yyyy-MM-dd` als Datum in der App-Sprache (zerlegt, nie über eine Zeitzone gelesen). */
export function formatCorrectionDate(day: string, locale: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day);
  if (!m) return day;
  const date = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  return new Intl.DateTimeFormat(locale, { day: '2-digit', month: '2-digit', year: 'numeric' }).format(date);
}

/**
 * Korrekturen des Gleitzeit-Saldos in den Einstellungen (#536, W4, F8): Datum, Betrag, Notiz, Löschen. Reine Darstellung;
 * Laden, Bestätigen und Löschen übernimmt die Einstellungsseite.
 */
@Component({
  selector: 'app-overtime-corrections-list',
  imports: [MatButtonModule, MatIconModule, MatProgressSpinnerModule, TranslatePipe],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <h4 class="corrections-title" id="corrections-title">{{ 'settings.corrections.listTitle' | translate }}</h4>
    @switch (status()) {
      @case ('loading') {
        <div class="corrections-state">
          <mat-spinner diameter="20" aria-hidden="true" />
          <span>{{ 'settings.corrections.listLoading' | translate }}</span>
        </div>
      }
      @case ('error') {
        <div class="corrections-state" role="alert">
          <span>{{ 'settings.corrections.listError' | translate }}</span>
          <button mat-button type="button" class="retry-btn" (click)="retry.emit()">
            {{ 'settings.corrections.retry' | translate }}
          </button>
        </div>
      }
      @case ('data') {
        @if (corrections().length === 0) {
          <p class="corrections-empty">{{ 'settings.corrections.listEmpty' | translate }}</p>
        } @else {
          <ul class="corrections-list" aria-labelledby="corrections-title">
            @for (c of corrections(); track c.id) {
              <li class="correction">
                <div class="correction-main">
                  <span class="correction-date">{{ dateLabel(c) }}</span>
                  <span class="correction-amount" [class.negative]="c.amountMs < 0">{{ amountLabel(c) }} h</span>
                  @if (c.note) {
                    <span class="correction-note">{{ c.note }}</span>
                  }
                </div>
                <button mat-icon-button type="button"
                        [attr.aria-label]="'settings.corrections.deleteAria' | translate: { date: dateLabel(c), amount: amountLabel(c) }"
                        (click)="deleteRequested.emit(c)">
                  <mat-icon aria-hidden="true">delete_outline</mat-icon>
                </button>
              </li>
            }
          </ul>
        }
      }
    }
  `,
  styles: [`
    :host { display: block; margin-top: 4px; }
    .corrections-title { margin: 0 0 4px; font: var(--mat-sys-title-small); }
    .corrections-state { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; min-height: 40px;
      color: var(--mat-sys-on-surface-variant); font-size: 0.875rem; }
    .corrections-empty { margin: 4px 0 0; color: var(--mat-sys-on-surface-variant); font-size: 0.875rem; }
    .corrections-list { list-style: none; margin: 0; padding: 0; }
    .correction { display: flex; align-items: center; gap: 8px; padding: 6px 0;
      border-bottom: 1px solid var(--mat-sys-outline-variant); }
    .correction:last-child { border-bottom: none; }
    .correction-main { flex: 1; min-width: 0; display: flex; flex-wrap: wrap; column-gap: 12px; row-gap: 2px; align-items: baseline; }
    .correction-date { color: var(--mat-sys-on-surface-variant); font-size: 0.875rem; }
    .correction-amount { font-weight: 500; font-variant-numeric: tabular-nums; color: var(--color-overtime-positive); }
    .correction-amount.negative { color: var(--mat-sys-error); }
    .correction-note { flex-basis: 100%; overflow-wrap: anywhere; font-size: 0.875rem; }
  `],
})
export class OvertimeCorrectionsListComponent {
  readonly corrections = input<OvertimeCorrectionEntry[]>([]);
  readonly status = input<CorrectionsStatus>('idle');
  /** App-Sprache für das Datumsformat. */
  readonly locale = input('de');
  readonly deleteRequested = output<OvertimeCorrectionEntry>();
  readonly retry = output<void>();

  protected dateLabel(c: OvertimeCorrectionEntry): string {
    return formatCorrectionDate(c.date, this.locale());
  }

  protected amountLabel(c: OvertimeCorrectionEntry): string {
    return formatCorrectionAmount(c.amountMs);
  }
}

export interface ConfirmDeleteCorrectionData { date: string; amount: string; }

/** Bestätigung vor dem Löschen einer Korrektur (#536, W4). Ergebnis `true` = löschen. */
@Component({
  selector: 'app-confirm-delete-correction-dialog',
  imports: [MatDialogModule, MatButtonModule, TranslatePipe],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <h2 mat-dialog-title>{{ 'settings.corrections.deleteTitle' | translate }}</h2>
    <mat-dialog-content>
      <p>{{ 'settings.corrections.deleteText' | translate: data }}</p>
    </mat-dialog-content>
    <mat-dialog-actions align="end">
      <button mat-button type="button" mat-dialog-close>{{ 'common.cancel' | translate }}</button>
      <button mat-flat-button type="button" class="confirm-btn"
              [style.background-color]="'var(--mat-sys-error)'"
              [style.color]="'var(--mat-sys-on-error)'"
              (click)="confirm()">
        {{ 'settings.corrections.deleteConfirm' | translate }}
      </button>
    </mat-dialog-actions>
  `,
})
export class ConfirmDeleteCorrectionDialogComponent {
  protected readonly data = inject<ConfirmDeleteCorrectionData>(MAT_DIALOG_DATA);
  private readonly dialogRef = inject(MatDialogRef<ConfirmDeleteCorrectionDialogComponent>);
  confirm(): void { this.dialogRef.close(true); }
}

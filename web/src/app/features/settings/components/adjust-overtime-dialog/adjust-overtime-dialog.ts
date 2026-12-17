import { ChangeDetectionStrategy, Component, inject, signal } from '@angular/core';
import { ReactiveFormsModule, FormBuilder, Validators } from '@angular/forms';
import { MAT_DIALOG_DATA, MatDialogModule, MatDialogRef } from '@angular/material/dialog';
import { MatButtonModule } from '@angular/material/button';
import { MatFormFieldModule } from '@angular/material/form-field';
import { MatInputModule } from '@angular/material/input';
import { MatIconModule } from '@angular/material/icon';
import { MatProgressSpinnerModule } from '@angular/material/progress-spinner';
import { MatSnackBar } from '@angular/material/snack-bar';
import { TranslatePipe, TranslateService } from '@ngx-translate/core';
import { OvertimeService } from '../../../../core/services/overtime';
import { toCorrectionError } from '../../../../core/services/overtime-correction-error';
import { OvertimeCorrectionResult } from '../../../../domain/models/overtime-balance.models';
import {
  MAX_CORRECTION_MINUTES,
  MAX_CORRECTION_NOTE_LENGTH,
} from '../../../../domain/services/overtime-ledger-rules';
import { toDateKey } from '../../../../shared/utils/german-holidays.util';

/**
 * `mode` `'ledger'` (#536, W4): der Dialog bucht selbst eine Korrektur (`targetBalanceMs`, Datum heute, optionale Notiz) im
 * Profil `profileId` und bleibt bei Fehlern offen. Ohne `mode` (legacy) liefert er wie bisher nur den eingegebenen Wert.
 */
export interface AdjustOvertimeDialogData {
  currentOvertimeMs: number;
  mode?: 'legacy' | 'ledger';
  /** Nur ledger: Profil, in das gebucht wird (`'default'` oder ID). */
  profileId?: string;
}
export type AdjustOvertimeDialogResult =
  | { overtimeMs: number }
  | 'reset'
  /** Ledger: gebucht (oder Differenz 0, `correction` `null`); `balance` ist der neue Saldo zum heutigen Tag. */
  | { ledger: OvertimeCorrectionResult }
  /** Ledger: das Profil ist nicht (mehr) umgestellt, der Aufrufer lädt den Saldo neu. */
  | 'ledgerInactive';

@Component({
  selector: 'app-adjust-overtime-dialog',
  imports: [
    ReactiveFormsModule,
    MatDialogModule, MatButtonModule,
    MatFormFieldModule, MatInputModule, MatIconModule, MatProgressSpinnerModule,
    TranslatePipe,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <h2 mat-dialog-title>
      {{ (isLedger ? 'settings.corrections.dialogTitle' : 'settings.adjustOvertimeDialogTitle') | translate }}
    </h2>
    <mat-dialog-content>
      <p class="hint-text">
        {{ (isLedger ? 'settings.corrections.dialogHint' : 'settings.adjustOvertimeHint') | translate }}
      </p>

      <!-- Vorzeichen-Auswahl -->
      <div class="sign-row" role="group" [attr.aria-label]="'settings.signGroupAria' | translate">
        <button mat-stroked-button type="button" class="sign-positive"
                [class.active]="!isNegative()"
                [attr.aria-pressed]="isLedger ? !isNegative() : null"
                (click)="setNegative(false)"
                [attr.aria-label]="'settings.overtimePositiveAria' | translate">
          <mat-icon>add</mat-icon> {{ 'settings.overtimePositiveButton' | translate }}
        </button>
        <button mat-stroked-button type="button" class="sign-negative"
                [class.active]="isNegative()"
                [attr.aria-pressed]="isLedger ? isNegative() : null"
                (click)="setNegative(true)"
                [attr.aria-label]="'settings.overtimeNegativeAria' | translate">
          <mat-icon>remove</mat-icon> {{ 'settings.overtimeNegativeButton' | translate }}
        </button>
      </div>

      <form [formGroup]="form" (ngSubmit)="submit()">
        <div class="time-fields">
        <mat-form-field appearance="outline" class="hours-field" subscriptSizing="dynamic">
          <mat-label>{{ 'settings.hoursLabel' | translate }}</mat-label>
          <input matInput type="number" formControlName="hours"
                 min="0" [attr.aria-label]="'settings.hoursLabel' | translate" />
          <mat-hint>{{ 'settings.hoursHintEmpty' | translate }}</mat-hint>
          @if (form.controls.hours.hasError('tooLarge') || form.controls.hours.hasError('invalidAmount')) {
            <mat-error>{{ 'settings.corrections.errorAmount' | translate }}</mat-error>
          }
        </mat-form-field>
        <mat-form-field appearance="outline">
          <mat-label>{{ 'settings.minutesLabel' | translate }}</mat-label>
          <input matInput type="number" formControlName="minutes"
                 min="0" max="59" [attr.aria-label]="'settings.minutesAria' | translate" />
        </mat-form-field>
        </div>

      @if (isLedger) {
        <mat-form-field appearance="outline" class="note-field" subscriptSizing="dynamic">
          <mat-label>{{ 'settings.corrections.noteLabel' | translate }}</mat-label>
          <textarea matInput formControlName="note" rows="2" [attr.maxlength]="maxNoteLength"></textarea>
          <mat-hint align="end">{{ form.controls.note.value?.length ?? 0 }} / {{ maxNoteLength }}</mat-hint>
          @if (form.controls.note.hasError('invalidNote') || form.controls.note.hasError('maxlength')) {
            <mat-error>{{ 'settings.corrections.errorNote' | translate }}</mat-error>
          }
        </mat-form-field>
        @if (formError(); as key) {
          <p class="form-error" role="alert">{{ key | translate }}</p>
        }
      }
      </form>
    </mat-dialog-content>
    <mat-dialog-actions>
      <button mat-button type="button" class="reset-btn" [disabled]="busy()" (click)="reset()"
              [attr.aria-label]="'settings.resetToZeroAria' | translate">
        {{ 'settings.resetToZeroButton' | translate }}
      </button>
      <span class="spacer"></span>
      <button mat-button type="button" [disabled]="busy()" mat-dialog-close>{{ 'common.cancel' | translate }}</button>
      <button mat-flat-button type="button" class="save-btn" [disabled]="form.invalid || busy()" (click)="submit()">
        @if (busy()) {
          <mat-spinner diameter="18" aria-hidden="true" />
        }
        {{ 'common.save' | translate }}
      </button>
    </mat-dialog-actions>
  `,
  styles: [`
    .hint-text  { margin: 0 0 16px; font-size: 0.875rem; color: var(--mat-sys-on-surface-variant); }
    .sign-row   { display: flex; gap: 8px; margin-bottom: 16px; }
    // Gleich breit und umbrechbar, sonst ragt das Icon auf 320 px über den Rand und der Text quetscht sich.
    .sign-row button { flex: 1 1 0; min-width: 0; padding-inline: 8px; white-space: normal; line-height: 1.2; }
    .sign-row button.active { background: var(--mat-sys-secondary-container); color: var(--mat-sys-on-secondary-container); }
    .time-fields { display: flex; gap: 12px; align-items: flex-start; }
    .time-fields mat-form-field { flex: 1; min-width: 0; }
    .note-field { width: 100%; margin-top: 8px; }
    .form-error { margin: 4px 0 0; color: var(--mat-sys-error); font-size: 0.875rem; }
    mat-dialog-actions { display: flex; align-items: center; flex-wrap: wrap; }
    .save-btn mat-spinner { display: inline-block; margin-right: 8px; vertical-align: middle; }
    .spacer { flex: 1; }
    mat-dialog-content { min-width: min(300px, calc(95vw - 48px)); }
  `],
})
export class AdjustOvertimeDialogComponent {
  protected readonly data      = inject<AdjustOvertimeDialogData>(MAT_DIALOG_DATA);
  private  readonly dialogRef  = inject(MatDialogRef<AdjustOvertimeDialogComponent>);
  private  readonly fb         = inject(FormBuilder);
  private  readonly overtime   = inject(OvertimeService);
  private  readonly snackbar   = inject(MatSnackBar);
  private  readonly translate  = inject(TranslateService);

  protected readonly isLedger      = this.data.mode === 'ledger';
  protected readonly maxNoteLength = Number(MAX_CORRECTION_NOTE_LENGTH);
  protected readonly isNegative    = signal(this.data.currentOvertimeMs < 0);
  /** Buchung läuft (nur ledger): Buttons gesperrt, kein Schließen per Escape/Klick daneben. */
  protected readonly busy          = signal(false);
  /** Fehler ohne eigenes Feld (Übersetzungsschlüssel), nur ledger. */
  protected readonly formError     = signal<string | null>(null);

  private readonly _absMs = Math.abs(this.data.currentOvertimeMs);

  protected readonly form = this.fb.group({
    hours:   [Math.floor(this._absMs / 3600000),                    [Validators.required, Validators.min(0)]],
    minutes: [Math.floor((this._absMs % 3600000) / 60000), [Validators.required, Validators.min(0), Validators.max(59)]],
    note:    ['', [Validators.maxLength(MAX_CORRECTION_NOTE_LENGTH)]],
  });

  protected setNegative(negative: boolean): void {
    this.isNegative.set(negative);
    if (this.form.controls.hours.hasError('invalidAmount') || this.form.controls.hours.hasError('tooLarge')) {
      this.form.controls.hours.updateValueAndValidity();
    }
  }

  submit(): void {
    if (this.form.invalid || this.busy()) return;
    const v = this.form.getRawValue();
    const total = ((v.hours ?? 0) * 60 + (v.minutes ?? 0)) * 60000;
    const ms    = this.isNegative() ? -total : total;
    if (!this.isLedger) {
      this.dialogRef.close({ overtimeMs: ms } satisfies AdjustOvertimeDialogResult);
      return;
    }
    if (total > MAX_CORRECTION_MINUTES * 60_000) {
      this._fieldError('hours', 'tooLarge');
      return;
    }
    void this._book(ms);
  }

  reset(): void {
    if (!this.isLedger) {
      this.dialogRef.close('reset' satisfies AdjustOvertimeDialogResult);
      return;
    }
    if (this.busy()) return;
    void this._book(0);
  }

  /** Ledger: bucht den Zielwert mit Datum heute (lokaler Kalendertag, F8); der Client rechnet keine Differenz. */
  private async _book(targetBalanceMs: number): Promise<void> {
    this.busy.set(true);
    this.formError.set(null);
    this.dialogRef.disableClose = true;
    const note = (this.form.controls.note.value ?? '').trim() || null;
    try {
      const result = await this.overtime.addCorrection(
        { date: toDateKey(new Date()), targetBalanceMs, note }, this.data.profileId,
      );
      this.dialogRef.close({ ledger: result } satisfies AdjustOvertimeDialogResult);
    } catch (e) {
      this._showError(e);
    } finally {
      this.busy.set(false);
      this.dialogRef.disableClose = false;
    }
  }

  private _showError(e: unknown): void {
    const err = toCorrectionError(e);
    switch (err.code) {
      case 'invalid_amount': this._fieldError('hours', 'invalidAmount'); break;
      case 'invalid_note': this._fieldError('note', 'invalidNote'); break;
      case 'concurrent_update': this.formError.set('settings.corrections.errorConcurrent'); break;
      case 'before_start': this.formError.set('settings.corrections.errorBeforeStart'); break;
      case 'too_many_corrections': this.formError.set('settings.corrections.errorTooMany'); break;
      case 'invalid_date': this.formError.set('settings.corrections.errorDate'); break;
      case 'ledger_inactive': this.dialogRef.close('ledgerInactive' satisfies AdjustOvertimeDialogResult); break;
      case 'network': this._snack('settings.corrections.errorOffline'); break;
      default: this._snack('settings.corrections.errorSave');
    }
  }

  private _fieldError(control: 'hours' | 'note', key: string): void {
    const c = this.form.controls[control];
    c.setErrors({ ...(c.errors ?? {}), [key]: true });
    c.markAsTouched();
  }

  private _snack(key: string): void {
    this.snackbar.open(this.translate.instant(key), 'OK', { duration: 5000 });
  }
}

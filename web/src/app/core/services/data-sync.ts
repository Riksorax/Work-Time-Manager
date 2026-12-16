import { Injectable, inject, signal } from '@angular/core';
import { firstValueFrom } from 'rxjs';
import { WorkEntryService } from './work-entry';
import { OvertimeService } from './overtime';
import { SettingsService } from './settings';
import { AuthService } from '../auth/auth';
import { LeaveBalanceService } from './leave-balance';
import { DEFAULT_VACATION_DAYS_PER_YEAR, UserSettings } from '../../shared/models';
import { normalizeBundesland } from '../../shared/utils/bundesland.util';
import { isValidVacationDays } from '../../shared/utils/vacation-days.util';
import { toDateKey } from '../../shared/utils/german-holidays.util';

export interface DataSyncResult {
  workEntriesSynced: number;
  overtimeSynced:    boolean;
  settingsSynced:    boolean;
  errors:            string[];
}

const LS_SETTINGS = 'user_settings';

@Injectable({ providedIn: 'root' })
export class DataSyncService {
  private readonly workEntryService = inject(WorkEntryService);
  private readonly overtimeService  = inject(OvertimeService);
  private readonly settingsService  = inject(SettingsService);
  private readonly authService      = inject(AuthService);
  private readonly leave            = inject(LeaveBalanceService);

  private readonly _isSyncing = signal(false);
  readonly isSyncing = this._isSyncing.asReadonly();

  /**
   * Hält den Saldo-Abruf (`OvertimeService.getBalance`, eingeloggt) an, bis die Freigabe aufgerufen ist (#536, R6). Die
   * Anmeldung hält ihn vor `signIn` bis nach `syncAll`, damit das Backend erst nach der Datenübernahme umstellt.
   */
  holdBalance(): () => void {
    return this.overtimeService.holdBalance();
  }

  /**
   * Überträgt die Gast-Daten. Der Saldo-Abruf ist währenddessen angehalten (R6): Einträge, alter Saldo und Einstellungen
   * liegen am Server, bevor `GET /api/overtime/balance` ein Profil umstellen kann (der Gast-Saldo steckt dann im Startwert).
   * Ist das Konto schon umgestellt (Modus `ledger` bekannt), wird kein Saldo übertragen: die übernommenen Einträge ab dem
   * Stichtag zählen dort von selbst. Ein Konto unbekannten Modus bekommt das alte `PUT` (nimmt ein umgestelltes Profil an,
   * wendet es aber nicht an).
   */
  async syncAll(): Promise<DataSyncResult> {
    const result: DataSyncResult = {
      workEntriesSynced: 0,
      overtimeSynced:    false,
      settingsSynced:    false,
      errors:            [],
    };

    if (!this.authService.uid) {
      result.errors.push('Kein Benutzer angemeldet');
      return result;
    }

    this._isSyncing.set(true);
    const releaseBalance = this.overtimeService.holdBalance();
    try {
      // ── Arbeitseinträge ────────────────────────────────────────────────────
      const localEntries = this.workEntryService.getAllLocalEntries();
      for (const entry of localEntries) {
        try {
          await this.workEntryService.saveEntry(entry);
          result.workEntriesSynced++;
        } catch (e) {
          result.errors.push(`Eintrag ${entry.id}: ${String(e)}`);
        }
      }

      // ── Überstunden ───────────────────────────────────────────────────────
      // Gast-Saldo: mit Gast-Ledger (#536) der gerechnete Saldo von heute, sonst der gespeicherte Wert.
      const localMs = this.overtimeService.knownMode() === 'ledger'
        ? 0
        : this.overtimeService.localTransferMs(toDateKey(new Date()));
      if (localMs !== 0) {
        try {
          await this.overtimeService.saveOvertime(localMs);
          this.overtimeService.clearLocal();
          result.overtimeSynced = true;
        } catch (e) {
          result.errors.push(`Überstunden: ${String(e)}`);
        }
      } else {
        result.overtimeSynced = true;
      }

      // ── Einstellungen ─────────────────────────────────────────────────────
      // Nur weeklyTargetHours, workdays und vacationDaysPerYear — Benachrichtigungen sind gerätespezifisch
      const localSettingsRaw = localStorage.getItem(LS_SETTINGS);
      if (localSettingsRaw) {
        try {
          const local = JSON.parse(localSettingsRaw) as Record<string, unknown>;
          const patch: Record<string, unknown> = {};
          if (typeof local['weeklyTargetHours'] === 'number') patch['weeklyTargetHours'] = local['weeklyTargetHours'];
          if (Array.isArray(local['workdays'])) {
            patch['workdays'] = local['workdays'];
          } else if (typeof local['workdaysPerWeek'] === 'number') {
            // Legacy-Feld: erste N Wochentage ab Montag, um bisheriges Verhalten zu erhalten (#217)
            const count = Math.min(Math.max(local['workdaysPerWeek'], 0), 7);
            patch['workdays'] = Array.from({ length: count }, (_, i) => i + 1);
          }
          // Nur gültige, vom Default abweichende Werte migrieren: der lokale Speicher schreibt immer
          // das komplette Objekt (inkl. 30) und würde sonst einen Cloud-Wert überschreiben.
          const localVacation = local['vacationDaysPerYear'];
          if (isValidVacationDays(localVacation) && localVacation !== DEFAULT_VACATION_DAYS_PER_YEAR) {
            patch['vacationDaysPerYear'] = localVacation;
          }
          // Bundesland (#279): Cloud gewinnt. Nur übernehmen, wenn lokal gültig und in der Cloud noch leer.
          // Es wird nie `""` gesendet (`saveSettings` ohne clearBundesland).
          const localBundesland = normalizeBundesland(local['bundesland']);
          let current: UserSettings | undefined;
          if (localBundesland) {
            current = await firstValueFrom(this.settingsService.getSettings());
            if (current.bundesland === null) patch['bundesland'] = localBundesland;
          }
          if (Object.keys(patch).length > 0) {
            current ??= await firstValueFrom(this.settingsService.getSettings());
            await this.settingsService.saveSettings({ ...current, ...patch });
          }
          result.settingsSynced = true;
        } catch (e) {
          result.errors.push(`Einstellungen: ${String(e)}`);
        }
      } else {
        result.settingsSynced = true;
      }
    } finally {
      releaseBalance();
      this._isSyncing.set(false);
      this.leave.refresh();
    }

    return result;
  }
}

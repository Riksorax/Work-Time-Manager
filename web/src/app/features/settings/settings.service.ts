import { Injectable, computed, effect, inject, signal, untracked } from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { Router } from '@angular/router';
import { AuthService } from '../../core/auth/auth';
import { ProfileService } from '../../core/services/profile';
import { SettingsService } from '../../core/services/settings';
import { OvertimeService } from '../../core/services/overtime';
import { WorkProfileService } from '../../core/services/work-profile';
import { ThemeService } from '../../core/services/theme';
import { LanguageService } from '../../core/services/language';
import { DataSyncService, DataSyncResult } from '../../core/services/data-sync';
import { WebPremiumService } from '../../core/services/web-premium';
import { LeaveBalanceService } from '../../core/services/leave-balance';
import { DashboardService } from '../dashboard/dashboard.service';
import { Bundesland, DEFAULT_SETTINGS, UserSettings } from '../../shared/models/index';
import { normalizeWorkdays } from '../../shared/utils/workdays.util';
import { toDateKey } from '../../shared/utils/german-holidays.util';
import {
  OvertimeCorrectionEntry,
  OvertimeCorrectionResult,
  OvertimeMode,
} from '../../domain/models/overtime-balance.models';
import { toCorrectionError } from '../../core/services/overtime-correction-error';
import { CorrectionsStatus } from './components/overtime-corrections-list/overtime-corrections-list';

@Injectable({ providedIn: 'root' })
export class SettingsPageService {
  private readonly coreSettings   = inject(SettingsService);
  private readonly leave          = inject(LeaveBalanceService);
  private readonly authService    = inject(AuthService);
  private readonly profileService = inject(ProfileService);
  private readonly overtimeSvc    = inject(OvertimeService);
  private readonly workProfile    = inject(WorkProfileService);
  private readonly themeSvc       = inject(ThemeService);
  private readonly languageSvc    = inject(LanguageService);
  private readonly dataSyncSvc    = inject(DataSyncService);
  private readonly premiumSvc     = inject(WebPremiumService);
  private readonly dashboardSvc   = inject(DashboardService);
  private readonly router         = inject(Router);

  // ── Auth / Premium ────────────────────────────────────────────────────────
  readonly user       = this.authService.user;
  readonly isLoggedIn = computed(() => !!this.authService.user());
  readonly isPremium  = this.profileService.isPremium;

  // ── Loading ───────────────────────────────────────────────────────────────
  private readonly _isLoading = signal(true);
  readonly isLoading = this._isLoading.asReadonly();

  // ── Settings ──────────────────────────────────────────────────────────────
  readonly settings = toSignal(
    this.coreSettings.getSettings(),
    { initialValue: DEFAULT_SETTINGS }
  );

  // ── Overtime ──────────────────────────────────────────────────────────────
  private readonly _overtimeMs         = signal(0);
  private readonly _lastOvertimeUpdate = signal<Date | null>(null);
  readonly overtimeMs         = this._overtimeMs.asReadonly();
  readonly lastOvertimeUpdate = this._lastOvertimeUpdate.asReadonly();
  /**
   * Saldo-Modus des angezeigten Profils (#536). Im Modus `ledger` wendet das Backend ein `PUT /api/overtime` nicht an;
   * „Saldo anpassen" bucht dann eine Korrektur (W4), die Liste der Korrekturen steht darunter.
   */
  private readonly _overtimeMode = signal<OvertimeMode>('legacy');
  readonly overtimeMode = this._overtimeMode.asReadonly();
  /** Korrekturen des angezeigten Profils (nur ledger, #536 W4). */
  private readonly _corrections = signal<OvertimeCorrectionEntry[]>([]);
  private readonly _correctionsStatus = signal<CorrectionsStatus>('idle');
  readonly corrections = this._corrections.asReadonly();
  readonly correctionsStatus = this._correctionsStatus.asReadonly();
  private _correctionsGen = 0;
  /** Profil, dessen Saldo gerade angezeigt wird (#380): nur dorthin darf `setOvertime` schreiben. */
  private _overtimeProfileId = this.workProfile.activeProfileId();
  private _overtimeGen = 0;

  // ── Theme ─────────────────────────────────────────────────────────────────
  readonly isDarkMode = this.themeSvc.isDarkMode;

  // ── Sprache ───────────────────────────────────────────────────────────────
  readonly locale = this.languageSvc.locale;

  // ── Sync ──────────────────────────────────────────────────────────────────
  readonly isSyncing = this.dataSyncSvc.isSyncing;

  // ── Premium ───────────────────────────────────────────────────────────────
  readonly isRcConfigured = this.premiumSvc.isConfigured;
  readonly isRestoring    = this.premiumSvc.isRestoring;
  readonly isPurchasing   = this.premiumSvc.isPurchasing;

  // ── Computed ──────────────────────────────────────────────────────────────
  readonly dailyTargetHours = computed(() => {
    const s = this.settings();
    if (!s || s.workdays.length === 0) return '0.0';
    return (s.weeklyTargetHours / s.workdays.length).toFixed(1);
  });

  constructor() {
    effect(() => {
      // Neu laden wenn Auth-Status oder aktives Arbeitszeit-Profil wechselt (#380)
      this.authService.user();
      const profileId = this.workProfile.activeProfileId();
      untracked(() => this._loadOvertime(profileId));
    });

    effect(() => {
      if (this.settings()) this._isLoading.set(false);
    });
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  async saveSettings(s: UserSettings): Promise<void> {
    await this.coreSettings.saveSettings(s);
  }

  // Setter senden nur das geänderte Feld (#597, `SettingsService.updateSettings`): kein `{ ...current, feld }` mehr, das bei
  // zwei schnellen Änderungen den alten Wert der ersten zurückschrieb.

  async setTargetHours(hours: number): Promise<void> {
    await this.coreSettings.updateSettings({ weeklyTargetHours: hours });
  }

  /** Setzt das Bundesland (#279). `null` = Abwahl (ans Backend als `""`). */
  async setBundesland(bundesland: Bundesland | null): Promise<void> {
    await this.coreSettings.updateSettings({ bundesland });
  }

  async setVacationDays(days: number): Promise<void> {
    await this.coreSettings.updateSettings({ vacationDaysPerYear: days });
    this.leave.refresh();
  }

  async setWorkdays(days: number[]): Promise<void> {
    await this.coreSettings.updateSettings({ workdays: normalizeWorkdays(days) });
  }

  /** Dashboard-Anzeige (#526): wirkt nur auf das Dashboard, löscht keine Daten. */
  async setShowWorkLocationOnDashboard(value: boolean): Promise<void> {
    await this.coreSettings.updateSettings({ showWorkLocationOnDashboard: value });
  }

  async setShowHomeOfficeOnDashboard(value: boolean): Promise<void> {
    await this.coreSettings.updateSettings({ showHomeOfficeOnDashboard: value });
  }

  async setOvertime(ms: number): Promise<void> {
    // Dashboard live aktualisieren + Basis-Wert speichern (ohne lastUpdated zu setzen).
    // Der eingegebene Wert ist die Basis aus Vortagen, nicht der heutige Gesamtstand.
    // Geschrieben wird in das Profil, dessen Saldo der Nutzer sieht (#380), nie blind ins gerade aktive.
    const profileId = this._overtimeProfileId;
    if (this._overtimeMode() === 'ledger') return;
    await this.dashboardSvc.updateInitialOvertime(ms, profileId);
    if (profileId === this._overtimeProfileId) this._overtimeMs.set(ms);
  }

  // ── Korrekturbuchungen (#536, W4) ─────────────────────────────────────────

  /** Profil, dessen Saldo angezeigt wird: dorthin bucht der Dialog „Saldo anpassen“ im Ledger. */
  get overtimeProfileId(): string {
    return this._overtimeProfileId;
  }

  /**
   * Übernimmt das Ergebnis einer Buchung aus dem Dialog: Saldo der Antwort direkt (F8), Dashboard ebenso, Liste neu laden.
   * Gehört die Buchung nicht mehr zum angezeigten Profil (Wechsel während der Buchung), wird nur das Dashboard informiert.
   */
  applyCorrection(result: OvertimeCorrectionResult, profileId: string): void {
    this.dashboardSvc.applyLedgerBalance(result.balance, profileId);
    if (profileId !== this._overtimeProfileId || result.balance.mode !== 'ledger') return;
    this._overtimeMs.set(result.balance.balanceMs);
    if (result.correction) this._loadCorrections(profileId);
  }

  /**
   * Löscht eine Korrektur des angezeigten Profils und lädt danach Saldo und Liste neu (auch Dashboard). `'notFound'` = schon
   * gelöscht (anderes Gerät), ebenfalls mit Neuladen. Andere Fehler werden als `OvertimeCorrectionError` geworfen;
   * `ledger_inactive` lädt vorher neu (Modus geändert).
   */
  async deleteCorrection(id: string): Promise<'deleted' | 'notFound'> {
    const profileId = this._overtimeProfileId;
    let outcome: 'deleted' | 'notFound' = 'deleted';
    try {
      await this.overtimeSvc.deleteCorrection(id, profileId);
    } catch (e) {
      const err = toCorrectionError(e);
      if (err.code === 'ledger_inactive') this.onLedgerInactive();
      if (err.code !== 'not_found') throw err;
      outcome = 'notFound';
    }
    this.reloadOvertime();
    void this.dashboardSvc.refreshLedgerBalance(profileId);
    return outcome;
  }

  /** Das Profil ist nicht (mehr) umgestellt: Saldo und Modus neu laden (Seite und Dashboard), danach gilt der alte Dialog. */
  onLedgerInactive(): void {
    const profileId = this._overtimeProfileId;
    this.reloadOvertime();
    void this.dashboardSvc.reloadAfterRetroClose(profileId);
  }

  /** Saldo, Modus und (im Ledger) die Korrekturen des aktiven Profils neu laden. */
  reloadOvertime(): void {
    this._loadOvertime(this.workProfile.activeProfileId());
  }

  /** „Erneut versuchen“ der Liste. */
  retryCorrections(): void {
    this._loadCorrections(this._overtimeProfileId);
  }

  setTheme(dark: boolean): void {
    this.themeSvc.setTheme(dark);
  }

  setLocale(locale: string): void {
    this.languageSvc.setLocale(locale);
  }

  async sync(): Promise<DataSyncResult> {
    return this.dataSyncSvc.syncAll();
  }

  async restorePurchases(): Promise<boolean> {
    return this.premiumSvc.restorePurchases();
  }

  async presentPaywall(): Promise<boolean> {
    return this.premiumSvc.presentPaywall();
  }

  async logout(): Promise<void> {
    await this.authService.signOut();
  }

  async deleteAccount(): Promise<void> {
    await this.authService.deleteAccount();
  }

  navigateToLogin(): void {
    this.router.navigate(['/auth/login']);
  }

  // ── Private ───────────────────────────────────────────────────────────────

  /**
   * Lädt Saldo, Datum und Modus des Profils (#536: `getBalance` zum heutigen lokalen Kalendertag; ledger zeigt `balanceMs`
   * ohne Live-Anteil, kein Datum). Eine überholte Antwort (Profil/Login gewechselt) wird verworfen.
   */
  private _loadOvertime(profileId: string): void {
    const gen = ++this._overtimeGen;
    void this.overtimeSvc.getBalance(toDateKey(new Date()), profileId).then(balance => {
      if (gen !== this._overtimeGen) return;
      this._overtimeProfileId = profileId;
      this._overtimeMs.set(balance.balanceMs);
      this._lastOvertimeUpdate.set(balance.lastUpdated);
      this._overtimeMode.set(balance.mode);
      if (balance.mode === 'ledger') {
        this._loadCorrections(profileId);
      } else {
        this._correctionsGen++;
        this._corrections.set([]);
        this._correctionsStatus.set('idle');
      }
    }, () => undefined);
  }

  /** Lädt die Korrekturen des Profils (nur ledger); überholte Antworten werden verworfen. */
  private _loadCorrections(profileId: string): void {
    const gen = ++this._correctionsGen;
    this._correctionsStatus.set('loading');
    void this.overtimeSvc.getCorrections(profileId).then(list => {
      if (gen !== this._correctionsGen) return;
      this._corrections.set(list);
      this._correctionsStatus.set('data');
    }, (e: unknown) => {
      if (gen !== this._correctionsGen) return;
      if (toCorrectionError(e).code === 'ledger_inactive') {
        // Modus hat sich geändert: alter Weg (ohne erneutes Laden, damit es keine Schleife geben kann).
        this._overtimeMode.set('legacy');
        this._corrections.set([]);
        this._correctionsStatus.set('idle');
        void this.dashboardSvc.reloadAfterRetroClose(profileId);
        return;
      }
      this._correctionsStatus.set('error');
    });
  }
}

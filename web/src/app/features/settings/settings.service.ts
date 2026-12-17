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
import { OvertimeMode } from '../../domain/models/overtime-balance.models';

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
   * „Saldo anpassen" ist dann bis zur Korrekturbuchung (W4) aus, statt still nichts zu speichern.
   */
  private readonly _overtimeMode = signal<OvertimeMode>('legacy');
  readonly overtimeAdjustable = computed(() => this._overtimeMode() !== 'ledger');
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
    }, () => undefined);
  }
}

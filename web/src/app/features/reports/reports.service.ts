import { Injectable, computed, effect, inject, signal, untracked } from '@angular/core';
import { toObservable, toSignal } from '@angular/core/rxjs-interop';
import { Router } from '@angular/router';
import { Observable, catchError, combineLatest, distinctUntilChanged, of, shareReplay, switchMap, tap } from 'rxjs';
import { AuthService } from '../../core/auth/auth';
import { ProfileService } from '../../core/services/profile';
import { SettingsService } from '../../core/services/settings';
import { WorkEntryService } from '../../core/services/work-entry';
import { WorkProfileService } from '../../core/services/work-profile';
import { ApiClient } from '../../core/services/api-client';
import { LeaveBalanceService } from '../../core/services/leave-balance';
import { TodayService } from '../../core/services/today';
import { calculateDailyStat, isSameDayRc, toDateKey } from '../../domain/services/report-calculator';
import { DailyStat, MonthlyReport, WeeklyReport } from '../../domain/models/reports.models';
import { Bundesland, DEFAULT_SETTINGS, WorkEntry, WorkEntryType, UserSettings } from '../../shared/models/index';
import { addCalendarDays } from '../../shared/utils/iso-week.util';
import { entryDay } from '../../shared/utils/entry-day.util';
import { EntriesRevisionService } from './entries-revision';

// ─── Constants ─────────────────────────────────────────────────────────────────

const EMPTY_DAILY_STAT: DailyStat = { target: 0, worked: 0, overtime: 0 };

const EMPTY_WEEKLY: WeeklyReport = {
  weekNumber: 0,
  start: new Date(0),
  end: new Date(0),
  totalWorked: 0,
  totalBreaks: 0,
  workDays: 0,
  avgPerDay: 0,
  overtime: 0,
  days: [],
};

const EMPTY_MONTHLY: MonthlyReport = {
  month: new Date(0),
  totalWorked: 0,
  totalBreaks: 0,
  workDays: 0,
  avgPerDay: 0,
  avgPerWeek: 0,
  monthlyOvertime: 0,
  totalOvertime: 0,
  weeks: [],
  days: [],
};

// ─── Service ───────────────────────────────────────────────────────────────────

@Injectable({ providedIn: 'root' })
export class ReportsService {
  private readonly workEntryService  = inject(WorkEntryService);
  private readonly settingsService   = inject(SettingsService);
  private readonly profileService    = inject(ProfileService);
  private readonly workProfileService = inject(WorkProfileService);
  private readonly authService       = inject(AuthService);
  private readonly apiClient         = inject(ApiClient);
  private readonly router            = inject(Router);
  private readonly leave             = inject(LeaveBalanceService);
  private readonly todayService      = inject(TodayService);
  private readonly entriesRevision   = inject(EntriesRevisionService);

  // ── Auth / Premium ────────────────────────────────────────────────────────────
  readonly isLoggedIn = computed(() => !!this.authService.user());
  readonly isPremium  = this.profileService.isPremium;

  // ── State Signals ─────────────────────────────────────────────────────────────
  private readonly _isLoading           = signal(true);
  private readonly _selectedDate        = signal<Date>(new Date());
  private readonly _isMultiSelectActive = signal(false);
  private readonly _selectedDates       = signal<Set<string>>(new Set());

  readonly isLoading           = this._isLoading.asReadonly();
  readonly selectedDate        = this._selectedDate.asReadonly();
  readonly isMultiSelectActive = this._isMultiSelectActive.asReadonly();
  readonly selectedDates       = this._selectedDates.asReadonly();

  // Monat-Navigation für Kalender (täglich-Tab)
  private readonly _viewMonth = signal({
    year:  new Date().getFullYear(),
    month: new Date().getMonth() + 1,
  });

  // Woche / Monat für Wöchentlich-/Monatlich-Tab
  private readonly _weekRef  = signal<Date>(new Date());
  private readonly _monthRef = signal<Date>(new Date(new Date().getFullYear(), new Date().getMonth(), 1));

  // Tageswechsel (#382): war die Auswahl/Ansicht auf dem bisherigen „heute", folgt sie dem neuen Tag.
  private _prevToday = this.todayService.today();
  private readonly _todayRollover = effect(() => {
    const key = this.todayService.today();
    untracked(() => {
      const prev = this._prevToday;
      if (key === prev) return;
      this._prevToday = key;
      const [y, m, d] = key.split('-').map(Number);
      const now = new Date(y, m - 1, d);
      if (toDateKey(this._selectedDate()) === prev) {
        this._selectedDate.set(now);
        this._viewMonth.set({ year: y, month: m });
      }
      const wk = this._weekRef();
      if (toDateKey(wk) === prev) this._weekRef.set(now);
      const mr = this._monthRef();
      if (mr.getFullYear() * 12 + mr.getMonth() === Number(prev.slice(0, 4)) * 12 + Number(prev.slice(5, 7)) - 1) {
        this._monthRef.set(new Date(y, m - 1, 1));
      }
    });
  });

  // ── Reactive Data ─────────────────────────────────────────────────────────────

  /** Letzter Einträge-Snapshot (Monat + Inhalt), Grundlage für `_noteEntries` (#536); vor `_monthlyEntries` deklariert. */
  private _lastEntries: { month: string; sig: string } | null = null;

  // Monatliche Einträge (täglich-Tab / Monatlich-Tab)
  private readonly _monthlyEntries = toSignal(
    toObservable(this._viewMonth).pipe(
      switchMap(({ year, month }) =>
        this.workEntryService.getEntriesForMonth(year, month).pipe(
          catchError(() => of([] as WorkEntry[])),
          tap(entries => this._noteEntries(`${year}-${month}`, entries)),
          // isLoading nur für den Erstladevorgang ausschalten — beim Monatswechsel
          // NICHT erneut auf true setzen, sonst wird die gesamte UI (inkl. Kalender,
          // der den Monatszustand hält) zerstört und springt auf den alten Monat zurück.
          tap(() => this._isLoading.set(false)),
        )
      ),
    ),
    { initialValue: [] as WorkEntry[] }
  );

  // Settings (ein gemeinsamer Snapshot-Stream für Signal und Berichts-Auslöser)
  private readonly _settings$: Observable<UserSettings> = this.settingsService.getSettings().pipe(
    catchError(() => of(DEFAULT_SETTINGS)),
    shareReplay({ bufferSize: 1, refCount: false }),
  );
  private readonly _settings = toSignal(this._settings$, { initialValue: DEFAULT_SETTINGS });

  /**
   * Auslöser für die API-Berichte (#597): der Settings-Snapshot kommt erst, wenn ein PATCH am Server liegt, danach laden
   * die Berichte mit dem neuen Soll. Gleiche Werte (neues Objekt) lösen nicht aus; geladen wird erst ab dem ersten
   * echten Snapshot, nicht mit dem Default.
   */
  private readonly _settingsChanged$ = this._settings$.pipe(
    distinctUntilChanged((a, b) => JSON.stringify(a) === JSON.stringify(b)),
  );

  /**
   * Auslöser für die API-Berichte bei geänderten Einträgen (#536): der Saldo (`totalOvertimeMs`) und die Summen rechnet das
   * Backend aus den Einträgen; nach einer Änderung (Snapshot) laden sie neu. Startet mit 0 (kein Warten auf den Snapshot).
   */
  private readonly _entriesRevision$ = toObservable(this.entriesRevision.revision);
  /** Bundesland für die Feiertags-Markierung im Kalender (#371); null = nicht gewählt. */
  readonly bundesland = computed<Bundesland | null>(() => this._settings().bundesland ?? null);

  // ── Reports aus der Backend-API (eingeloggt) ───────────────────────────────────
  // Berechnung erfolgt server-seitig (zentrale, korrigierte Logik). Roh-Einträge
  // (_monthlyEntries via onSnapshot) bleiben für Kalender/Tagesliste erhalten.

  private readonly _apiDaily = toSignal(
    combineLatest([
      toObservable(this._selectedDate), this.authService.user$, this.workProfileService.activeProfileId$,
      this._settingsChanged$, this._entriesRevision$,
    ]).pipe(
      switchMap(([date, user]) =>
        user
          ? this.apiClient.getDailyReport(
              date.getFullYear(), date.getMonth() + 1, date.getDate(), this.workProfileService.activeProfileIdForApi,
            ).pipe(catchError(() => of(EMPTY_DAILY_STAT)))
          : of(null)
      ),
    ),
    { initialValue: null as DailyStat | null }
  );

  private readonly _apiWeekly = toSignal(
    combineLatest([
      toObservable(this._weekRef), this.authService.user$, toObservable(this.isPremium),
      this.workProfileService.activeProfileId$, this._settingsChanged$, this._entriesRevision$,
    ]).pipe(
      switchMap(([date, user, premium]) =>
        user && premium
          ? this.apiClient.getWeeklyReport(
              date.getFullYear(), date.getMonth() + 1, date.getDate(), this.workProfileService.activeProfileIdForApi,
            ).pipe(catchError(() => of(EMPTY_WEEKLY)))
          : of(EMPTY_WEEKLY)
      ),
    ),
    { initialValue: EMPTY_WEEKLY }
  );

  private readonly _apiMonthly = toSignal(
    combineLatest([
      toObservable(this._monthRef), this.authService.user$, toObservable(this.isPremium),
      this.workProfileService.activeProfileId$, this._settingsChanged$, this._entriesRevision$,
    ]).pipe(
      switchMap(([date, user, premium]) =>
        user && premium
          ? this.apiClient.getMonthlyReport(
              date.getFullYear(), date.getMonth() + 1, this.workProfileService.activeProfileIdForApi,
              // Bezugstag für den Saldo (#536): lokaler Kalendertag, frisch (das Signal kann in gedrosselten Tabs nachhinken).
              toDateKey(new Date()),
            ).pipe(catchError(() => of(EMPTY_MONTHLY)))
          : of(EMPTY_MONTHLY)
      ),
    ),
    { initialValue: EMPTY_MONTHLY }
  );

  // ── Computed ──────────────────────────────────────────────────────────────────

  readonly daysWithEntries = computed(() =>
    [...new Set(this._monthlyEntries().map(e => entryDay(e).getDate()))]
  );

  /** Tage des Monats mit Home-Office (#277): nur Typ Arbeit, Flag bei Urlaub/Krank/Feiertag zählt nicht. */
  readonly homeOfficeDays = computed(() =>
    [...new Set(this._monthlyEntries()
      .filter(e => e.type === WorkEntryType.Work && e.isHomeOffice === true)
      .map(e => entryDay(e).getDate()))]
  );

  readonly selectedDayEntries = computed(() => {
    const sel = this.selectedDate();
    return this._monthlyEntries().filter(e => isSameDayRc(entryDay(e), sel));
  });

  readonly dailyStat = computed((): DailyStat => {
    // Eingeloggt: server-berechnet. Anonym: lokale Berechnung aus localStorage-Einträgen.
    if (this.isLoggedIn()) return this._apiDaily() ?? EMPTY_DAILY_STAT;
    if (this.isLoading()) return EMPTY_DAILY_STAT;
    return calculateDailyStat(
      this._monthlyEntries(), this.selectedDate(), this._settings()
    );
  });

  readonly weeklyReport = computed((): WeeklyReport => {
    if (!this.isLoggedIn() || !this.isPremium()) return EMPTY_WEEKLY;
    return this._apiWeekly();
  });

  readonly monthlyReport = computed((): MonthlyReport => {
    if (!this.isLoggedIn() || !this.isPremium()) return EMPTY_MONTHLY;
    return this._apiMonthly();
  });

  // ── Actions ───────────────────────────────────────────────────────────────────

  selectDate(date: Date): void {
    const prev = this.selectedDate();
    this._selectedDate.set(date);
    // Monat gewechselt → Einträge neu laden
    if (date.getMonth() !== prev.getMonth() || date.getFullYear() !== prev.getFullYear()) {
      this._viewMonth.set({ year: date.getFullYear(), month: date.getMonth() + 1 });
    }
  }

  onMonthChanged(event: { year: number; month: number }): void {
    this._viewMonth.set(event);
  }

  navigateWeek(delta: number): void {
    const ref = this._weekRef();
    this._weekRef.set(addCalendarDays(ref, delta * 7));
  }

  navigateMonth(delta: number): void {
    const ref = this._monthRef();
    const next = new Date(ref.getFullYear(), ref.getMonth() + delta, 1);
    this._monthRef.set(next);
    this._viewMonth.set({ year: next.getFullYear(), month: next.getMonth() + 1 });
  }

  async saveEntry(entry: WorkEntry): Promise<void> {
    await this.workEntryService.saveEntry(entry);
    this._reloadCurrentMonth();
  }

  async deleteEntry(id: string): Promise<void> {
    await this.workEntryService.deleteEntry(id);
    this._reloadCurrentMonth();
  }

  async saveBatchEntries(dates: Date[], type: WorkEntryType): Promise<void> {
    const entries: WorkEntry[] = dates.map(date => ({
      id: this._dateId(date),
      date,
      breaks: [],
      isManuallyEntered: true,
      type,
    }));
    await Promise.all(entries.map(e => this.workEntryService.saveEntry(e)));
    this.endMultiSelect();
    this._reloadCurrentMonth();
  }

  toggleMultiSelect(): void {
    this._isMultiSelectActive.update((v: boolean) => !v);
    if (!this.isMultiSelectActive()) {
      this._selectedDates.set(new Set());
    }
  }

  toggleDateSelection(date: Date): void {
    const key = toDateKey(date);
    this._selectedDates.update((prev: Set<string>) => {
      const next = new Set(prev);
      if (next.has(key)) next.delete(key);
      else next.add(key);
      return next;
    });
  }

  addDateRangeSelection(dates: Date[]): void {
    if (!this.isMultiSelectActive()) this._isMultiSelectActive.set(true);
    const workdays = this._settings().workdays;
    const filtered = dates.filter(d => this._isWorkday(d, workdays));
    this._selectedDates.update((prev: Set<string>) => {
      const next = new Set(prev);
      filtered.forEach(d => next.add(toDateKey(d)));
      return next;
    });
  }

  private _isWorkday(date: Date, workdays: number[]): boolean {
    const dow = date.getDay(); // 0=So, 1=Mo, ..., 6=Sa
    const isoWeekday = dow === 0 ? 7 : dow;
    return workdays.includes(isoWeekday);
  }

  clearDateSelection(): void {
    this._selectedDates.set(new Set());
  }

  /** Entfernt Tage aus der Auswahl (kein Arbeitstage-Filter, unbekannte Keys sind ein No-op); der Modus bleibt aktiv. */
  removeDatesFromSelection(dates: Date[]): void {
    this._selectedDates.update((prev: Set<string>) => {
      const next = new Set(prev);
      dates.forEach(d => next.delete(toDateKey(d)));
      return next;
    });
  }

  /** Idempotent: Modus aus und Auswahl leer (im Gegensatz zu `toggleMultiSelect`). */
  endMultiSelect(): void {
    this._isMultiSelectActive.set(false);
    this._selectedDates.set(new Set());
  }

  navigateToLogin(): void {
    this.router.navigate(['/auth/login']);
  }

  entryNetDuration(entry: WorkEntry): number {
    if (!entry.workStart || !entry.workEnd) return 0;
    const gross  = entry.workEnd.getTime() - entry.workStart.getTime();
    const breaks = entry.breaks.reduce((sum, b) => {
      if (!b.end) return sum;
      return sum + (b.end.getTime() - b.start.getTime());
    }, 0);
    return Math.max(0, gross - breaks);
  }

  // ── Private ───────────────────────────────────────────────────────────────────

  /** Zählt eine inhaltliche Änderung im Snapshot desselben Monats (ein Monatswechsel ist keine Änderung). */
  private _noteEntries(month: string, entries: WorkEntry[]): void {
    const sig = JSON.stringify(entries);
    const last = this._lastEntries;
    this._lastEntries = { month, sig };
    if (last && last.month === month && last.sig !== sig) this.entriesRevision.bump();
  }

  private _reloadCurrentMonth(): void {
    const vm = this._viewMonth();
    // Trigger erneuten Load durch neues Objekt
    this._viewMonth.set({ ...vm });
    // Urlaubs-/Kranktage können sich geändert haben (#278)
    this.leave.refresh();
  }

  private _dateId(date: Date): string {
    return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
  }
}

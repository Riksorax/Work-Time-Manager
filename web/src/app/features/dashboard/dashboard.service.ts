import { Injectable, Injector, inject, signal, computed, effect, untracked, DestroyRef } from '@angular/core';
import { takeUntilDestroyed, toSignal } from '@angular/core/rxjs-interop';
import { catchError, distinctUntilChanged, firstValueFrom, interval, of } from 'rxjs';
import { WorkEntryService } from '../../core/services/work-entry';
import { OvertimeService }  from '../../core/services/overtime';
import { normalizeWorkLocations } from '../../shared/utils/work-locations.util';
import { SettingsService }  from '../../core/services/settings';
import { AuthService }      from '../../core/auth/auth';
import { TodayService }     from '../../core/services/today';
import { ProfileSwitchRequest, WorkProfileService } from '../../core/services/work-profile';
import { ProfileSwitchConfirmService } from '../../shared/components/work-profile-switcher/profile-switch-confirm';
import { GermanHoliday, getGermanHolidayIds } from '../../shared/utils/german-holidays.util';
import { entryDay, entryDayKey } from '../../shared/utils/entry-day.util';
import { DEFAULT_SETTINGS, WorkEntry, WorkEntryType, Break } from '../../shared/models';
import { calculateAndApplyBreaks } from '../../domain/services/break-calculator';
import { nowToMinute, roundToMinute, roundMsToMinute } from '../../shared/utils/time-precision.util';
import {
  getEffectiveDailyTarget,
  calculateInitialOvertime,
} from '../../domain/utils/overtime.utils';
import { canResumeOpenEntry, localDateFromEntryId } from '../../domain/utils/open-entry.utils';
import { withTimeout } from '../../shared/utils/promise-timeout.util';
import { toDateKey } from '../../shared/utils/german-holidays.util';
import { OvertimeBalance, OvertimeMode } from '../../domain/models/overtime-balance.models';
import { DashboardSaveError } from './dashboard-save-error';

/**
 * Kontext einer Schreibaktion (#380): Profil und `_init`-Generation zum Aktionsbeginn. Alle Writes der Aktion gehen
 * explizit an `pid` (nie „das gerade aktive Profil"); nach jedem `await` verhindert `gen` zustandsändernde Folgeschritte.
 * `beforeState` (#426): Zustand vor der Aktion, Grundlage für Rücknahme und Kompensation bei Speicherfehlern.
 */
interface ActionCtx { pid: string; gen: number; beforeState: DashboardState }

interface DashboardState {
  status: 'loading' | 'ready';
  workEntry: WorkEntry;
  elapsedMs: number;
  grossMs: number;
  actualWorkMs: number | null;
  totalOvertimeMs: number | null;
  initialOvertimeMs: number | null;
  dailyOvertimeMs: number | null;
  expectedEndTime: Date | null;
  expectedEndTotalZero: Date | null;
  isExtraDay: boolean;
  /**
   * Saldo-Modus des geladenen Profils (#536): `legacy` = das Dashboard schreibt den Saldo wie bisher (Heuristik mit
   * `lastUpdated`), `ledger` = das Backend rechnet, Basis = `balanceMs − referenceDayMs`, kein Saldo-Write.
   */
  balanceMode: OvertimeMode;
}

function emptyEntry(): WorkEntry {
  const today = new Date();
  return {
    id:               `${today.getFullYear()}-${String(today.getMonth()+1).padStart(2,'0')}-${String(today.getDate()).padStart(2,'0')}`,
    date:             today,
    workStart:        undefined,
    workEnd:          undefined,
    breaks:           [],
    isManuallyEntered: false,
    type:             WorkEntryType.Work,
  };
}

function initialState(): DashboardState {
  return {
    status: 'loading',
    workEntry: emptyEntry(),
    elapsedMs: 0,
    grossMs: 0,
    actualWorkMs: null,
    totalOvertimeMs: null,
    initialOvertimeMs: null,
    dailyOvertimeMs: null,
    expectedEndTime: null,
    expectedEndTotalZero: null,
    isExtraDay: false,
    balanceMode: 'legacy',
  };
}

/** `pinned`: statt „heute" den offenen Eintrag dieses Tages laden („Fortsetzen", #385). */
interface InitOpts { dayChange?: boolean; pinned?: { id: string } }

@Injectable({ providedIn: 'root' })
export class DashboardService {
  private readonly _s            = signal<DashboardState>(initialState());
  private readonly workSvc       = inject(WorkEntryService);
  private readonly overtimeSvc   = inject(OvertimeService);
  private readonly settingsSvc   = inject(SettingsService);
  private readonly authSvc       = inject(AuthService);
  private readonly workProfile   = inject(WorkProfileService);

  // ─── Feiertag heute (#279) ──────────────────────────────────────────────────
  // Nur der Chip wechselt um Mitternacht; das restliche Dashboard bleibt (Folge-Issue).
  private readonly _holidaySettings = toSignal(
    this.settingsSvc.getSettings().pipe(catchError(() => of(DEFAULT_SETTINGS))),
    { initialValue: DEFAULT_SETTINGS },
  );
  private readonly todayService = inject(TodayService);

  /** Feiertag des lokalen Datums laut gewähltem Bundesland, sonst `null` (rein informativ). */
  readonly holidayToday = computed<GermanHoliday | null>(() => {
    const land = this._holidaySettings().bundesland;
    if (!land) return null;
    const key = this.todayService.today();
    return getGermanHolidayIds(Number(key.slice(0, 4)), land).get(key) ?? null;
  });
  readonly isLoggedIn = computed(() => !!this.authSvc.user());
  /** Dashboard-Anzeige (#526): nur die Darstellung, Daten bleiben unberührt. Fehlende Werte = Standard (Ort aus, Home-Office an). */
  readonly showWorkLocation = computed(() => this._holidaySettings().showWorkLocationOnDashboard === true);
  readonly showHomeOffice   = computed(() => this._holidaySettings().showHomeOfficeOnDashboard !== false);
  private readonly destroyRef    = inject(DestroyRef);
  /** Nur lazy genutzt (Dialog-Service wird erst bei laufendem Timer aufgelöst, #380). */
  private readonly injector      = inject(Injector);

  // ─── Public Signals ────────────────────────────────────────────────────────
  readonly isLoading       = computed(() => this._s().status === 'loading');
  readonly workEntry       = computed(() => this._s().workEntry);
  readonly isTimerRunning  = computed(() => {
    const e = this._s().workEntry;
    return !!e.workStart && !e.workEnd;
  });
  readonly isBreakRunning  = computed(() => {
    const b = this._s().workEntry.breaks;
    return b.length > 0 && !b[b.length - 1].end;
  });
  readonly netDuration     = computed(() => this._s().actualWorkMs ?? this._s().elapsedMs);
  readonly grossDuration   = computed(() => this._s().grossMs);
  readonly totalOvertime   = computed(() => this._s().totalOvertimeMs);
  /**
   * Vorschlagswert für „Saldo anpassen“ im Ledger (#536, W4): der Saldo am Ende des Bezugstags ohne Live-Anteil. Bei einem
   * laufenden Eintrag zählt das Backend ihn noch nicht (F4), also die Basis; sonst der angezeigte Gesamtsaldo.
   */
  readonly ledgerAdjustBaseMs = computed(() => {
    const s = this._s();
    const running = !!s.workEntry.workStart && !s.workEntry.workEnd;
    return running ? s.initialOvertimeMs : s.totalOvertimeMs;
  });
  readonly dailyOvertime   = computed(() => this._s().dailyOvertimeMs);
  readonly expectedEndTime      = computed(() => this._s().expectedEndTime);
  readonly expectedEndTotalZero = computed(() => this._s().expectedEndTotalZero);
  readonly breaks          = computed(() => this._s().workEntry.breaks);
  /** Saldo-Modus des geladenen Profils (#536); im Modus `ledger` ist „Überstunden anpassen" bis zur Korrektur-UI (W4) aus. */
  readonly balanceMode     = computed(() => this._s().balanceMode);
  /**
   * Eine Schreibaktion läuft (Reentranz-Sperre #426): Spiegel von `_busy` für die UI. Bewusst nicht in `DashboardState`:
   * `_initInner` setzt den Zustand zurück, ein Reinit mitten in der Aktion darf die UI nicht entsperren.
   */
  private readonly _saving     = signal(false);
  readonly isSaving        = this._saving.asReadonly();

  /** Letzter `_initInner` ist fehlerfrei durchgelaufen (nach einem Fehler ist `status` ebenfalls `ready`, #385). */
  private readonly _loadOk = signal(false);
  /**
   * Heute ist sicher leer: geladen ohne Fehler, angezeigt wird der heutige Tag, Typ work, kein Start. Heutiger
   * Urlaub/Krank zählt nicht als leer. Grundlage für „Fortsetzen" eines offenen Vortags (#385).
   */
  readonly todayIsEmpty = computed(() => {
    if (!this._loadOk() || this._s().status !== 'ready') return false;
    const e = this._s().workEntry;
    return e.id === this.todayService.today() && e.type === WorkEntryType.Work && !e.workStart;
  });

  // ─── Private timer state ────────────────────────────────────────────────────
  private _timerUnsub: (() => void) | null = null;
  private _autoSaveTick = 0;
  private _initGen = 0;
  /** Generation des `_init`-Laufs, der zuletzt einen Vortag gepinnt hat (#385); nur Literal, keine importierte Konstante. */
  private _pinnedGen = 0;
  /** Letzter laufender `_init` (für `_ensureCurrentDay`, damit überholte Aktionen auf den neuesten warten). */
  private _initRun: Promise<void> | null = null;
  /** Profil, dessen Daten gerade im Dashboard stehen (#380). Wird synchron zu Beginn jedes `_init` gesetzt. */
  private _loadedProfileId = '';
  /** Reentranz-Sperre (#426): synchron lesbare Wahrheit; `_saving` spiegelt sie für die UI. */
  private _busy = false;
  /** Besitz der Sperre: nur die Aktion mit dem aktuellen Token gibt sie frei (Profilwechsel setzt ein neues). */
  private _actionToken: object = {};
  /** Wird aufgelöst (nie rejected), wenn die laufende Aktion fertig ist; `stopRunningTimerForSwitch` wartet darauf. */
  private _actionDone: { promise: Promise<void>; resolve: () => void } | null = null;
  /** Laufender Autosave (nie rejected). Eine Aktion wartet darauf, bevor sie schreibt, ein Autosave startet nie während einer Aktion. */
  private _autoSaveRun: Promise<void> | null = null;
  /** Obergrenze je Write-Block. Literal und kein importierter Wert (Vite-SSR-Falle, web/CLAUDE.md „Test-Falle“). */
  private readonly _writeTimeoutMs = 30_000;
  /** Letzter Wert, den `activeProfileId$` geliefert hat (das Observable hinkt dem Signal hinterher). */
  private _lastObservedProfileId: string | undefined;
  /** Der letzte `_init` lief im Lag-Fenster (Signal schon neu, Observable noch alt): Einstellungen evtl. vom alten Profil. */
  private _settingsMaybeStale = false;

  constructor() {
    // Startwert = aktuelles Profil. Bewusst im Constructor und nicht als `= DEFAULT_WORK_PROFILE_ID`-Feldinitializer:
    // Vites SSR-Transform hebt eine nackte importierte Referenz als Schnappschuss vor die Klasse; im gebündelten Vollauf
    // der Tests ist sie dann (nicht deterministisch) `undefined`. Siehe web/CLAUDE.md, „Test-Falle“.
    this._loadedProfileId = this.workProfile.activeProfileId();

    // Interaktive Profilwechsel (#380, Stufe 2): bei laufendem Timer erst bestätigen lassen, stoppen und speichern.
    // Hier und nicht in der Component: der Timer läuft auch, wenn das Dashboard nie gerendert wurde (Start auf /settings).
    const unregisterGuard = this.workProfile.registerSwitchGuard(req => this._confirmSwitch(req));
    this.destroyRef.onDestroy(unregisterGuard);

    // Re-init on auth state change (Flow 11)
    effect(() => {
      const user = this.authSvc.user();
      // untracked: `_init` liest synchron `activeProfileId()`; der Profilwechsel läuft nur über `activeProfileId$` (#380).
      untracked(() => { void this._init(user?.uid ?? null); });
    });

    // Profilwechsel (#380): Trigger ist das Observable (nicht das Signal), damit der Replay von `getTodayEntry()`
    // beim neuen Abonnieren garantiert das neue Profil liefert. Ein laufender Timer wird dabei eingefroren: `_init`
    // stoppt ihn ohne zu speichern, der Eintrag bleibt im alten Profil laufend und setzt sich beim Rückwechsel fort.
    this.workProfile.activeProfileId$
      .pipe(distinctUntilChanged(), takeUntilDestroyed(this.destroyRef))
      .subscribe(id => {
        this._lastObservedProfileId = id;
        this._onProfileChange(id);
      });

    // Tageswechsel (#372): erster Lauf = Startzustand, übersprungen. Nur gestoppte/leere Einträge wechseln still;
    // ein laufender Timer läuft über Mitternacht weiter und der Eintrag bleibt am Starttag.
    let firstDayRun = true;
    effect(() => {
      const day = this.todayService.today();
      if (firstDayRun) { firstDayRun = false; return; }
      untracked(() => this._onDayChange(day));
    });

    // Einstellungen reaktiv halten — Überstunden bei Änderung neu berechnen
    this.settingsSvc.getSettings()
      .pipe(takeUntilDestroyed(this.destroyRef))
      .subscribe(s => {
        this._settingsCache = { weeklyTargetHours: s.weeklyTargetHours, workdays: s.workdays };
        if (this._s().status === 'ready') {
          this._recalculateOvertime();
        }
      });
  }

  /** Idempotent: ein bereits geladenes Profil (Start-Replay, Doppel-Auslöser Auth + Profil) lädt nicht erneut. */
  private _onProfileChange(id: string): void {
    if (id === this._loadedProfileId && !this._settingsMaybeStale) return;
    void this._init(this._uid());
  }

  /**
   * Serialisiert Schreibaktionen (#426, Web-Pendant zu Mobile #413): läuft schon eine, wird der Aufruf still verworfen
   * (`discarded`, kein Fehler, kein Zustand). Prüfen und Setzen der Sperre geschehen synchron, vor dem ersten `await`.
   * Fehler des Bodys erreichen den Aufrufer unverändert; die Sperre ist danach frei.
   */
  private async _runAction<T>(body: () => Promise<T>, discarded: T): Promise<T> {
    if (this._busy) return discarded;
    const token = {};
    this._actionToken = token;
    this._busy = true;
    let resolve!: () => void;
    const done = { promise: new Promise<void>(r => { resolve = r; }), resolve };
    this._actionDone = done;
    this._saving.set(true);
    try {
      // Ein laufender Autosave schreibt zuerst zu Ende (durch seinen Timeout beschränkt): er überholt den frischen
      // Eintrag der Aktion nie. Kein `await` davor — Prüfung und Setzen der Sperre bleiben synchron.
      if (this._autoSaveRun) await this._autoSaveRun;
      return await body();
    } finally {
      // Nur freigeben, wenn die Sperre noch dieser Aktion gehört (ein Profilwechsel hat sie sonst schon ersetzt).
      if (this._actionToken === token) {
        this._busy = false;
        this._actionDone = null;
        this._saving.set(false);
      }
      done.resolve();
    }
  }

  private _resetActionLock(): void {
    this._actionToken = {};
    this._busy = false;
    this._autoSaveRun = null;
    const done = this._actionDone;
    this._actionDone = null;
    done?.resolve();
    this._saving.set(false);
  }

  /** Kontext (Profil + Generation) für eine Schreibaktion; synchron zusammen mit dem gelesenen Eintrag erfassen. */
  private _ctx(): ActionCtx {
    return { pid: this._loadedProfileId, gen: this._initGen, beforeState: this._s() };
  }

  private _uid(): string | null {
    return this.authSvc.user()?.uid ?? null;
  }

  /**
   * Aktionen-Guard: ein gestoppter Eintrag eines früheren Tages wird vor jeder Aktion auf den heutigen Tag
   * umgestellt, damit „Start" nach Mitternacht nie in den Vortag schreibt. Laufende Einträge sind ausgenommen
   * (Stop/Pause gehören zum Starttag).
   *
   * Liefert `false`, wenn der Zustand danach nicht zum heutigen Tag passt (Reinit überholt/fehlgeschlagen):
   * die Aktion MUSS dann abbrechen — sonst liefe sie auf dem veralteten Vortags-Eintrag und schriebe dorthin.
   * Läuft ein anderer `_init` (Doppelklick, Login), wird dessen Ende abgewartet.
   */
  private async _ensureCurrentDay(): Promise<boolean> {
    this.todayService.refresh();
    // Lädt gerade (Login, Profilwechsel, Tageswechsel): nie auf dem Lade-Platzhalter schreiben, erst den Lauf abwarten.
    while (this._s().status === 'loading' && this._initRun !== null) await this._initRun;
    if (this._isCurrentDay()) return true;
    await this._init(this._uid(), { dayChange: true });
    // Überholt? Dann auf den neuesten Lauf warten (er setzt den endgültigen Zustand).
    while (this._initRun !== null) await this._initRun;
    this.todayService.refresh();
    return this._isCurrentDay();
  }

  /** Eintrag läuft (Starttag bleibt) oder gehört zum heutigen Tag. */
  private _isCurrentDay(): boolean {
    const e = this._s().workEntry;
    if (!!e.workStart && !e.workEnd) return true;
    return entryDayKey(e) === this.todayService.today();
  }

  private _onDayChange(day: string): void {
    const e = this._s().workEntry;
    if (!!e.workStart && !e.workEnd) {
      // Laufender Timer: nichts anfassen. Im Modus ledger nur die Basis zum neuen Bezugstag neu laden (#536, R8); der
      // offene Eintrag zählt im Backend 0 und wird weiter live mit dem Soll seines Eintragstags gerechnet.
      if (this._s().balanceMode === 'ledger') void this._reloadLedgerBase();
      return;
    }
    if (entryDayKey(e) === day && this._s().status === 'ready') return;
    void this._init(this._uid(), { dayChange: true });
  }

  // ─── Flow 1: Initialisierung ────────────────────────────────────────────────
  // Generationszähler: ein überholter Lauf (Login, Tageswechsel) darf Zustand/Timer nicht mehr verändern.
  private _init(_uid: string | null, opts: InitOpts = {}): Promise<void> {
    const run: Promise<void> = this._initInner(opts).finally(() => {
      if (this._initRun === run) this._initRun = null;
    });
    this._initRun = run;
    return run;
  }

  private async _initInner(opts: InitOpts): Promise<void> {
    const gen = ++this._initGen;
    this._stopTimer();
    // Profil dieses Laufs synchron festhalten; alle Reads gehen mit explizitem `pid`, damit nie „Eintrag A + Saldo B"
    // entsteht. Ein Profilwechsel ist nie ein stiller Tageswechsel (kein dayChange-Pfad, Ladezustand).
    const pid = this.workProfile.activeProfileId();
    const profileChanged = pid !== this._loadedProfileId;
    // Echter Profilwechsel: die Sperre gehört dem alten Profil, ein Tap im neuen darf nicht verworfen werden, nur weil
    // dort ein Write hängt. Tageswechsel/Login/Retro-Close/Resume lösen sie nie (Aktion schreibt im Profil zu Ende).
    if (profileChanged) this._resetActionLock();
    this._loadedProfileId = pid;
    this._settingsMaybeStale = this._lastObservedProfileId !== undefined && this._lastObservedProfileId !== pid;
    const dayChange = !!opts.dayChange && !profileChanged;
    // Beim stillen Tageswechsel den alten Zustand stehen lassen (kein Lade-Flackern), sonst zurücksetzen.
    if (!dayChange) this._s.set(initialState());
    this._loadOk.set(false);

    try {
      const today = new Date();

      // 1. Heutigen Eintrag laden — oder bei „Fortsetzen" den gepinnten Vortag (Fehler/ungültig: Fallback auf heute)
      let pinnedEntry: WorkEntry | null = null;
      if (opts.pinned) {
        pinnedEntry = await this._readPinned(pid, opts.pinned.id);
        if (gen !== this._initGen) return;
      }
      const workEntry = pinnedEntry
        ?? (await firstValueFrom(this.workSvc.getTodayEntry(pid)))
        ?? this.workSvc.emptyEntry(today);
      if (gen !== this._initGen) return;

      // 2. Saldo mit Modus laden (#536): legacy liefert gespeicherten Wert + lastUpdated (wie bisher zwei Aufrufe),
      // ledger den vom Backend gerechneten Saldo zum Bezugstag.
      const balance = await this.overtimeSvc.getBalance(this._balanceDate(workEntry), pid);
      if (gen !== this._initGen) return;
      const storedOvertimeMs = balance.balanceMs;
      const lastUpdateDate   = balance.lastUpdated;

      // 3. Einstellungen laden + Cache sofort befüllen (firstValueFrom = take(1), keine dauerhafte Subscription)
      const settings = await firstValueFrom(this.settingsSvc.getSettings());
      if (gen !== this._initGen) return;
      this._settingsCache = { weeklyTargetHours: settings.weeklyTargetHours, workdays: settings.workdays };

      // 4. Effektives Tagessoll berechnen
      const weeklyMs          = settings.weeklyTargetHours * 60 * 60 * 1000;
      const regularDailyMs    = settings.workdays.length > 0 ? roundMsToMinute(weeklyMs / settings.workdays.length) : 0;
      const targetDailyMs     = getEffectiveDailyTarget(entryDay(workEntry), settings.workdays, regularDailyMs);
      const isExtraDay        = targetDailyMs === 0;

      // 6. Initiales Daily Overtime berechnen
      const manualEntryMs = (workEntry.manualOvertimeMinutes ?? 0) * 60000;
      let initialDailyMs = 0;
      if (workEntry.workStart && workEntry.workEnd) {
        const breakMs    = this._totalBreakMs(workEntry.breaks, workEntry.workEnd);
        const netMs      = workEntry.workEnd.getTime() - workEntry.workStart.getTime() - breakMs;
        initialDailyMs   = netMs - targetDailyMs + manualEntryMs;
      } else if (workEntry.workStart) {
        const now        = new Date();
        const breakMs    = this._totalBreakMs(workEntry.breaks, now);
        const netMs      = now.getTime() - workEntry.workStart.getTime() - breakMs;
        initialDailyMs   = netMs - targetDailyMs + manualEntryMs;
      }

      // 7. Base-Overtime berechnen. Beim Tageswechsel ist der gespeicherte Wert die Basis: ein Vortags-Save nach
      // Mitternacht setzt `lastUpdated` auf „heute" und würde sonst den neuen Tages-Daily fälschlich abziehen.
      // Ausnahme: wurde der geladene heutige Eintrag bereits abgeschlossen UND danach gespeichert (z. B. auf einem
      // anderen Gerät), steckt sein Daily im gespeicherten Wert — dann gilt weiter die Heuristik (kein Doppelzählen).
      const dailyAlreadyStored = !!workEntry.workStart && !!workEntry.workEnd
        && !!lastUpdateDate && lastUpdateDate.getTime() >= workEntry.workEnd.getTime();
      // Fortsetzen (`pinned`) rechnet wie ein stiller Tageswechsel: Basis = gespeicherter Saldo (bei einem offenen
      // Eintrag ist `dailyAlreadyStored` immer false).
      const storedBase = dayChange || !!opts.pinned;
      // Ledger (#536, Plan 2.3): keine Heuristik, Basis = Saldo ohne den Beitrag des angezeigten Tags.
      const initialOvertimeMs = balance.mode === 'ledger'
        ? this._ledgerBase(balance, workEntry)
        : storedBase && !dailyAlreadyStored
          ? storedOvertimeMs
          : calculateInitialOvertime(storedOvertimeMs, lastUpdateDate, initialDailyMs);
      const totalOvertimeMs   = initialOvertimeMs + initialDailyMs;

      this._s.set({
        status: 'ready',
        workEntry,
        elapsedMs:        0,
        grossMs:          0,
        actualWorkMs:     null,
        totalOvertimeMs,
        initialOvertimeMs,
        dailyOvertimeMs:  initialDailyMs,
        expectedEndTime:  null,
        expectedEndTotalZero: null,
        isExtraDay,
        balanceMode: balance.mode,
      });

      this._recalculateState(workEntry, false);
      if (pinnedEntry) this._pinnedGen = gen;
      this._startTimerIfNeeded();
      this._loadOk.set(true);
    } catch {
      if (gen !== this._initGen) return;
      // Initialisierung fehlgeschlagen — leeren Zustand zeigen statt Dauerladespinner
      this._s.update(s => ({ ...s, status: 'ready' }));
    }
  }

  /**
   * Liest den gepinnten Tag frisch (Monats-Einmalabruf, Suche per `id`). Nur ein weiterhin offener, nach
   * `canResumeOpenEntry` zulässiger Eintrag wird geliefert (`date` = lokales Datum aus der `id`, wie der Close-Service);
   * Lesefehler und ungültige Einträge ergeben `null` (normaler Ladepfad für heute, kein Fehlerzustand).
   */
  private async _readPinned(pid: string, id: string): Promise<WorkEntry | null> {
    try {
      const [y, m] = id.split('-').map(Number);
      const fresh = (await this.workSvc.getEntriesForMonthOnce(y, m, pid)).find(e => e.id === id);
      if (!fresh) return null;
      const ok = canResumeOpenEntry({
        entry: fresh, now: new Date(), todayId: this.todayService.today(), todayIsEmpty: true,
      });
      return ok ? { ...fresh, date: localDateFromEntryId(id) } : null;
    } catch {
      return null;
    }
  }

  // ─── Fortsetzen eines offenen Vortags (#385) ────────────────────────────────
  /**
   * Lädt den offenen Eintrag `entry` des Profils `pid` ins Dashboard („Pinning"); der Timer läuft weiter (#372).
   * Schreibt nichts. `true` nur, wenn der Lauf wirklich gepinnt hat und nicht überholt wurde. Ablehnung (`false`,
   * Zustand unverändert): Profil nicht das geladene/aktive, heute nicht sicher leer, Regel `canResumeOpenEntry` verletzt,
   * Eintrag inzwischen beendet/älter als 24 h/nicht lesbar, überholt (Profil-/Tages-/Login-Wechsel).
   */
  async resumePastEntry(entry: WorkEntry, pid: string): Promise<boolean> {
    // Läuft eine Schreibaktion (#426), wird nicht gepinnt: ein `_init` würde ihren Zustand zurücksetzen. Zweimal geprüft:
    // sofort (kein Warten auf einen Ladelauf) und nach der Ladelücke (die Aktion kann in der Lücke begonnen haben).
    if (this._busy) return false;
    // Auf laufende Ladeläufe warten; danach läuft Prüfung bis `_init` synchron (keine Lücke bis `_initGen`++).
    while (this._initRun !== null) await this._initRun;
    if (this._busy) return false;
    this.todayService.refresh();
    if (pid !== this._loadedProfileId || pid !== this.workProfile.activeProfileId()) return false;
    if (!this.todayIsEmpty()) return false;
    if (!canResumeOpenEntry({
      entry, now: new Date(), todayId: this.todayService.today(), todayIsEmpty: this.todayIsEmpty(),
    })) return false;
    const run = this._init(this._uid(), { pinned: { id: entry.id } });
    const gen = this._initGen;
    await run;
    if (this._pinnedGen !== gen || this._initGen !== gen || this._s().workEntry.id !== entry.id) return false;
    // Ohne sofortigen Tick stünde `elapsedMs` bis zum nächsten Sekunden-Tick auf 0.
    this._tick();
    return true;
  }

  // ─── Nachträgliches Beenden eines Vortags (#385) ────────────────────────────
  /**
   * Zieht nach dem nachträglichen Beenden eines offenen Vortagseintrags (`OpenEntryCloseService`) die Saldo-Basis neu.
   * No-op, wenn das geladene Profil nicht mehr `pid` ist. Schreibt nichts (daher kein `_ensureCurrentDay`).
   * Läuft im Dashboard ein Eintrag über Mitternacht (#372), darf kein `_init` laufen (er würde den Timer verwerfen):
   * dann nur Basis erneuern. Sonst stiller Reload (`dayChange`), die Basis ist der gespeicherte Saldo.
   */
  async reloadAfterRetroClose(pid: string): Promise<void> {
    if (pid !== this._loadedProfileId) return;
    this.todayService.refresh();
    const e = this._s().workEntry;
    const runningPastDay = !!e.workStart && !e.workEnd && e.id !== this.todayService.today();
    try {
      if (runningPastDay) {
        const gen = this._initGen;
        const balance = await this.overtimeSvc.getBalance(this._balanceDate(e), pid);
        if (gen !== this._initGen || pid !== this._loadedProfileId) return;
        const base = balance.mode === 'ledger' ? this._ledgerBase(balance, this._s().workEntry) : balance.balanceMs;
        this._s.update(s => ({ ...s, initialOvertimeMs: base, balanceMode: balance.mode }));
        this._recalculateOvertime();
        return;
      }
      await this._init(this._uid(), { dayChange: true });
      // Ohne sofortigen Tick stünde `elapsedMs` bis zum nächsten Sekunden-Tick auf 0.
      if (this.isTimerRunning()) this._tick();
    } catch { /* Anzeige bleibt auf dem bisherigen Stand; der nächste Reload zieht nach */ }
  }

  // ─── Flow 2+3: Timer starten / stoppen ─────────────────────────────────────
  startOrStopTimer(): Promise<'restart-dialog' | void> {
    return this._runAction(() => this._startOrStopTimerBody(), undefined);
  }

  private async _startOrStopTimerBody(): Promise<'restart-dialog' | void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    if (!e.workStart) {
      // START
      const updated = { ...e, workStart: nowToMinute(), workEnd: undefined };
      await this._recalculateState(updated, true, ctx);
      if (this._isCurrent(ctx)) this._startTimerIfNeeded();
    } else if (!e.workEnd) {
      // STOP
      await this._stopRunning(e, ctx, { reinitAfterMidnight: true });
    } else {
      // Bereits gestoppt → Restart-Dialog nötig (Flow 5)
      return 'restart-dialog';
    }
  }

  // ─── Stop-Logik (Stop-Button und Profilwechsel, #380) ──────────────────────────────────────────────────
  /**
   * Beendet den laufenden Timer: Pflichtpausen, Eintrag und Saldo werden in das festgehaltene Profil geschrieben.
   * Wirft bei Speicherfehlern einen `DashboardSaveError`; der Zustand ist dann bereits zurückgenommen (und bei einem
   * Saldo-Fehler der Eintrag kompensiert), siehe `_recalculateState`.
   * `reinitAfterMidnight`: nach einem Lauf über Mitternacht auf den neuen Tag umschalten (Stop-Button); der Profilwechsel
   * lädt ohnehin neu und braucht das nicht.
   */
  private async _stopRunning(e: WorkEntry, ctx: ActionCtx, opts: { reinitAfterMidnight: boolean }): Promise<void> {
    this._stopTimer();
    let updated: WorkEntry = { ...e, workEnd: nowToMinute() };
    const hasRunningBreak = updated.breaks.some(b => !b.end);
    if (!hasRunningBreak && updated.type === WorkEntryType.Work) {
      updated = calculateAndApplyBreaks(updated);
    }
    // Eintrag und Saldo (einmal, #426: der frühere zweite Saldo-Write mit demselben absoluten Wert entfällt) schreibt
    // `_recalculateState` mit dem VOR dem ersten await eingefrorenen Wert und dem festgehaltenen Profil (auch nach Überholung).
    await this._recalculateState(updated, true, ctx);
    if (!opts.reinitAfterMidnight || !this._isCurrent(ctx)) return;
    // Über Mitternacht gelaufen: der Eintrag gehört zum Starttag, die Anzeige wechselt auf den neuen Tag.
    this.todayService.refresh();
    if (entryDayKey(updated) !== this.todayService.today()) {
      await this._init(this._uid(), { dayChange: true });
    }
  }

  /**
   * Guard für interaktive Profilwechsel: ohne laufenden Timer sofort `true`; sonst Bestätigung, dann Stoppen und
   * Speichern im alten Profil. `false` = Wechsel nicht durchführen.
   */
  private async _confirmSwitch(req: ProfileSwitchRequest): Promise<boolean> {
    if (!this.isTimerRunning()) return true;
    const confirm = this.injector.get(ProfileSwitchConfirmService);
    if (!(await confirm.confirmStopAndSwitch(req))) return false;
    const ok = await this.stopRunningTimerForSwitch(req.from);
    if (!ok) confirm.notifySaveFailed();
    return ok;
  }

  /**
   * Stoppt und speichert den laufenden Timer des Profils `from` vor einem Profilwechsel. `true` = es läuft nichts
   * (mehr) oder der Stop wurde gespeichert; `false` = Speichern fehlgeschlagen oder das Profil ist nicht mehr `from`.
   * Bei einem Fehler wird der Zustand zurückgesetzt und der Timer läuft weiter.
   */
  async stopRunningTimerForSwitch(from: string): Promise<boolean> {
    // Lädt gerade (Reload-Wechsel): erst abwarten, nie auf dem Lade-Platzhalter arbeiten.
    while (this._s().status === 'loading' && this._initRun !== null) await this._initRun;
    // Läuft eine Schreibaktion, deren Ende abwarten (nie rejected) und danach mit frischem Zustand stoppen (#426).
    // Zwischen dieser Schleife und `_runAction` darf KEIN `await` stehen: sonst könnte ein zweiter Stop dazwischenfahren.
    while (this._actionDone) await this._actionDone.promise;
    return this._runAction(() => this._stopRunningTimerForSwitchBody(from), false);
  }

  private async _stopRunningTimerForSwitchBody(from: string): Promise<boolean> {
    // Der Dialog war offen: das Profil kann sich nicht-interaktiv geändert haben.
    if (this._loadedProfileId !== from || this.workProfile.activeProfileId() !== from) return false;
    // Der Timer kann in der Zwischenzeit manuell gestoppt worden sein.
    if (!this.isTimerRunning()) return true;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    const snapshot = this._s();
    try {
      await this._stopRunning(e, ctx, { reinitAfterMidnight: false });
      return true;
    } catch {
      if (this._isCurrent(ctx)) {
        this._s.set(snapshot);
        this._startTimerIfNeeded();
      }
      return false;
    }
  }

  // ─── Flow 5: Restart Session ────────────────────────────────────────────────
  startNewSession(keepBreaks: boolean): Promise<void> {
    return this._runAction(() => this._startNewSessionBody(keepBreaks), undefined);
  }

  private async _startNewSessionBody(keepBreaks: boolean): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    const updated: WorkEntry = {
      ...e,
      workStart:         nowToMinute(),
      workEnd:           undefined,
      breaks:            keepBreaks ? e.breaks : [],
      isManuallyEntered: false,
    };
    await this._recalculateState(updated, true, ctx);
    if (this._isCurrent(ctx)) this._startTimerIfNeeded();
  }

  // ─── Flow 6: Pause starten/stoppen ──────────────────────────────────────────
  startOrStopBreak(): Promise<void> {
    return this._runAction(() => this._startOrStopBreakBody(), undefined);
  }

  private async _startOrStopBreakBody(): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    const runningBreak = e.breaks.find(b => !b.end);
    let updatedBreaks: Break[];

    if (runningBreak) {
      updatedBreaks = e.breaks.map(b => b.id === runningBreak.id ? { ...b, end: nowToMinute() } : b);
    } else {
      const newBreak: Break = {
        id:          crypto.randomUUID(),
        name:        `Pause ${e.breaks.length + 1}`,
        start:       nowToMinute(),
        end:         undefined,
        isAutomatic: false,
      };
      updatedBreaks = [...e.breaks, newBreak];
    }
    await this._recalculateState({ ...e, breaks: updatedBreaks }, true, ctx);
  }

  // ─── Flow 7: Manuelle Startzeit ──────────────────────────────────────────────
  setManualStartTime(timeStr: string): Promise<void> {
    return this._runAction(() => this._setManualStartTimeBody(timeStr), undefined);
  }

  private async _setManualStartTimeBody(timeStr: string): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    let updated: WorkEntry = { ...e, workStart: this._parseTime(entryDay(e), timeStr) };
    const hasRunning = updated.breaks.some(b => !b.end);
    if (updated.workStart && updated.workEnd && !hasRunning && updated.type === WorkEntryType.Work) {
      updated = calculateAndApplyBreaks(updated);
    }
    await this._recalculateState(updated, true, ctx);
    if (this._isCurrent(ctx)) this._startTimerIfNeeded();
  }

  // ─── Flow 8: Manuelle Endzeit ─────────────────────────────────────────────
  setManualEndTime(timeStr: string): Promise<void> {
    return this._runAction(() => this._setManualEndTimeBody(timeStr), undefined);
  }

  private async _setManualEndTimeBody(timeStr: string): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    let updated: WorkEntry = { ...e, workEnd: this._parseTime(entryDay(e), timeStr) };
    const hasRunning = updated.breaks.some(b => !b.end);
    if (updated.workStart && updated.workEnd && !hasRunning && updated.type === WorkEntryType.Work) {
      updated = calculateAndApplyBreaks(updated);
    }
    await this._recalculateState(updated, true, ctx);
  }

  clearEndTime(): Promise<void> {
    return this._runAction(() => this._clearEndTimeBody(), undefined);
  }

  private async _clearEndTimeBody(): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    const updated = { ...e, workEnd: undefined };
    await this._recalculateState(updated, true, ctx);
    if (this._isCurrent(ctx)) this._startTimerIfNeeded();
  }

  // ─── Home-Office-Flag (#277) ───────────────────────────────────────────────
  /**
   * Schaltet das Home-Office-Flag des angezeigten Eintrags. Ohne `workStart` gibt es noch keinen Eintrag: dann nur
   * Zustand, das Flag wird mit dem nächsten Speichern (Start) mitgeschrieben; so entsteht kein Tag ohne Zeiten.
   */
  setHomeOffice(value: boolean): Promise<void> {
    return this._runAction(() => this._setHomeOfficeBody(value), undefined);
  }

  private async _setHomeOfficeBody(value: boolean): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    const updated: WorkEntry = { ...e, isHomeOffice: value };
    if (!e.workStart) {
      this._s.update(s => ({ ...s, workEntry: updated }));
      return;
    }
    await this._recalculateState(updated, true, ctx);
  }

  /**
   * Setzt die Arbeitsorte des angezeigten Eintrags (#526, Muster `setHomeOffice`): ohne `workStart` nur Zustand (wird mit
   * dem Start mitgeschrieben, kein Tag ohne Zeiten), sonst Speichern. Die Liste wird wie im Backend bereinigt.
   */
  setWorkLocations(locations: readonly string[]): Promise<void> {
    return this._runAction(() => this._setWorkLocationsBody(locations), undefined);
  }

  private async _setWorkLocationsBody(locations: readonly string[]): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    const updated: WorkEntry = { ...e, workLocations: normalizeWorkLocations(locations) };
    if (!e.workStart) {
      this._s.update(s => ({ ...s, workEntry: updated }));
      return;
    }
    await this._recalculateState(updated, true, ctx);
  }

  // ─── Flow 9: Pause bearbeiten ─────────────────────────────────────────────
  updateBreak(updated: Break): Promise<void> {
    return this._runAction(() => this._updateBreakBody(updated), undefined);
  }

  private async _updateBreakBody(updated: Break): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    const normalized: Break = {
      ...updated,
      start: roundToMinute(updated.start),
      end:   updated.end ? roundToMinute(updated.end) : undefined,
    };
    const breaks = e.breaks.map(b => b.id === updated.id ? normalized : b);
    await this._recalculateState({ ...e, breaks }, true, ctx);
  }

  // ─── Flow 10: Pause löschen ───────────────────────────────────────────────
  deleteBreak(id: string): Promise<void> {
    return this._runAction(() => this._deleteBreakBody(id), undefined);
  }

  private async _deleteBreakBody(id: string): Promise<void> {
    if (!(await this._ensureCurrentDay())) return;
    const e = this._s().workEntry;
    const ctx = this._ctx();
    const breaks = e.breaks.filter(b => b.id !== id);
    await this._recalculateState({ ...e, breaks }, true, ctx);
  }

  // ─── Flow 12: Überstunden manuell anpassen ────────────────────────────────
  // newBaseMs = Basis-Bilanz aus Vortagen (NICHT inkl. heutiger Daily-Overtime).
  /**
   * `profileId` (#380): Profil, dessen Saldo der Nutzer gesehen hat (Settings-Seite). Ohne Argument gilt das geladene
   * Profil. Geschrieben wird immer in dieses Profil; der Dashboard-Zustand ändert sich nur, wenn es das geladene ist.
   */
  async updateInitialOvertime(newBaseMs: number, profileId?: string): Promise<void> {
    const target = profileId ?? this._loadedProfileId;
    // Ledger (#536): das Backend wendet ein PUT nicht an; die Anpassung kommt als Korrekturbuchung (W4). Kein Write.
    if (target === this._loadedProfileId && this._s().balanceMode === 'ledger') return;
    if (target === this._loadedProfileId) {
      const daily = this._s().dailyOvertimeMs ?? 0;
      this._s.update(s => ({
        ...s,
        initialOvertimeMs: newBaseMs,
        totalOvertimeMs:   newBaseMs + daily,
      }));
    }
    // Nur minutes speichern — kein lastUpdated-Update.
    // So behandelt _init den Wert beim nächsten Load als Basis, nicht als heutigen Total.
    await this.overtimeSvc.saveOvertime(newBaseMs, target);
  }

  // ─── Korrekturbuchung (#536, W4) ──────────────────────────────────────────

  /** Profil der angezeigten Daten (für „Saldo anpassen“: dorthin wird gebucht). */
  get loadedProfileId(): string {
    return this._loadedProfileId;
  }

  /**
   * Übernimmt den Saldo aus der Antwort einer Korrekturbuchung (F8, kein erneuter Abruf), nur für das geladene Profil im
   * Ledger. Passt der Bezugstag der Antwort nicht zum angezeigten Eintrag, wird zum eigenen Bezugstag nachgeladen.
   */
  applyLedgerBalance(balance: OvertimeBalance, profileId: string): void {
    if (profileId !== this._loadedProfileId || balance.mode !== 'ledger') return;
    if (this._s().balanceMode !== 'ledger') return;
    const entry = this._s().workEntry;
    if (balance.date !== this._balanceDate(entry)) {
      void this._reloadLedgerBase();
      return;
    }
    this._applyBase(this._ledgerBase(balance, entry));
  }

  /** Lädt den Saldo des geladenen Profils neu (nach dem Löschen einer Korrektur); no-op für andere Profile oder legacy. */
  async refreshLedgerBalance(profileId: string): Promise<void> {
    if (profileId !== this._loadedProfileId || this._s().balanceMode !== 'ledger') return;
    await this._reloadLedgerBase();
  }

  // ─── Timer Internals ──────────────────────────────────────────────────────
  private _startTimerIfNeeded(): void {
    const e = this._s().workEntry;
    if (!e.workStart || e.workEnd) return;

    this._stopTimer();
    this._autoSaveTick = 0;

    const sub = interval(1000).pipe(takeUntilDestroyed(this.destroyRef));
    const subscription = sub.subscribe(() => {
      this._tick();
      this._autoSaveTick++;
      // Nie während einer Aktion oder eines laufenden Autosaves; der Zähler bleibt dann stehen (>= 30) und der nächste
      // Tick versucht es erneut (kein 30-s-Loch).
      if (this._autoSaveTick >= 30 && !this._busy && this._autoSaveRun === null) {
        this._autoSaveTick = 0;
        const run: Promise<void> = this._autoSave().finally(() => {
          if (this._autoSaveRun === run) this._autoSaveRun = null;
        });
        this._autoSaveRun = run;
      }
    });
    this._timerUnsub = () => subscription.unsubscribe();
  }

  private _stopTimer(): void {
    this._timerUnsub?.();
    this._timerUnsub = null;
  }

  private _tick(): void {
    const e = this._s().workEntry;
    if (!e.workStart || e.workEnd) return;
    this.todayService.refresh(); // Standby-Härtung: Tageswechsel auch ohne feuernden Mitternachts-Timer erkennen
    const now    = new Date();
    const breakMs = this._totalBreakMs(e.breaks, now);
    const elapsed = now.getTime() - e.workStart.getTime() - breakMs;
    const gross   = now.getTime() - e.workStart.getTime();
    this._s.update(s => ({ ...s, elapsedMs: elapsed, grossMs: gross }));
    this._recalculateOvertime();
  }

  private async _autoSave(): Promise<void> {
    // Synchron aus dem aktuellen Zustand; `_init` stoppt den Timer vor jedem Zustandswechsel, ein Autosave
    // kann daher nie mit einem überholten Eintrag laufen. Das Profil ist explizit das geladene (#380): im
    // Lag-Fenster eines Profilwechsels (Signal neu, Reinit noch nicht gelaufen) gehört der Eintrag noch dorthin.
    const entry = this._s().workEntry;
    if (!entry.workStart) return;
    try {
      await withTimeout(this.workSvc.saveEntry(entry, this._loadedProfileId), this._writeTimeoutMs);
    } catch { /* silent */ }
  }

  // ─── Overtime Calculation ─────────────────────────────────────────────────
  private _recalculateOvertime(): void {
    const e = this._s().workEntry;
    if (!e.workStart) return;

    const settings  = this._currentSettings();
    const targetMs  = this._targetDailyMs(settings, entryDay(e));
    const manualMs  = (e.manualOvertimeMinutes ?? 0) * 60000;
    const end       = e.workEnd ?? new Date(); // gestoppt: workEnd, nie "jetzt" (#390)
    const breakMs   = this._totalBreakMs(e.breaks, end);
    const elapsed   = end.getTime() - e.workStart.getTime() - breakMs;
    const daily     = elapsed - targetMs + manualMs;
    const base      = this._s().initialOvertimeMs ?? 0;
    const total     = base + daily;

    const expectedEnd          = this._calcExpectedEnd(e.workStart, targetMs, this._totalBreakMs(e.breaks, end));
    const remainingForZero     = Math.max(0, targetMs - base - manualMs);
    const expectedEndTotalZero = this._calcExpectedEnd(e.workStart, remainingForZero, this._totalBreakMs(e.breaks, end));

    this._s.update(s => ({
      ...s,
      dailyOvertimeMs:      daily,
      totalOvertimeMs:      total,
      expectedEndTime:      expectedEnd,
      expectedEndTotalZero,
      isExtraDay:           targetMs === 0,
    }));
  }

  private _calcExpectedEnd(workStart: Date, targetMs: number, currentBreakMs: number): Date | null {
    if (targetMs <= 0) return workStart;
    let projected = new Date(workStart.getTime() + targetMs + currentBreakMs);

    // Iterativ — wie Flutter (max 2 Iterationen für 6h/9h Sprünge)
    for (let i = 0; i < 2; i++) {
      const gross = projected.getTime() - workStart.getTime();
      let required = 0;
      if (gross >= 9 * 60 * 60 * 1000) required = 45 * 60 * 1000;
      else if (gross >= 6 * 60 * 60 * 1000) required = 30 * 60 * 1000;
      const missing = required - currentBreakMs;
      if (missing > 0) {
        currentBreakMs += missing;
        projected = new Date(workStart.getTime() + targetMs + currentBreakMs);
      } else break;
    }
    return projected;
  }

  // ─── State + Save ─────────────────────────────────────────────────────────
  /**
   * Setzt den Zustand und speichert optional. Liefert den (vor dem ersten `await` eingefrorenen) Gesamtsaldo.
   * Alle Writes gehen mit den festgehaltenen Werten explizit an `ctx.pid`, auch wenn das Profil währenddessen wechselt.
   */
  private async _recalculateState(entry: WorkEntry, save: boolean, ctx?: ActionCtx): Promise<number | null> {
    let actualWorkMs: number | null = null;
    let dailyMs: number | null = null;
    let totalMs = this._s().totalOvertimeMs;
    let grossMs: number | null = null;

    if (entry.workStart && entry.workEnd) {
      grossMs      = entry.workEnd.getTime() - entry.workStart.getTime();
      const breaks = this._totalBreakMs(entry.breaks, entry.workEnd);
      actualWorkMs = grossMs - breaks;
      const settings  = this._currentSettings();
      const targetMs  = this._targetDailyMs(settings, entryDay(entry));
      const manualMs  = (entry.manualOvertimeMinutes ?? 0) * 60000;
      dailyMs    = actualWorkMs - targetMs + manualMs;
      const base = this._s().initialOvertimeMs ?? 0;
      totalMs    = base + dailyMs;
    }

    this._s.update(s => ({
      ...s,
      workEntry:      entry,
      actualWorkMs,
      grossMs:        grossMs ?? s.grossMs,
      dailyOvertimeMs: dailyMs,
      totalOvertimeMs: totalMs,
      isExtraDay:     dailyMs !== null ? this._targetDailyMs(this._currentSettings(), entryDay(entry)) === 0 : s.isExtraDay,
    }));

    if (save) {
      const pid = ctx?.pid ?? this._loadedProfileId;
      // Ledger (#536): kein Saldo-Write; nach dem Eintrag lädt das Dashboard den Saldo neu (Plan 2.3).
      const ledger = (ctx?.beforeState ?? this._s()).balanceMode === 'ledger';
      const hasSaldoBlock = !!entry.workEnd && actualWorkMs !== null && totalMs !== null;
      if (!hasSaldoBlock || !ctx) {
        // Aktionen ohne Saldo-Block (Start, Pause, Ende löschen, Neue Session): optimistisch, ein Fehler wird unverändert
        // weitergereicht (kein Rollback, kein DashboardSaveError).
        await withTimeout(this.workSvc.saveEntry(entry, pid), this._writeTimeoutMs);
      } else {
        // Aktion mit Saldo-Block: der Zustand ist optimistisch gesetzt; scheitert ein Write, wird er zurückgenommen.
        try {
          await withTimeout(this.workSvc.saveEntry(entry, pid), this._writeTimeoutMs);
        } catch (e) {
          // Nichts geschrieben: kein Saldo, keine Kompensation.
          this._rollback(ctx);
          throw new DashboardSaveError(e);
        }
        if (!ledger) {
          try {
            await this._saveOvertime(pid, totalMs);
          } catch (e) {
            // Eintrag liegt neu vor, der Saldo nicht: Anzeige zurück (synchron, vor dem nächsten await), dann den
            // Eintrag best-effort auf den Vorzustand zurückschreiben (nie `lastUpdated`).
            this._rollback(ctx);
            await this._compensateEntry(ctx);
            throw new DashboardSaveError(e);
          }
        }
      }
      if (ledger && ctx) await this._refreshLedgerBase(ctx, entry);
    }
    return totalMs;
  }

  // ─── Saldo im Modus ledger (#536, Plan 2.3) ───────────────────────────────
  /**
   * Bezugstag für den Saldo-Abruf: ein laufender Eintrag (auch ein Vortag über Mitternacht, #372/#385) zählt im Backend 0,
   * Bezugstag ist heute (frischer lokaler Kalendertag). Sonst der Tag des angezeigten Eintrags: nach dem Beenden eines
   * Vortags enthält der Saldo von heute diesen Tag schon, die Basis muss ihn abziehen (R2).
   */
  private _balanceDate(entry: WorkEntry): string {
    if (entry.workStart && !entry.workEnd) return toDateKey(new Date());
    return entryDayKey(entry);
  }

  /** Basis = Saldo ohne den Beitrag des angezeigten Tags; der Tag selbst kommt live dazu (R2). */
  private _ledgerBase(balance: OvertimeBalance, entry: WorkEntry): number {
    return balance.balanceMs - (entryDayKey(entry) === balance.date ? balance.referenceDayMs : 0);
  }

  /** Setzt die Basis und rechnet den Gesamtsaldo neu (laufend oder beendet: live; ohne Start: Basis). */
  private _applyBase(base: number): void {
    this._s.update(s => ({ ...s, initialOvertimeMs: base }));
    if (this._s().workEntry.workStart) this._recalculateOvertime();
    else this._s.update(s => ({ ...s, totalOvertimeMs: base + (s.dailyOvertimeMs ?? 0) }));
  }

  /**
   * Nach einem gespeicherten Eintrag den Saldo vom Backend übernehmen (Plan 2.3: optimistisch steht schon Basis +
   * lokaler Tagesanteil). Fehler/Timeout: der optimistische Wert bleibt. Überholt (Profil-/Tageswechsel, Reinit): nichts.
   */
  private async _refreshLedgerBase(ctx: ActionCtx, entry: WorkEntry): Promise<void> {
    try {
      const balance = await withTimeout(
        this.overtimeSvc.getBalance(this._balanceDate(entry), ctx.pid), this._writeTimeoutMs,
      );
      if (!this._isCurrent(ctx) || balance.mode !== 'ledger') return;
      this._applyBase(this._ledgerBase(balance, this._s().workEntry));
    } catch { /* optimistischer Wert bleibt */ }
  }

  /** Tageswechsel mit laufendem Timer (ledger): Basis zum neuen Bezugstag, ohne `_init` (würde den Timer verwerfen). */
  private async _reloadLedgerBase(): Promise<void> {
    const gen = this._initGen;
    const pid = this._loadedProfileId;
    try {
      const balance = await this.overtimeSvc.getBalance(this._balanceDate(this._s().workEntry), pid);
      if (gen !== this._initGen || pid !== this._loadedProfileId || balance.mode !== 'ledger') return;
      this._applyBase(this._ledgerBase(balance, this._s().workEntry));
    } catch { /* Anzeige bleibt */ }
  }

  /**
   * Nimmt den optimistisch gesetzten Zustand zurück (nur wenn die Aktion nicht überholt wurde: bei einem Profil-/Reinit-
   * Wechsel gehört der Zustand schon dem neuen Lauf). Die Rechnung läuft gegen den aktuellen Einstellungs-Cache, ein
   * laufender Eintrag bekommt seinen Timer zurück.
   */
  private _rollback(ctx: ActionCtx): void {
    if (!this._isCurrent(ctx)) return;
    this._s.set(ctx.beforeState);
    this._recalculateOvertime();
    this._startTimerIfNeeded();
  }

  /**
   * Schreibt den Vorzustand des Eintrags best-effort zurück (30-s-Timeout, Fehler still: der Aufrufer meldet den
   * ursprünglichen Saldo-Fehler). Läuft über `ctx.pid`, auch nach einem Profilwechsel. `lastUpdated` bleibt unberührt.
   * Misslingt auch das (Doppelfehler), heilt bei einem laufenden Eintrag der Autosave, sonst die nächste Aktion.
   */
  private async _compensateEntry(ctx: ActionCtx): Promise<void> {
    try {
      await withTimeout(this.workSvc.saveEntry(ctx.beforeState.workEntry, ctx.pid), this._writeTimeoutMs);
    } catch { /* best effort */ }
  }

  /**
   * Schreibt den Saldo in das festgehaltene Profil, mit dem übergebenen (nicht nach einem `await` neu gelesenen) Wert.
   * Saldo und `lastUpdated` sind EIN Write-Block mit 30-s-Timeout. Nach dem Timeout holt die weiterlaufende Schließung
   * `saveLastUpdateDate` nicht mehr nach; ein bereits gesendeter Saldo ist nicht abbrechbar („unbekannter Ausgang“,
   * Wiederholen überschreibt ihn, der Saldo ist absolut).
   */
  private async _saveOvertime(pid: string, ms: number | null): Promise<void> {
    if (ms === null) return;
    let timedOut = false;
    try {
      await withTimeout((async () => {
        await this.overtimeSvc.saveOvertime(ms, pid);
        if (!timedOut) await this.overtimeSvc.saveLastUpdateDate(new Date());
      })(), this._writeTimeoutMs);
    } catch (e) {
      timedOut = true;
      throw e;
    }
  }

  /** Läuft noch derselbe Zustand wie zum Aktionsbeginn (kein Profil-/Reinit-Überholer)? */
  private _isCurrent(ctx: ActionCtx): boolean {
    return ctx.gen === this._initGen;
  }

  // ─── Settings Cache (from Observable) ─────────────────────────────────────
  private _settingsCache: { weeklyTargetHours: number; workdays: number[] } = {
    weeklyTargetHours: 40,
    workdays: [1, 2, 3, 4, 5],
  };

  private _currentSettings() {
    return this._settingsCache;
  }

  /** Tagessoll für das Eintragsdatum (nicht für „jetzt"): ein über Mitternacht laufender Eintrag behält sein Soll (#372). */
  private _targetDailyMs(settings: { weeklyTargetHours: number; workdays: number[] }, forDate: Date): number {
    if (settings.workdays.length === 0) return 0;
    const weeklyMs    = settings.weeklyTargetHours * 3600000;
    const regularMs   = roundMsToMinute(weeklyMs / settings.workdays.length);
    return getEffectiveDailyTarget(forDate, settings.workdays, regularMs);
  }

  // ─── Helpers ─────────────────────────────────────────────────────────────
  private _totalBreakMs(breaks: Break[], until: Date): number {
    return breaks.reduce((sum, b) => {
      if (b.start > until) return sum;
      const end = b.end ?? until;
      return sum + Math.max(0, end.getTime() - b.start.getTime());
    }, 0);
  }

  private _parseTime(base: Date, timeStr: string): Date {
    const [h, m] = timeStr.split(':').map(Number);
    return new Date(base.getFullYear(), base.getMonth(), base.getDate(), h, m, 0, 0);
  }
}

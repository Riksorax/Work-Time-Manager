import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/core/utils/logger.dart';
import 'package:flutter_work_time/core/utils/network_error.dart';
import 'package:flutter_work_time/core/utils/startup_timer.dart';
import 'package:flutter_work_time/core/utils/time_precision.dart';

import '../../core/providers/app_review_provider.dart';
import '../../core/providers/clock_provider.dart';
import '../../core/providers/providers.dart';
import '../../core/providers/today_provider.dart';
import '../../domain/entities/break_entity.dart';
import '../../domain/entities/overtime_balance.dart';
import '../../domain/entities/overtime_freshness.dart';
import '../../domain/entities/work_entry_entity.dart';
import '../../domain/entities/work_profile_entity.dart';
import '../../domain/repositories/overtime_repository.dart';
import '../../domain/repositories/settings_repository.dart';
import '../../domain/repositories/work_repository.dart';
import '../../domain/services/break_calculator_service.dart';
import '../../domain/usecases/save_work_entry.dart';
import '../../domain/utils/entry_day.dart';
import '../../domain/utils/overtime_utils.dart';
import '../../domain/utils/overtime_warning_utils.dart';
import '../../domain/utils/timer_action.dart';
import '../../domain/utils/work_locations.dart';
import '../../l10n/app_localizations.dart';
import '../state/dashboard_state.dart';

/// Zum Aktionsbeginn festgehaltene Abhängigkeiten einer Schreibaktion (#388).
///
/// Ein Profilwechsel invalidiert Repos und UseCases; löst eine Aktion sie erst
/// nach einem `await` per `ref.read` auf, landet der Write im neuen Profil. Die
/// Repos sind an ihr Profil gebunden, also schreibt die Aktion Eintrag **und**
/// Saldo über diese Objekte immer in das Profil des Aktionsbeginns. [gen] ist
/// der `_initGen` zu diesem Zeitpunkt (Überholungsprüfung). [before] ist der
/// Eintrag vor der Aktion (Vorzustand für die Kompensation, #412); er wird
/// synchron festgehalten, weil manche Aktionen (`startOrStopBreak`) danach noch
/// ein `await` haben.
class _ActionCtx {
  const _ActionCtx({
    required this.gen,
    required this.saveWorkEntry,
    required this.overtimeRepository,
    required this.settingsRepository,
    required this.now,
    required this.before,
    required this.ledger,
  });

  final int gen;
  final SaveWorkEntry saveWorkEntry;
  final OvertimeRepository overtimeRepository;
  final SettingsRepository settingsRepository;
  final DateTime Function() now;
  final WorkEntryEntity before;

  /// Saldo-Modus `ledger` zum Aktionsbeginn (#536): kein Saldo-Write, nach
  /// einem Eintrag mit Ende lädt das Dashboard den Saldo neu.
  final bool ledger;
}

class DashboardViewModel extends Notifier<DashboardState> {
  Timer? _timer;
  Timer? _autoSaveTimer;
  int _tickCounter = 0;

  /// Generationszähler: jeder `_init` erhöht ihn; ein überholter Lauf (oder
  /// einer nach Dispose) verwirft sein Ergebnis (#379).
  int _initGen = 0;

  /// Der zuletzt gestartete Ladelauf (Aktionen warten darauf, siehe
  /// [_ensureCurrentDay]).
  Future<void>? _initRun;

  /// Ob der letzte `_init` erfolgreich war. Ohne erfolgreichen Ladevorgang ist
  /// `state.workEntry` nur ein Platzhalter und darf nie gespeichert werden.
  bool _loadedOk = false;

  /// Reentranz-Sperre der Schreibaktionen (#413): läuft eine Aktion, werden
  /// weitere still verworfen (siehe [_runAction]).
  bool _busy = false;

  /// Besitzer des Flags: nur die Aktion mit dem aktuellen Token gibt es frei.
  /// Ein Rebuild (Profilwechsel) vergibt ein neues Token, damit eine alte,
  /// spät endende Aktion das Flag einer neuen nicht löscht.
  Object _actionToken = Object();

  /// Wird beendet, wenn die laufende Aktion fertig oder überholt ist (nie mit
  /// Fehler). [stopRunningForSwitch] wartet darauf.
  Completer<void>? _actionDone;

  /// Der laufende Autosave (Aktionen warten darauf, damit er den frischen
  /// Eintrag nie überholt; siehe [_runAction]). Räumt sich bei Identität ab.
  Future<void>? _autoSaveRun;

  /// Obergrenze je Write-Block: ein nie zurückkehrender Write sperrt das
  /// Dashboard höchstens so lange (#413).
  static const _writeTimeout = Duration(seconds: 30);

  /// Die aktuelle Zeit aus [clockProvider] (Tests injizieren eine Fake-Uhr).
  DateTime _now() => ref.read(clockProvider)();

  static bool _isRunning(WorkEntryEntity e) =>
      e.workStart != null && e.workEnd == null;

  static bool _hasOpenBreak(WorkEntryEntity e) =>
      e.breaks.any((b) => b.end == null);

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  @override
  DashboardState build() {
    // Watch dependencies to trigger rebuild on updates (e.g. Auth change)
    ref.watch(getTodayWorkEntryUseCaseProvider);
    ref.watch(getOvertimeUseCaseProvider);
    ref.watch(settingsRepositoryProvider);

    _loadedOk = false;
    // Profilwechsel/Rebuild: eine alte Aktion besitzt das Flag nicht mehr.
    _busy = false;
    _actionToken = Object();
    _actionDone = null;
    _autoSaveRun = null;
    ref.listen<DateTime>(todayProvider, (previous, next) {
      if (previous != next) _onDayChange();
    });
    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
      _autoSaveTimer?.cancel();
      _autoSaveTimer = null;
      _initGen++;
      final done = _actionDone;
      if (done != null && !done.isCompleted) done.complete();
    });

    // Start initial load
    Future.microtask(() => _init());
    return DashboardState.initial(now: _now());
  }

  /// Tageswechsel: ein laufender Eintrag bleibt unverändert am Starttag, ein
  /// gestoppter oder leerer Eintrag schaltet still auf den neuen Tag.
  void _onDayChange() {
    if (!ref.mounted) return;
    if (_isRunning(state.workEntry)) {
      // Laufender Timer: nichts anfassen. Im Modus ledger nur die Basis zum
      // neuen Bezugstag nachladen (#536, R8); der offene Eintrag zählt im
      // Backend 0 und läuft live mit dem Soll seines Eintragstags weiter.
      if (state.balanceMode == OvertimeMode.ledger) {
        unawaited(_reloadLedgerBase());
      }
      return;
    }
    unawaited(_init(dayChange: true));
  }

  /// Lädt das Dashboard neu, nachdem ein offener Eintrag vor heute nachträglich
  /// beendet wurde (#385): der Saldo im Repository enthält dann dessen Delta,
  /// `initialOvertime` muss es als Basis übernehmen (sonst überschreibt der
  /// nächste Stop das Delta). Läuft im Dashboard gerade ein Vortag über
  /// Mitternacht, bleibt er unangetastet; nur die Saldo-Basis wird erneuert.
  Future<void> reloadAfterRetroClose() async {
    if (!ref.mounted) return;
    final entry = state.workEntry;
    if (_isRunning(entry) && entryDay(entry) != _dayOf(_now())) {
      final gen = _initGen;
      final balance = await ref
          .read(overtimeRepositoryProvider)
          .loadBalance(_balanceDate(entry));
      if (gen != _initGen || !ref.mounted) return;
      // Legacy: der gespeicherte Saldo enthält das Delta des beendeten
      // Vortags; ledger: Saldo vom Backend (der laufende Tag zählt dort 0).
      state = state.copyWith(
        initialOvertime: balance.isLedger
            ? balance.ledgerBase(entryDay(state.workEntry))
            : balance.balance,
        balanceMode: balance.mode,
      );
      _recalculateOvertime();
      return;
    }
    await _init(dayChange: true);
  }

  /// Setzt einen offenen Vortag ([entry]) als laufenden Dashboard-Eintrag fort
  /// (#385 PR 1b, "Pinning"). `true` = gepinnt, der Timer läuft.
  ///
  /// Zulässig nur bei fertig geladenem Dashboard, leerem heutigen Tag
  /// (`type == work`, kein Start) und [canResumeOpenEntry]. Prüfung und `_init`
  /// laufen ohne `await` dazwischen. Der Eintrag wird frisch gelesen (siehe
  /// `_load`); ist er inzwischen beendet oder gelöscht, wird nicht gepinnt.
  /// Schreibt selbst nichts (erst Autosave/Stop), braucht also keinen
  /// [_ActionCtx]; Überholung (Profilwechsel) läuft über `_initGen`.
  Future<bool> resumePastEntry(WorkEntryEntity entry) async {
    if (!ref.mounted) return false;
    // Läuft eine Schreibaktion (z. B. ein Start-Tap in der Ladelücke), wird
    // nicht gepinnt (#413): Prüfung vor und nach dem Warten auf den Ladelauf.
    if (_busy) return false;
    final pending = _initRun;
    if (pending != null) await pending;
    if (!ref.mounted) return false;
    if (_busy) return false;

    // Ab hier synchron bis `_init` (kein Start-Tap kann dazwischen laufen).
    final now = _now();
    final today = state.workEntry;
    final todayIsEmpty = _loadedOk &&
        !state.isLoading &&
        entryDay(today) == _dayOf(now) &&
        today.type == WorkEntryType.work &&
        today.workStart == null;
    if (!canResumeOpenEntry(
        entry: entry, now: now, todayIsEmpty: todayIsEmpty)) {
      return false;
    }

    state = state.copyWith(isLoading: true);
    final run = _init(dayChange: true, pinnedDate: entryDay(entry));
    final gen = _initGen;
    await run;
    if (gen != _initGen || !ref.mounted) return false;
    return _loadedOk &&
        _isRunning(state.workEntry) &&
        entryDay(state.workEntry) == entryDay(entry);
  }

  Future<void> _init({bool dayChange = false, DateTime? pinnedDate}) {
    if (!ref.mounted) return Future.value();
    final gen = ++_initGen;
    final run = _load(gen, dayChange, pinnedDate: pinnedDate);
    _initRun = run;
    return run;
  }

  /// Mit [pinnedDate] wird statt "heute" der (frisch gelesene) offene Eintrag
  /// dieses Tages geladen (Fortsetzen, #385); ist er nicht mehr offen, fällt
  /// der Lauf auf den heutigen Tag zurück.
  Future<void> _load(int gen, bool dayChange, {DateTime? pinnedDate}) async {
    bool stale() => gen != _initGen || !ref.mounted;
    // Startzeit-Messung (#596): ein Ladelauf vor dem ersten Auth-Wert nutzt
    // noch die lokalen Repositories und zählt nicht als "Dashboard zeigt
    // Daten"; erst der Lauf danach gibt die Zusammenfassung aus.
    final startup = StartupTimer.instance;
    final tag = startup.authKnown ? 'dash' : 'dash_preauth';
    startup.mark('${tag}_start');
    try {
      logger.i('[Dashboard] Initialisiere Dashboard...');
      final getTodayWorkEntry = ref.read(getTodayWorkEntryUseCaseProvider);
      final overtimeRepository = ref.read(overtimeRepositoryProvider);
      final pinnedRepository =
          pinnedDate == null ? null : ref.read(workRepositoryProvider);

      WorkEntryEntity? pinned;
      if (pinnedRepository != null) {
        final fresh = await pinnedRepository.getWorkEntry(pinnedDate!);
        if (stale()) return;
        if (fresh.type == WorkEntryType.work && _isRunning(fresh)) {
          pinned = fresh;
        }
      }
      final workEntry = pinned ?? await getTodayWorkEntry.call();
      if (stale()) return;
      // Ohne Netz liefert das Repository den gemerkten Stand (#580): nur
      // anzeigen, Eingaben bleiben gesperrt wie in #573.
      final entryRead = _entriesReadOf(() =>
          pinnedRepository != null && pinned != null
              ? pinnedRepository
              : getTodayWorkEntry.repository);
      final entryCached = entryRead.freshness == OvertimeFreshness.cached;
      startup.mark('${tag}_entry');
      // Saldo mit Modus in einem Abruf (#536; #596 K2): legacy liefert den
      // gespeicherten Wert plus `lastUpdated` (bisher zwei Aufrufe), ledger
      // den vom Backend gerechneten Saldo zum Bezugstag.
      final balance =
          await overtimeRepository.loadBalance(_balanceDate(workEntry));
      if (stale()) return;
      startup.mark('${tag}_balance');
      final storedOvertime = balance.balance;
      final lastUpdateDate = balance.lastUpdated;

      // Berechne dailyOvertime für den initialen Stand. Manuelle Überstunden
      // gehören dazu (#538): derselbe Tagesanteil wie beim Schreiben, sonst
      // wandert die Basis bei `lastUpdated == heute` bei jedem Laden.
      final targetDailyHours =
          _getEffectiveTargetDailyHours(entryDay(workEntry));
      final isExtraDay = targetDailyHours == Duration.zero;
      final manualOvertime = manualOvertimeOf(workEntry);
      Duration initialDailyOvertime = Duration.zero;

      if (workEntry.workStart != null && workEntry.workEnd != null) {
        // Wenn der Tag bereits abgeschlossen ist, berechne Overtime basierend auf dem Eintrag
        final breakDuration = workEntry.breaks.fold<Duration>(
          Duration.zero,
          (previousValue, element) =>
              previousValue +
              (element.end?.difference(element.start) ?? Duration.zero),
        );
        final actualWorkDuration =
            workEntry.workEnd!.difference(workEntry.workStart!) - breakDuration;
        initialDailyOvertime =
            actualWorkDuration - targetDailyHours + manualOvertime;
      } else if (workEntry.workStart != null) {
        // Laufender Tag -> Overtime wird im Timer berechnet.
        // Um initialOvertime (Basis) korrekt wiederherzustellen, müssen wir den aktuellen "Tagesfortschritt" vom gespeicherten Gesamtwert abziehen.
        final now = _now();

        // Berechne aktuelle Pausenzeit
        final breakDuration = _calculateTotalBreakDuration(now, workEntry);

        // Berechne aktuelle Arbeitszeit (Brutto - Pause)
        final elapsedTime =
            now.difference(workEntry.workStart!) - breakDuration;

        // Aktueller Überstunden-Stand für heute (wird meist negativ sein, da Tag noch läuft)
        initialDailyOvertime = elapsedTime - targetDailyHours + manualOvertime;
      }

      Duration initialOvertime;
      if (balance.isLedger) {
        // Ledger (#536, Plan 2.3): keine Heuristik. Basis = Saldo ohne den
        // Beitrag des angezeigten Tags; der Tag kommt live dazu (R2).
        initialOvertime = balance.ledgerBase(entryDay(workEntry));
      } else if (dayChange) {
        // Tageswechsel: storedOvertime ist die Basis (Stand bis gestern).
        // Ausnahme: der neue Eintrag ist schon abgeschlossen und sein Anteil
        // wurde nach seinem Ende gespeichert.
        final dailyAlreadyStored = workEntry.workStart != null &&
            workEntry.workEnd != null &&
            lastUpdateDate != null &&
            !lastUpdateDate.isBefore(workEntry.workEnd!);
        initialOvertime = dailyAlreadyStored
            ? storedOvertime - initialDailyOvertime
            : storedOvertime;
      } else if (lastUpdateDate != null &&
          DateUtils.isSameDay(lastUpdateDate, _now())) {
        // Wenn das Update heute war, beinhaltet storedOvertime bereits den heutigen Tag.
        // Wir müssen den heutigen Anteil abziehen, um die Basis (Start des Tages) zu bekommen.
        // Aber ACHTUNG: Das gespeicherte Daily könnte anders sein als das jetzt berechnete (z.B. nach Edit).
        // Wir nehmen an: Base = Stored - "Daily at save time".
        // Das ist schwierig.
        // Strategie: Wir vertrauen storedOvertime als "Total".
        // Aber wir wollen Base + Daily anzeigen.
        // Wenn wir storedOvertime als Total nehmen, ist Base = Total - Daily.
        initialOvertime = storedOvertime - initialDailyOvertime;
      } else {
        // Neuer Tag oder noch nie heute gespeichert: Stored ist Base (von gestern).
        initialOvertime = storedOvertime;
      }

      final totalOvertime = initialOvertime + initialDailyOvertime;

      logger.i(
          '[Dashboard] Geladener WorkEntry - Start: ${workEntry.workStart}, End: ${workEntry.workEnd}');
      logger.i(
          '[Dashboard] Overtime Init: Stored=$storedOvertime, InitialBase=$initialOvertime, Daily=$initialDailyOvertime, Total=$totalOvertime, ExtraDay=$isExtraDay');

      // Neu per Konstruktor statt copyWith: copyWith ignoriert null und
      // würde Werte des Vortags (Dauer, erwartetes Ende) stehen lassen.
      state = DashboardState(
        workEntry: workEntry,
        elapsedTime: Duration.zero,
        isLoading: false,
        totalOvertime: totalOvertime,
        initialOvertime: initialOvertime,
        dailyOvertime: initialDailyOvertime,
        isExtraDay: isExtraDay,
        // Ein Reinit mitten in einer Aktion darf die UI nicht entsperren.
        isSaving: _busy,
        // Ohne Netz liefert das Repository den zuletzt bekannten Stand (#573).
        overtimeFreshness: overtimeRepository.overtimeFreshness,
        balanceMode: balance.mode,
        loadFailure: entryCached
            ? DashboardLoadFailure.offline
            : DashboardLoadFailure.none,
        entriesFreshness: entryRead.freshness,
        entriesFetchedAt: entryRead.fetchedAt,
        overtimeFetchedAt: balance.fetchedAt,
      );
      if (entryCached) {
        // Gemerkter Stand (#580): kein geladener Tag, Schreibaktionen laden
        // erst neu (`_ensureCurrentDay`). „Dashboard zeigt Daten“ meint
        // weiter frische Daten (#596): eigene Marke.
        _loadedOk = false;
        startup.mark('${tag}_cached');
        if (tag == 'dash') startup.finish('dashboard_cached');
      } else {
        _loadedOk = true;
        startup.mark('${tag}_data');
        if (tag == 'dash') startup.finish('dashboard');
      }
      await _recalculateStateAndSave(workEntry, save: false);
      if (stale()) return;
      _startTimerIfNeeded();
    } catch (e, st) {
      // Nur der aktuelle Lauf darf den Zustand ändern. Keine Nutzerdaten loggen.
      if (isExpectedLoadFailure(e)) {
        // Verbindungsabbruch (#506) oder Laden kurz nach dem Abmelden (#522,
        // #571) ist kein App-Fehler: nur info, keine Meldung an Crashlytics.
        logger.i('[Dashboard] Laden nicht möglich (${e.runtimeType})');
      } else {
        logger.e('[Dashboard] Laden fehlgeschlagen (${e.runtimeType})',
            stackTrace: st);
      }
      if (!stale()) {
        _loadedOk = false;
        // Hinweis mit „Erneut versuchen“ (#573); ohne angemeldeten Nutzer
        // (kurz nach dem Abmelden) lädt der Auth-Wechsel ohnehin neu.
        final failure = isTransientNetworkError(e)
            ? DashboardLoadFailure.offline
            : (isExpectedLoadFailure(e)
                ? DashboardLoadFailure.none
                : DashboardLoadFailure.failed);
        state = state.copyWith(isLoading: false, loadFailure: failure);
        startup.mark('${tag}_failed');
        if (tag == 'dash') startup.finish('dashboard_failed');
        // Ohne Netz bleibt der Tag unbekannt (angemeldet kommen Einträge nur
        // über die API, Schreibaktionen brechen über `_ensureCurrentDay` ab).
        // Den Gleitzeit-Saldo zeigt das Dashboard trotzdem: den zuletzt
        // bekannten Stand mit Hinweis, sonst „unbekannt“ statt +00:00 (#573).
        if (isExpectedLoadFailure(e)) await _showRememberedOvertime(stale);
      }
    }
  }

  /// Herkunft der zuletzt gelesenen Einträge (#580). Test-Doubles ohne
  /// diese Angabe gelten als frisch.
  static ({OvertimeFreshness freshness, DateTime? fetchedAt}) _entriesReadOf(
      WorkRepository Function() repository) {
    try {
      final repo = repository();
      final freshness = repo.entriesFreshness;
      return (
        freshness: freshness,
        fetchedAt: freshness == OvertimeFreshness.cached
            ? repo.entriesFetchedAt
            : null,
      );
    } catch (_) {
      return (freshness: OvertimeFreshness.current, fetchedAt: null);
    }
  }

  /// „Erneut versuchen“ nach einem Ladefehler (#573): lädt den Tag neu. Wie
  /// beim Retry in `_ensureCurrentDay` gilt die normale Heuristik (der
  /// Platzhalter ist heute). Schreibt nichts.
  Future<void> retryLoad() {
    if (!ref.mounted) return Future.value();
    state = state.copyWith(isLoading: true);
    return _init();
  }

  /// Nur Anzeige nach einem erwartbaren Ladefehler (#573): setzt
  /// `totalOvertime` auf den Saldo, den das Repository ohne Netz liefert
  /// (zuletzt bekannter Stand), bzw. markiert ihn als unbekannt. Schreibt
  /// nichts und fasst die Basis (`initialOvertime`) nicht an.
  Future<void> _showRememberedOvertime(bool Function() stale) async {
    final overtimeRepository = ref.read(overtimeRepositoryProvider);
    try {
      // Auch im Modus ledger nur der gemerkte Saldo (`balance`, ohne
      // Live-Anteil, Plan 4.6).
      final balance = await overtimeRepository.loadBalance(_dayOf(_now()));
      if (stale()) return;
      state = state.copyWith(
        totalOvertime: balance.balance,
        overtimeFreshness: overtimeRepository.overtimeFreshness,
        balanceMode: balance.mode,
        overtimeFetchedAt: balance.fetchedAt,
      );
    } catch (e) {
      if (stale()) return;
      logger.i('[Dashboard] Saldo nicht ladbar (${errorLabel(e)})');
      // Ohne gemerkten Stand wurde der Saldo in dieser Sitzung nie geladen;
      // `totalOvertime` ist dann ohnehin `null`.
      state = state.copyWith(overtimeFreshness: OvertimeFreshness.unknown);
    }
  }

  /// Serialisiert Schreibaktionen (#413): läuft bereits eine, wird [body]
  /// still verworfen und `true` geliefert (kein Fehler, kein State-Update).
  ///
  /// Das Flag wird **synchron als erste Anweisung** gesetzt, noch vor
  /// `_ensureCurrentDay` im Body: so kann auch ein Tap im Ladefenster nicht
  /// mit einem zweiten überlappen. `false` nur, wenn das ViewModel nicht mehr
  /// aktiv ist. Exceptions aus [body] werden unverändert weitergereicht; das
  /// Flag ist danach frei. Freigegeben wird nur, solange das Token noch das
  /// aktuelle ist (Rebuild, siehe [_actionToken]).
  Future<bool> _runAction(Future<bool> Function() body) async {
    if (!ref.mounted) return false;
    if (_busy) {
      logger.i('[Dashboard] Schreibaktion verworfen: andere Aktion läuft');
      return true;
    }
    final token = Object();
    _actionToken = token;
    _busy = true;
    _actionDone = Completer<void>();
    state = state.copyWith(isSaving: true);
    try {
      // Ein laufender Autosave (max. 30 s) endet vor jedem Write der Aktion.
      final autoSave = _autoSaveRun;
      if (autoSave != null) await autoSave;
      return await body();
    } finally {
      if (identical(token, _actionToken)) {
        _busy = false;
        final done = _actionDone;
        _actionDone = null;
        if (done != null && !done.isCompleted) done.complete();
        if (ref.mounted) state = state.copyWith(isSaving: false);
      }
    }
  }

  /// Hält die Abhängigkeiten einer Schreibaktion fest. Muss in jeder Aktion
  /// **synchron direkt nach** `_ensureCurrentDay()` aufgerufen werden (vor dem
  /// nächsten `await`) und nie nach einem `await` per `ref.read(...)` ersetzt
  /// werden (#388).
  _ActionCtx _beginAction() => _ActionCtx(
        gen: _initGen,
        saveWorkEntry: ref.read(saveWorkEntryUseCaseProvider),
        overtimeRepository: ref.read(overtimeRepositoryProvider),
        settingsRepository: ref.read(settingsRepositoryProvider),
        now: ref.read(clockProvider),
        before: state.workEntry,
        ledger: state.balanceMode == OvertimeMode.ledger,
      );

  /// Stellt vor einer Schreibaktion sicher, dass das Dashboard den aktuellen
  /// Tag zeigt. Ein laufender Eintrag bleibt am Starttag. Gibt `false`
  /// zurück, wenn der aktuelle Tag nicht geladen werden konnte: die Aktion
  /// muss dann abbrechen (nie in den Vortag oder einen Platzhalter schreiben).
  Future<bool> _ensureCurrentDay() async {
    if (!ref.mounted) return false;
    // Ein laufender Eintrag aus dem Offline-Speicher (#580) ist nicht
    // geladen: erst neu laden (Timer-Aktionen von außen).
    if (_isRunning(state.workEntry) && !state.showsCachedEntry) return true;

    ref.read(todayProvider.notifier).refresh();
    final pending = _initRun;
    if (pending != null) await pending;
    if (!ref.mounted) return false;

    final today = ref.read(todayProvider);
    bool current() =>
        _loadedOk &&
        (_isRunning(state.workEntry) || entryDay(state.workEntry) == today);
    if (!current()) {
      // Tageswechsel-Basis nur, wenn wirklich ein Vortag angezeigt wird; beim
      // Retry eines fehlgeschlagenen Erstladens (Platzhalter = heute) gilt die
      // normale Heuristik (sonst wäre die Basis bei einem heute schon
      // gespeicherten Saldo falsch).
      await _init(dayChange: entryDay(state.workEntry) != today);
      if (!ref.mounted) return false;
      if (!current()) return false;
    }
    return true;
  }

  /// Berechnet das effektive Tages-Soll für [forDate] (Datum des Eintrags,
  /// nicht "heute": ein über Mitternacht laufender Eintrag behält das Soll
  /// seines Starttags, siehe #379).
  Duration _getEffectiveTargetDailyHours(DateTime forDate) {
    final settingsRepository = ref.read(settingsRepositoryProvider);
    final workdays = settingsRepository.getWorkdays();
    if (workdays.isEmpty) return Duration.zero;
    final regularDailyTarget = roundDurationToMinute(Duration(
      microseconds: (settingsRepository.getTargetWeeklyHours() /
              workdays.length *
              Duration.microsecondsPerHour)
          .round(),
    ));
    return getEffectiveDailyTarget(
      date: forDate,
      workdays: workdays,
      regularDailyTarget: regularDailyTarget,
    );
  }

  /// Saldo nach einer Korrekturbuchung übernehmen (#536, M4): gilt die
  /// Antwort für den Bezugstag des Dashboards, wird sie direkt die Basis,
  /// sonst (z. B. laufender Vortag) wird die Basis zum Bezugstag neu geladen.
  /// Im Modus legacy wirkungslos.
  void applyLedgerBalance(OvertimeBalance balance) {
    if (!ref.mounted ||
        !balance.isLedger ||
        state.balanceMode != OvertimeMode.ledger) {
      return;
    }
    if (balance.date == _balanceDate(state.workEntry)) {
      _applyLedgerBase(balance.ledgerBase(entryDay(state.workEntry)));
    } else {
      unawaited(_reloadLedgerBase());
    }
  }

  /// Basis neu laden, nachdem eine Korrektur gelöscht wurde (#536, M4). Im
  /// Modus legacy wirkungslos.
  Future<void> reloadLedgerBalance() async {
    if (!ref.mounted || state.balanceMode != OvertimeMode.ledger) return;
    await _reloadLedgerBase();
  }

  void updateOvertimeFromSettings(Duration newBase) {
    // Ledger (#536): das Backend wendet einen gesetzten Saldo nicht an; die
    // Anpassung läuft als Korrekturbuchung ([applyLedgerBalance]).
    if (state.balanceMode == OvertimeMode.ledger) return;
    // Der User gibt die Basis-Bilanz aus Vortagen ein (nicht inkl. heute).
    // Total = Basis + Heutige Überstunden.
    final currentDaily = state.dailyOvertime ?? Duration.zero;
    state = state.copyWith(
      initialOvertime: newBase,
      totalOvertime: newBase + currentDaily,
    );
  }

  /// Berechnet die Überstunden neu, wenn sich die Einstellungen (Sollstunden/Arbeitstage) ändern
  void recalculateOvertimeFromSettings() {
    logger.i('[Dashboard] Neuberechnung nach Einstellungsänderung');

    if (state.workEntry.workStart == null) {
      return;
    }
    _recalculateOvertime();
  }

  void _startTimerIfNeeded() {
    _timer?.cancel();
    _autoSaveTimer?.cancel();

    if (state.workEntry.workStart != null && state.workEntry.workEnd == null) {
      logger.i('[Dashboard] Starte Timer...');
      _tickCounter = 0;

      // Sofortiges Update
      final now = _now();
      final initialElapsedTime = _calculateElapsedTime();
      final initialGrossDuration = now.difference(state.workEntry.workStart!);

      state = state.copyWith(
        elapsedTime: initialElapsedTime,
        grossWorkDuration: initialGrossDuration,
      );
      _recalculateOvertime();

      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!ref.mounted) return;
        // Standby-Härtung: ein verpasster Mitternachts-Timer wird hier
        // nachgeholt (der laufende Eintrag bleibt am Starttag).
        ref.read(todayProvider.notifier).refresh();
        if (!ref.mounted) return;
        final now = _now();
        final elapsedTime = _calculateElapsedTime();
        // Ein im Schreibfenster bereits beendeter Eintrag (Stop, #402) rechnet
        // bis `workEnd`, nicht bis jetzt: der Timer wird erst nach dem Write
        // abgebrochen und würde sonst die Bruttodauer verfälschen.
        final grossDuration = state.workEntry.workStart != null
            ? (state.workEntry.workEnd ?? now)
                .difference(state.workEntry.workStart!)
            : Duration.zero;

        state = state.copyWith(
          elapsedTime: elapsedTime,
          grossWorkDuration: grossDuration,
        );
        _recalculateOvertime();

        // Auto-Save alle 30 Sekunden, nie überlappend mit einer Aktion. Läuft
        // gerade eine, bleibt der Zähler >= 30 (Retry im nächsten Tick).
        _tickCounter++;
        // Nie einen Eintrag aus dem Offline-Speicher speichern (#580).
        if (_tickCounter >= 30 && !_busy && _autoSaveRun == null && _loadedOk) {
          _tickCounter = 0;
          late final Future<void> run;
          run = _autoSave().whenComplete(() {
            if (identical(_autoSaveRun, run)) _autoSaveRun = null;
          });
          _autoSaveRun = run;
        }
      });
    } else {
      logger.i(
          '[Dashboard] Timer nicht gestartet (Start: ${state.workEntry.workStart}, End: ${state.workEntry.workEnd})');
    }
  }

  Future<void> _autoSave() async {
    // Kein Generations-/id-Guard: der Timer läuft nur bei laufendem Eintrag und
    // wird in `_startTimerIfNeeded` und `onDispose` abgebrochen. Ein Reinit
    // durch Tages- oder Stop-Logik findet nie bei laufendem Timer statt
    // (`_onDayChange`/`_ensureCurrentDay` lassen laufende Einträge unberührt).
    // Ein Profilwechsel invalidiert das ViewModel dagegen auch bei laufendem
    // Timer, `onDispose` räumt ihn aber sofort ab (Einfrieren, #388), und ein
    // bereits laufender Autosave hat den UseCase vor dem `await` aufgelöst,
    // schreibt also ins alte Profil. Ein Guard wäre unerreichbar (#379).
    // Nur speichern, wenn tatsächlich eine Zeiterfassung läuft
    if (state.workEntry.workStart == null) {
      logger.i('[Dashboard] Auto-Save übersprungen: Keine Zeiterfassung aktiv');
      return;
    }

    logger.i('[Dashboard] Auto-Save: Speichere aktuellen Stand');
    try {
      final saveWorkEntry = ref.read(saveWorkEntryUseCaseProvider);
      await saveWorkEntry.call(state.workEntry).timeout(_writeTimeout);
      logger.i('[Dashboard] Auto-Save erfolgreich');
    } catch (e) {
      logger.e('[Dashboard] Auto-Save Fehler: $e');
    }
  }

  /// Ende der Berechnung: `workEnd` bei beendetem Eintrag, sonst "jetzt".
  /// Ein beendeter Eintrag darf nie mit der Uhr gerechnet werden (#386).
  DateTime _calculationEnd() => state.workEntry.workEnd ?? _now();

  Duration _calculateElapsedTime() {
    if (state.workEntry.workStart == null) return Duration.zero;
    final end = _calculationEnd();
    final breakDuration = _calculateTotalBreakDuration(end);
    return end.difference(state.workEntry.workStart!) - breakDuration;
  }

  void _recalculateOvertime() {
    if (state.workEntry.workStart == null) return;

    final targetDailyHours =
        _getEffectiveTargetDailyHours(entryDay(state.workEntry));
    // Manuelle Überstunden des Tages zählen mit (#538, wie Web/Backend).
    final manualOvertime = manualOvertimeOf(state.workEntry);
    final dailyOvertime =
        _calculateElapsedTime() - targetDailyHours + manualOvertime;

    // Berechne Total = Base (initialOvertime) + Daily
    final base = state.initialOvertime ?? Duration.zero;
    final total = base + dailyOvertime;

    // Berechne voraussichtliche Feierabendzeit für ±0 (Tagesziel). Wie im Web
    // ohne manuelle Überstunden: Soll + Pausen ab Start.
    final expectedEndTime = _calculateExpectedEndTime(targetDailyHours);

    // Berechne voraussichtliche Feierabendzeit für Gesamtbilanz ±0
    // Wenn wir z.B. 1h Plus haben, müssen wir heute 1h weniger arbeiten.
    // Wenn wir 10h Plus haben und 8h Soll, müssen wir gar nicht arbeiten (Ende = Start).
    // Manuelle Überstunden verkürzen den Rest wie eine höhere Basis (Web).
    final Duration remainingForTotalZero =
        targetDailyHours - base - manualOvertime;
    final Duration targetForTotalZero = remainingForTotalZero.isNegative
        ? Duration.zero
        : remainingForTotalZero;
    final expectedEndTotalZero = _calculateExpectedEndTime(targetForTotalZero);

    state = state.copyWith(
      dailyOvertime: dailyOvertime,
      totalOvertime: total,
      expectedEndTime: expectedEndTime,
      expectedEndTotalZero: expectedEndTotalZero,
      isExtraDay: targetDailyHours == Duration.zero,
    );
  }

  /// Berechnet die voraussichtliche Feierabendzeit für ±0 heutige Überstunden
  DateTime? _calculateExpectedEndTime(Duration targetDailyHours) {
    if (state.workEntry.workStart == null) return null;

    final start = state.workEntry.workStart!;
    final end = _calculationEnd();

    // Bereits genommene Pausen (bis jetzt bzw. bis zum Ende)
    var currentBreaks = _calculateTotalBreakDuration(end);

    // Iterative Berechnung, da zusätzliche Pausen die Brutto-Zeit erhöhen
    // und dadurch ggf. weitere Pausenregeln greifen (z.B. Sprung über 9h).
    var projectedEnd = start.add(targetDailyHours).add(currentBreaks);

    for (int i = 0; i < 2; i++) {
      // Max 2 Iterationen reichen für 6h/9h Regeln
      final grossDuration = projectedEnd.difference(start);
      Duration requiredBreaks = Duration.zero;

      if (grossDuration >= BreakCalculatorService.minWorkTimeForSecondBreak) {
        requiredBreaks =
            BreakCalculatorService.requiredBreakTimeForLongDay; // 45 min
      } else if (grossDuration >=
          BreakCalculatorService.minWorkTimeForFirstBreak) {
        requiredBreaks = BreakCalculatorService.firstBreakDuration; // 30 min
      }

      final missingBreak = requiredBreaks - currentBreaks;
      if (missingBreak > Duration.zero) {
        // Wir müssen die Pause verlängern/ergänzen
        currentBreaks += missingBreak;
        projectedEnd = start.add(targetDailyHours).add(currentBreaks);
      } else {
        // Keine zusätzlichen Pausen nötig
        break;
      }
    }

    return projectedEnd;
  }

  Duration _calculateTotalBreakDuration(DateTime now,
      [WorkEntryEntity? entry]) {
    final e = entry ?? state.workEntry;
    if (e.workEnd != null) {
      // Beendeter Eintrag: nur abgeschlossene Pausen, offene zaehlt 0
      // (wie _load und _recalculateStateAndSave).
      return e.breaks.fold(Duration.zero,
          (prev, b) => prev + (b.end?.difference(b.start) ?? Duration.zero));
    }
    return e.breaks.fold(Duration.zero, (prev, b) {
      if (b.start.isAfter(now)) return prev;
      final end = b.end ?? now;
      return prev + end.difference(b.start);
    });
  }

  Future<bool> startOrStopTimer() => _runAction(() => _startOrStopTimerBody());

  Future<bool> _startOrStopTimerBody() async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final now = roundToMinute(_now());
    WorkEntryEntity updatedEntry;

    if (state.workEntry.workStart == null) {
      // START - Erster Start des Tages
      updatedEntry = state.workEntry.copyWith(workStart: now);
      logger.i('[Dashboard] Timer gestartet um $now');
    } else if (state.workEntry.workEnd == null) {
      // STOP - Arbeit beenden. Der Timer wird erst in `_startTimerIfNeeded`
      // nach dem erfolgreichen Setzen des States abgebrochen: scheitert der
      // Saldo-Write, läuft er weiter (#402).
      updatedEntry = state.workEntry.copyWith(workEnd: now);
      logger.i('[Dashboard] Timer gestoppt um $now');

      // Berechne automatische Pausen beim Beenden (nur wenn keine Pause läuft und Typ Arbeit ist)
      final hasRunningBreak = updatedEntry.breaks.any((b) => b.end == null);
      if (!hasRunningBreak && updatedEntry.type == WorkEntryType.work) {
        logger.i('[Dashboard] Berechne automatische Pausen...');
        updatedEntry =
            BreakCalculatorService.calculateAndApplyBreaks(updatedEntry);
        logger.i(
            '[Dashboard] Automatische Pausen berechnet: ${updatedEntry.breaks.length} Pausen');
      } else {
        logger.i(
            '[Dashboard] Automatische Pausen übersprungen: Pause läuft noch oder Sonder-Eintrag');
      }
    } else {
      // Arbeit wurde bereits beendet - Benutzer muss entscheiden
      // Diese Methode wird vom UI mit dem gewählten Modus aufgerufen
      logger.i(
          '[Dashboard] Arbeit bereits beendet - Benutzer muss Aktion wählen');
      return true; // UI zeigt Dialog an, nichts zu speichern
    }

    return _recalculateStateAndSave(updatedEntry, ctx: ctx);
  }

  /// Läuft im Dashboard gerade ein Timer (geladen, Start gesetzt, kein Ende)?
  /// Während des Ladens `false` (der State ist dann nur ein Platzhalter).
  bool get isTimerRunning => !state.isLoading && _isRunning(state.workEntry);

  /// Stoppt und speichert einen laufenden Timer vor einem Profilwechsel (#388)
  /// über den normalen Stop-Pfad ([startOrStopTimer]). Liefert `true`, wenn
  /// danach nichts mehr läuft (gestoppt oder nie gelaufen), sonst `false`
  /// (Eintrag- oder Saldo-Fehler, Profil nicht mehr [fromProfileId], Stop ohne
  /// Wirkung; seit #412 verhindert auch ein Eintrag-Fehler den Wechsel).
  /// Wechselt selbst nie das Profil.
  Future<bool> stopRunningForSwitch(String fromProfileId) async {
    // Nie auf dem Platzhalter arbeiten: laufenden Ladelauf abwarten.
    final pending = _initRun;
    if (state.isLoading && pending != null) await pending;
    if (!ref.mounted) return false;

    // Eine laufende Schreibaktion (Stop, Pause, Autosave-Wartezeit ...) zu Ende
    // laufen lassen, statt parallel zu stoppen (#413). Danach **kein** `await`
    // mehr bis `startOrStopTimer()`: dessen Wrapper setzt die Sperre synchron.
    // Ein bereits beendeter Completer beendet die Schleife (sonst Endlosschleife
    // über Microtasks, falls je einer stehen bliebe).
    for (var done = _actionDone;
        done != null && !done.isCompleted;
        done = _actionDone) {
      await done.future;
      if (!ref.mounted) return false;
    }

    final active = ref.read(activeWorkProfileIdProvider) ??
        WorkProfileEntity.defaultProfileId;
    if (active != fromProfileId) return false;

    if (!isTimerRunning) return true;

    final ok = await startOrStopTimer();
    if (!ok || !ref.mounted) return false;
    // `startOrStopTimer` liefert auch `true`, ohne zu stoppen (z. B. wenn
    // `_ensureCurrentDay` abbricht): Wirkung am State prüfen.
    return !_isRunning(state.workEntry);
  }

  /// Führt eine Timer-Aktion von außen aus (Notification-Button, App-Shortcut,
  /// #274): zustandsbewusst und idempotent über den **normalen** Start/Stop-Pfad
  /// ([startOrStopTimer]), also mit Auto-Pausen, Saldo und allen Invarianten
  /// (#402/#412/#413/#388/#379).
  ///
  /// Wartet auf den Ladelauf und auf eine laufende Schreibaktion (wie
  /// [stopRunningForSwitch]) und entscheidet erst danach auf dem geladenen State
  /// (nie auf dem Platzhalter). Zwischen Entscheidung und [startOrStopTimer]
  /// liegt kein `await`: dessen Wrapper setzt die Sperre synchron.
  ///
  /// `notApplicable`, wenn der Zustand nicht passt oder das Profil beim Warten
  /// wechselte (dann wird nichts geschrieben); `failed`, wenn das Dashboard nicht
  /// ladbar ist oder der Stop nicht gespeichert werden konnte.
  Future<TimerActionResult> performTimerAction(TimerAction action) async {
    if (!ref.mounted) return TimerActionResult.failed;
    final fromProfile = ref.read(activeWorkProfileIdProvider) ??
        WorkProfileEntity.defaultProfileId;
    String activeProfile() =>
        ref.read(activeWorkProfileIdProvider) ??
        WorkProfileEntity.defaultProfileId;

    // Tag aktualisieren (löst bei Tageswechsel einen Reinit aus) und den
    // laufenden Ladelauf abwarten.
    ref.read(todayProvider.notifier).refresh();
    final initial = _initRun;
    if (initial != null) await initial;

    // Ladelauf und Schreibaktion zu Ende laufen lassen; ein Reinit nach einer
    // Aktion (z. B. Stop eines Vortags) wird mit abgewartet. Begrenzt, damit ein
    // dauerhaft ladender State nie endlos wartet.
    for (var i = 0;; i++) {
      if (!ref.mounted || i > 10) return TimerActionResult.failed;
      final run = _initRun;
      if (state.isLoading && run != null) {
        await run;
        continue;
      }
      final done = _actionDone;
      if (done != null && !done.isCompleted) {
        await done.future;
        continue;
      }
      break;
    }

    // Ab hier synchron bis `startOrStopTimer()`.
    if (activeProfile() != fromProfile) return TimerActionResult.notApplicable;
    if (!_loadedOk || state.isLoading) return TimerActionResult.failed;
    final entry = state.workEntry;
    if (!_isRunning(entry) && entryDay(entry) != ref.read(todayProvider)) {
      // Veralteter Tag (Reinit gescheitert): nie darauf entscheiden.
      return TimerActionResult.failed;
    }
    if (decideTimerAction(action, entry) == TimerDecision.notApplicable) {
      return TimerActionResult.notApplicable;
    }

    final isBreakAction =
        action == TimerAction.pause || action == TimerAction.resume;
    final ok =
        isBreakAction ? await startOrStopBreak() : await startOrStopTimer();
    if (!ref.mounted) return TimerActionResult.failed;
    if (!ok) return TimerActionResult.failed;
    // Profil wechselte während des Schreibens: die Writes liefen im Profil des
    // Aktionsbeginns zu Ende, der State gehört schon zum neuen Profil.
    if (activeProfile() != fromProfile) return TimerActionResult.applied;
    // `startOrStopTimer` liefert auch `true` ohne Wirkung: am State prüfen.
    final effective = switch (action) {
      TimerAction.start => _isRunning(state.workEntry),
      TimerAction.stop => !_isRunning(state.workEntry),
      TimerAction.pause => _hasOpenBreak(state.workEntry),
      TimerAction.resume => !_hasOpenBreak(state.workEntry),
    };
    return effective ? TimerActionResult.applied : TimerActionResult.failed;
  }

  /// Startet eine komplett neue Session (Start, End und Pausen zurücksetzen)
  Future<bool> startNewSession() => _runAction(() => _startNewSessionBody());

  Future<bool> _startNewSessionBody() async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final now = roundToMinute(_now());
    final updatedEntry = WorkEntryEntity(
      id: state.workEntry.id,
      date: state.workEntry.date,
      workStart: now,
      workEnd: null,
      breaks: const [], // Pausen zurücksetzen
      manualOvertime: state.workEntry.manualOvertime,
      isManuallyEntered: false,
      description: state.workEntry.description,
      type: state.workEntry.type,
      isHomeOffice: state.workEntry.isHomeOffice,
      workLocations: state.workEntry.workLocations,
    );
    logger.i(
        '[Dashboard] Komplett neue Session gestartet um $now (Start, End, Pausen zurückgesetzt)');
    return _recalculateStateAndSave(updatedEntry, ctx: ctx);
  }

  /// Neue Session mit Pausen behalten (nur Start und Endzeit zurücksetzen)
  Future<bool> startNewSessionKeepBreaks() =>
      _runAction(() => _startNewSessionKeepBreaksBody());

  Future<bool> _startNewSessionKeepBreaksBody() async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final now = roundToMinute(_now());
    final updatedEntry = WorkEntryEntity(
      id: state.workEntry.id,
      date: state.workEntry.date,
      workStart: now,
      workEnd: null, // Endzeit entfernen
      breaks: state.workEntry.breaks, // Pausen behalten
      manualOvertime: state.workEntry.manualOvertime,
      isManuallyEntered: false,
      description: state.workEntry.description,
      type: state.workEntry.type,
      isHomeOffice: state.workEntry.isHomeOffice,
      workLocations: state.workEntry.workLocations,
    );
    logger.i('[Dashboard] Neue Session gestartet um $now (Pausen behalten)');
    return _recalculateStateAndSave(updatedEntry, ctx: ctx);
  }

  /// Berechnet den State neu und speichert.
  ///
  /// Reihenfolge bei Aktionen mit Saldo-Block (nach der Aktion sind Start und
  /// Ende gesetzt): **Eintrag -> Saldo -> State -> Timer -> ggf. Reinit** (#412).
  /// Nur der Eintrag ist rückrollbar (der Saldo-Write setzt `lastUpdated`), der
  /// nicht rückrollbare Schritt kommt ans Ende. Scheitert der Eintrag-Write
  /// (auch per Timeout), ist nichts geschrieben; scheitert der Saldo, wird der
  /// Eintrag best-effort auf [_ActionCtx.before] zurückgeschrieben
  /// ([_compensateEntry]). Aktionen ohne Saldo-Block bleiben optimistisch:
  /// State zuerst, Eintrag-Fehler geschluckt (#336), der Autosave heilt.
  ///
  /// Mit `save: true` ist [ctx] Pflicht: alle Writes laufen über die dort
  /// festgehaltenen Objekte, also im Profil des Aktionsbeginns. Wurde die
  /// Aktion in der Zwischenzeit überholt (Profilwechsel, Dispose), werden die
  /// Writes trotzdem vollständig ausgeführt; nur State, Timer und Reinit
  /// entfallen (#388).
  ///
  /// Ergebnis: `false`, wenn bei einer Aktion mit Saldo-Block der Eintrag oder
  /// der Saldo nicht gespeichert werden konnte (dann ist nichts zurückgeblieben,
  /// State und Timer sind unverändert, #402/#412), sonst `true`. Bei Aktionen
  /// ohne Saldo-Block bleibt ein Eintrag-Write-Fehler geschluckt (#336).
  Future<bool> _recalculateStateAndSave(WorkEntryEntity updatedEntry,
      {bool save = true, _ActionCtx? ctx}) async {
    assert(!save || ctx != null, 'save: true braucht den Aktionskontext');
    bool overtaken() => !ref.mounted || (ctx != null && ctx.gen != _initGen);
    Duration? newActualWorkDuration;
    Duration? newTotalOvertime = state.totalOvertime;
    Duration? dailyOvertime;
    bool? isExtraDay;
    var saved = false;
    // Eintrag schon im Saldo-Zweig geschrieben (Eintrag vor Saldo, #412).
    var entryWritten = false;
    // Ledger (#536): nach dem Eintrag den Saldo vom Backend übernehmen.
    var refreshLedger = false;

    Duration? newGrossWorkDuration;
    if (updatedEntry.workStart != null && updatedEntry.workEnd != null) {
      newGrossWorkDuration =
          updatedEntry.workEnd!.difference(updatedEntry.workStart!);

      final breakDuration = updatedEntry.breaks.fold<Duration>(
        Duration.zero,
        (previousValue, element) =>
            previousValue +
            (element.end?.difference(element.start) ?? Duration.zero),
      );
      newActualWorkDuration =
          updatedEntry.workEnd!.difference(updatedEntry.workStart!) -
              breakDuration;

      final targetDailyHours =
          _getEffectiveTargetDailyHours(entryDay(updatedEntry));
      isExtraDay = targetDailyHours == Duration.zero;
      // Manuelle Überstunden des Tages zählen mit (#538, wie Web/Backend).
      dailyOvertime = newActualWorkDuration -
          targetDailyHours +
          manualOvertimeOf(updatedEntry);

      // Total = Base + Daily
      final base = state.initialOvertime ?? Duration.zero;
      newTotalOvertime = base + dailyOvertime;

      if (save) {
        logger.i(
            '[Dashboard] Speichere Overtime: Base=$base, Daily=$dailyOvertime, NewTotal=$newTotalOvertime');

        final actionCtx = ctx!;
        // 1. Eintrag (rückrollbar). Fehler/Timeout: nichts geschrieben, State
        // und Timer bleiben, `false` (auch bei überholter Aktion; nichts wird
        // weitergeworfen). Nur `runtimeType` loggen, keine Eintragsinhalte.
        try {
          await actionCtx.saveWorkEntry
              .call(updatedEntry)
              .timeout(_writeTimeout);
          entryWritten = true;
          logger.i('[Dashboard] WorkEntry erfolgreich gespeichert');
        } catch (e, st) {
          _logWriteFailure('Eintrag', e, st, overtaken: overtaken());
          return false;
        }

        if (actionCtx.ledger) {
          // Ledger (#536, Plan 2.3): kein Saldo-Write, keine Kompensation.
          // Optimistisch gilt Basis + lokaler Tagesanteil; nach dem State
          // lädt `_refreshLedgerBase` den Saldo vom Backend.
          saved = true;
          refreshLedger = true;
          await _checkInAppReview(entryDay(updatedEntry));
        } else {
          // 2. Saldo.
          final saldo = newTotalOvertime;
          // Nach einem Timeout läuft die Schließung weiter: sie darf
          // lastUpdate/Warnung nicht mehr nachholen (ein bereits gesendeter
          // saveOvertime ist nicht abbrechbar, Wiederholen ist idempotent).
          var timedOut = false;
          Future<void> writeSaldo() async {
            await actionCtx.overtimeRepository.saveOvertime(saldo);
            if (timedOut) return;
            await actionCtx.overtimeRepository
                .saveLastUpdateDate(actionCtx.now());
            if (timedOut) return;
            await _checkOvertimeWarning(saldo, actionCtx.settingsRepository);
          }

          try {
            await writeSaldo().timeout(_writeTimeout);
          } catch (e, st) {
            timedOut = true;
            // Vor dem State-Update und vor jedem Timer-Eingriff: State, Timer und
            // Eintrag bleiben unverändert, nichts wird weitergeworfen (sonst
            // landet es als fatal in Crashlytics, #402). Der Saldo ist absolut,
            // ein Wiederholen ist idempotent. Nur loggen, keine Eintragsinhalte.
            _logWriteFailure('Saldo', e, st, overtaken: overtaken());
            await _compensateEntry(actionCtx);
            return false;
          }
          saved = true;
          await _checkInAppReview(entryDay(updatedEntry));
        }
      }
    } else {
      newActualWorkDuration = null;
      // Wenn der Timer läuft, wird grossWorkDuration vom Timer aktualisiert.
      // Wir setzen es hier auf null, damit der Timer (oder die UI Logik) übernimmt.
      // Außer wir wollen einen initialen Wert für den Start setzen?
      // Der Timer startet sofort in _startTimerIfNeeded und setzt den Wert.
      newGrossWorkDuration = null;

      // dailyOvertime bleibt null oder wird neu berechnet wenn Timer läuft,
      // aber hier (bei Start/Stop) ist es nur relevant wenn gestoppt.
      // Wenn gestartet: dailyOvertime wird im Timer Loop berechnet.
    }

    // Überholt (anderes Profil oder disposed): der State gehört nicht mehr zu
    // dieser Aktion, der Eintrag-Write unten läuft trotzdem zu Ende.
    if (!save || !overtaken()) {
      state = state.copyWith(
        workEntry: updatedEntry,
        actualWorkDuration: newActualWorkDuration,
        grossWorkDuration: newGrossWorkDuration,
        totalOvertime: newTotalOvertime,
        dailyOvertime: dailyOvertime,
        isExtraDay: isExtraDay,
      );
    }

    if (save && !entryWritten) {
      logger.i(
          '[Dashboard] Speichere WorkEntry: ${updatedEntry.id}, Start: ${updatedEntry.workStart}, End: ${updatedEntry.workEnd}');
      try {
        await ctx!.saveWorkEntry.call(updatedEntry).timeout(_writeTimeout);
        saved = true;
        logger.i('[Dashboard] WorkEntry erfolgreich gespeichert');
      } catch (e, st) {
        // Transiente Fehler (z. B. Netzwerkabbruch beim Abruf des ID-Tokens)
        // dürfen den Timer nicht abstürzen lassen (#336). Der State ist bereits
        // aktualisiert, der Timer läuft weiter; der nächste Speichervorgang
        // schreibt den vollständigen Eintrag erneut.
        logger.e('[Dashboard] WorkEntry konnte nicht gespeichert werden: $e',
            stackTrace: st);
      }
    }
    if (overtaken()) return true;
    _startTimerIfNeeded();

    // Stop (bzw. Bearbeitung) eines über Mitternacht gelaufenen Vortags:
    // danach auf den aktuellen Tag umschalten (der Eintrag selbst bleibt am
    // Starttag gespeichert).
    if (saved &&
        updatedEntry.workEnd != null &&
        entryDay(updatedEntry) != _dayOf(_now())) {
      // refresh() zieht todayProvider nach (Standby) und startet über den
      // Listener bereits den Reinit; sonst starten wir ihn selbst.
      final gen = _initGen;
      ref.read(todayProvider.notifier).refresh();
      if (gen == _initGen) {
        await _init(dayChange: true);
      } else {
        await _initRun;
      }
    } else if (refreshLedger) {
      await _refreshLedgerBase(ctx!, updatedEntry);
    }
    return true;
  }

  /// Loggt einen gescheiterten Eintrag- oder Saldo-Write einer Aktion mit
  /// Saldo-Block (nur `runtimeType`, keine Eintragsinhalte). Ein
  /// Netzwerkabbruch oder der 30-s-Timeout (#623) ist kein App-Fehler: nur
  /// info, keine Meldung an Crashlytics (wie #506). Alles andere bleibt error.
  void _logWriteFailure(String what, Object e, StackTrace st,
      {required bool overtaken}) {
    final message = '[Dashboard] $what nicht gespeichert (${e.runtimeType})'
        '${overtaken ? ', Aktion überholt' : ''}';
    if (isTransientNetworkError(e)) {
      logger.i(message);
    } else {
      logger.e(message, stackTrace: st);
    }
  }

  // ─── Saldo im Modus ledger (#536, Plan 2.3) ───────────────────────────────

  /// Bezugstag für den Saldo-Abruf: ein laufender Eintrag (auch ein Vortag
  /// über Mitternacht, #379/#385) zählt im Backend 0, Bezugstag ist heute.
  /// Sonst der Tag des angezeigten Eintrags: nach dem Beenden eines Vortags
  /// enthält der Saldo von heute diesen Tag schon, die Basis muss ihn
  /// abziehen (R2).
  DateTime _balanceDate(WorkEntryEntity entry, [DateTime? now]) =>
      _isRunning(entry) ? _dayOf(now ?? _now()) : entryDay(entry);

  /// Setzt die Basis und rechnet den Gesamtsaldo neu (mit Start: live bzw.
  /// bis zum Ende; ohne Start: Basis plus Tagesanteil).
  void _applyLedgerBase(Duration base) {
    state = state.copyWith(initialOvertime: base);
    if (state.workEntry.workStart != null) {
      _recalculateOvertime();
    } else {
      state = state.copyWith(
          totalOvertime: base + (state.dailyOvertime ?? Duration.zero));
    }
  }

  /// Nach einem gespeicherten Eintrag mit Ende den Saldo vom Backend
  /// übernehmen (optimistisch steht schon Basis + lokaler Tagesanteil).
  /// Fehler, Zeitlimit oder ein nur gemerkter Stand (ohne Netz): der
  /// optimistische Wert bleibt. Überholt (Profil-/Tageswechsel, Reinit):
  /// nichts. Erwartbare Fehler nur `logger.i`.
  Future<void> _refreshLedgerBase(_ActionCtx ctx, WorkEntryEntity entry) async {
    final repo = ctx.overtimeRepository;
    try {
      final balance = await repo
          .loadBalance(_balanceDate(entry, ctx.now()))
          .timeout(_writeTimeout);
      if (!ref.mounted || ctx.gen != _initGen) return;
      if (!balance.isLedger ||
          repo.overtimeFreshness != OvertimeFreshness.current) {
        return;
      }
      _applyLedgerBase(balance.ledgerBase(entryDay(state.workEntry)));
      final total = state.totalOvertime;
      if (total != null) {
        await _checkOvertimeWarning(total, ctx.settingsRepository);
      }
    } catch (e) {
      _logLedgerReloadFailure(e);
    }
  }

  /// Tageswechsel mit laufendem Timer (ledger): Basis zum neuen Bezugstag,
  /// ohne `_init` (würde den laufenden Eintrag neu laden).
  Future<void> _reloadLedgerBase() async {
    final gen = _initGen;
    final repo = ref.read(overtimeRepositoryProvider);
    try {
      final balance = await repo.loadBalance(_balanceDate(state.workEntry));
      if (!ref.mounted || gen != _initGen) return;
      if (!balance.isLedger ||
          repo.overtimeFreshness != OvertimeFreshness.current) {
        return;
      }
      _applyLedgerBase(balance.ledgerBase(entryDay(state.workEntry)));
    } catch (e) {
      _logLedgerReloadFailure(e);
    }
  }

  void _logLedgerReloadFailure(Object e) {
    if (isExpectedLoadFailure(e)) {
      logger.i('[Dashboard] Saldo nicht neu geladen (${errorLabel(e)})');
    } else {
      logger.w('[Dashboard] Saldo nicht neu geladen (${errorLabel(e)})');
    }
  }

  /// Schreibt den Eintrag vor der Aktion ([_ActionCtx.before]) zurück, nachdem
  /// der Saldo nicht gespeichert werden konnte (#412). Best-effort: ein Fehler
  /// oder Timeout wird nur geloggt (`runtimeType`, keine Inhalte), nie
  /// weitergeworfen. Fasst `lastUpdated` nie an und läuft über die `ctx`-Objekte
  /// auch bei überholter Aktion im Profil des Aktionsbeginns zu Ende.
  Future<void> _compensateEntry(_ActionCtx ctx) async {
    try {
      await ctx.saveWorkEntry.call(ctx.before).timeout(_writeTimeout);
    } catch (e) {
      logger.e(
          '[Dashboard] Eintrag-Kompensation fehlgeschlagen (${e.runtimeType})');
    }
  }

  /// Prüft nach jedem Speichern des Gleitzeitsaldos, ob ein konfigurierter
  /// Über-/Minusstunden-Schwellwert erreicht ist, und löst ggf. eine
  /// Benachrichtigung aus (siehe #219).
  Future<void> _checkOvertimeWarning(
      Duration totalOvertime, SettingsRepository settingsRepository) async {
    // Eine fehlschlagende Warnprüfung darf niemals das eigentliche Speichern
    // der Arbeitszeit gefährden - daher komplett defensiv.
    try {
      final warningType = checkOvertimeWarning(
        totalOvertime: totalOvertime,
        warnOnOvertime: settingsRepository.getWarnOnOvertimeThreshold(),
        overtimeThresholdHours: settingsRepository.getOvertimeThresholdHours(),
        warnOnUndertime: settingsRepository.getWarnOnUndertimeThreshold(),
        undertimeThresholdHours:
            settingsRepository.getUndertimeThresholdHours(),
      );
      if (warningType == OvertimeWarningType.none) return;

      final notificationService = ref.read(notificationServiceProvider);
      await notificationService.showOvertimeWarning(
        type: warningType,
        totalOvertime: totalOvertime,
        l10n: lookupAppLocalizations(Locale(settingsRepository.getLocale())),
      );
    } catch (e) {
      logger
          .w('[Dashboard] Überstunden-Warnung konnte nicht geprüft werden: $e');
    }
  }

  /// Zählt abgeschlossene Arbeitstage und fragt nach Erreichen des
  /// Schwellwerts einmalig über den nativen Google-Play-Dialog nach einer
  /// App-Bewertung.
  Future<void> _checkInAppReview(DateTime date) async {
    try {
      final appReviewService = ref.read(appReviewServiceProvider);
      await appReviewService.recordCompletedWorkDayAndMaybeRequestReview(date);
    } catch (e) {
      logger.w('[Dashboard] In-App-Review konnte nicht geprüft werden: $e');
    }
  }

  /// Setzt das Home-Office-Flag des aktuellen Eintrags (#277). Ohne
  /// `workStart` wird nur der State geändert (der Start schreibt das Flag
  /// mit); sonst speichert die Aktion den Eintrag, ohne Timer oder Pausen
  /// anzufassen.
  Future<bool> setHomeOffice(bool value) =>
      _runAction(() => _setHomeOfficeBody(value));

  Future<bool> _setHomeOfficeBody(bool value) async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final updatedEntry = state.workEntry.copyWith(isHomeOffice: value);
    if (updatedEntry.workStart == null) {
      if (!ref.mounted || ctx.gen != _initGen) return true;
      state = state.copyWith(workEntry: updatedEntry);
      return true;
    }
    return _recalculateStateAndSave(updatedEntry, ctx: ctx);
  }

  /// Setzt die Arbeitsorte des aktuellen Eintrags (#526, Muster
  /// [setHomeOffice]). Die Liste wird wie im Backend bereinigt; `[]` entfernt
  /// alle Orte. Ohne `workStart` wird nur der State geändert (der Start
  /// schreibt die Orte mit, kein Tag ohne Zeiten); sonst speichert die Aktion
  /// den Eintrag, ohne Timer, Pausen oder andere Felder anzufassen.
  Future<bool> setWorkLocations(List<String> locations) =>
      _runAction(() => _setWorkLocationsBody(locations));

  Future<bool> _setWorkLocationsBody(List<String> locations) async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final updatedEntry = state.workEntry
        .copyWith(workLocations: normalizeWorkLocations(locations));
    if (updatedEntry.workStart == null) {
      if (!ref.mounted || ctx.gen != _initGen) return true;
      state = state.copyWith(workEntry: updatedEntry);
      return true;
    }
    return _recalculateStateAndSave(updatedEntry, ctx: ctx);
  }

  Future<bool> setManualStartTime(TimeOfDay time) =>
      _runAction(() => _setManualStartTimeBody(time));

  Future<bool> _setManualStartTimeBody(TimeOfDay time) async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final oldDate = state.workEntry.workStart ?? entryDay(state.workEntry);
    final newStart = DateTime(
        oldDate.year, oldDate.month, oldDate.day, time.hour, time.minute);
    var updatedEntry = state.workEntry.copyWith(workStart: newStart);

    logger.i('[Dashboard] Setze manuelle Startzeit: $newStart');

    // Berechne automatische Pausen nur wenn:
    // 1. Start UND End vorhanden sind
    // 2. Keine laufende Pause existiert
    // 3. Eintrag ist vom Typ Arbeit (nicht Urlaub/Krank/Feiertag)
    final hasRunningBreak = updatedEntry.breaks.any((b) => b.end == null);
    if (updatedEntry.workStart != null &&
        updatedEntry.workEnd != null &&
        !hasRunningBreak &&
        updatedEntry.type == WorkEntryType.work) {
      logger.i('[Dashboard] Berechne automatische Pausen...');
      updatedEntry =
          BreakCalculatorService.calculateAndApplyBreaks(updatedEntry);
      logger.i(
          '[Dashboard] Automatische Pausen berechnet: ${updatedEntry.breaks.length} Pausen');
    }

    final ok = await _recalculateStateAndSave(updatedEntry, ctx: ctx);
    if (ok) logger.i('[Dashboard] Startzeit gespeichert');
    return ok;
  }

  Future<bool> setManualEndTime(TimeOfDay time) =>
      _runAction(() => _setManualEndTimeBody(time));

  Future<bool> _setManualEndTimeBody(TimeOfDay time) async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final oldDate = state.workEntry.workEnd ??
        state.workEntry.workStart ??
        entryDay(state.workEntry);
    final newEnd = DateTime(
        oldDate.year, oldDate.month, oldDate.day, time.hour, time.minute);
    var updatedEntry = state.workEntry.copyWith(workEnd: newEnd);

    logger.i('[Dashboard] Setze manuelle Endzeit: $newEnd');

    // Berechne automatische Pausen nur wenn:
    // 1. Start UND End vorhanden sind
    // 2. Keine laufende Pause existiert
    // 3. Eintrag ist vom Typ Arbeit (nicht Urlaub/Krank/Feiertag)
    final hasRunningBreak = updatedEntry.breaks.any((b) => b.end == null);
    if (updatedEntry.workStart != null &&
        updatedEntry.workEnd != null &&
        !hasRunningBreak &&
        updatedEntry.type == WorkEntryType.work) {
      logger.i('[Dashboard] Berechne automatische Pausen...');
      updatedEntry =
          BreakCalculatorService.calculateAndApplyBreaks(updatedEntry);
      logger.i(
          '[Dashboard] Automatische Pausen berechnet: ${updatedEntry.breaks.length} Pausen');
    }

    final ok = await _recalculateStateAndSave(updatedEntry, ctx: ctx);
    if (ok) logger.i('[Dashboard] Endzeit gespeichert');
    return ok;
  }

  Future<bool> clearEndTime() => _runAction(() => _clearEndTimeBody());

  Future<bool> _clearEndTimeBody() async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    logger.i('[Dashboard] Entferne Endzeit...');

    // Manuelles Kopieren, da copyWith null-Werte ignoriert
    final updatedEntry = WorkEntryEntity(
      id: state.workEntry.id,
      date: state.workEntry.date,
      workStart: state.workEntry.workStart,
      workEnd: null, // Explizit null setzen
      breaks: state.workEntry.breaks,
      manualOvertime: state.workEntry.manualOvertime,
      isManuallyEntered: state.workEntry.isManuallyEntered,
      description: state.workEntry.description,
      type: state.workEntry.type,
      isHomeOffice: state.workEntry.isHomeOffice,
      workLocations: state.workEntry.workLocations,
    );

    final ok = await _recalculateStateAndSave(updatedEntry, ctx: ctx);
    if (ok) logger.i('[Dashboard] Endzeit entfernt');
    return ok;
  }

  Future<bool> startOrStopBreak() => _runAction(() => _startOrStopBreakBody());

  Future<bool> _startOrStopBreakBody() async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final toggleBreak = ref.read(toggleBreakUseCaseProvider);
    final updatedEntry = await toggleBreak.call(state.workEntry);
    return _recalculateStateAndSave(updatedEntry, ctx: ctx);
  }

  Future<bool> deleteBreak(String breakId) =>
      _runAction(() => _deleteBreakBody(breakId));

  Future<bool> _deleteBreakBody(String breakId) async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final updatedBreaks =
        state.workEntry.breaks.where((b) => b.id != breakId).toList();
    final updatedEntry = state.workEntry.copyWith(breaks: updatedBreaks);
    return _recalculateStateAndSave(updatedEntry, ctx: ctx);
  }

  Future<bool> updateBreak(BreakEntity breakEntity) =>
      _runAction(() => _updateBreakBody(breakEntity));

  Future<bool> _updateBreakBody(BreakEntity breakEntity) async {
    if (!await _ensureCurrentDay()) return false;
    final ctx = _beginAction();
    final updatedBreaks = state.workEntry.breaks.map((b) {
      return b.id == breakEntity.id ? breakEntity : b;
    }).toList();
    final updatedEntry = state.workEntry.copyWith(breaks: updatedBreaks);
    return _recalculateStateAndSave(updatedEntry, ctx: ctx);
  }
}

final dashboardViewModelProvider =
    NotifierProvider<DashboardViewModel, DashboardState>(
        DashboardViewModel.new);

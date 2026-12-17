import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter_work_time/core/utils/logger.dart';

import '../../domain/entities/overtime_balance.dart';
import '../../domain/entities/overtime_correction_result.dart';
import '../../domain/entities/overtime_freshness.dart';
import '../../domain/entities/work_entry_entity.dart';
import '../../domain/repositories/overtime_repository.dart';
import '../../domain/utils/overtime_balance_calculator.dart';
import '../../domain/utils/overtime_ledger_rules.dart';
import '../../domain/utils/report_calculator.dart' show ReportSettings;
import 'package:flutter_work_time/core/utils/time_precision.dart';
import 'guest_overtime_ledger_store.dart';
import 'local_work_repository_impl.dart';
import 'settings_repository_impl.dart';

/// Lokales Repository für Überstunden ohne User-ID.
/// Funktioniert auch ohne Login.
///
/// **Gast-Saldo (#536, Plan 2.6, F10):** Vor dem Umstellungstag
/// ([guestLedgerStartDate], lokaler Kalendertag) gilt der gespeicherte Saldo
/// (`legacy`). Ab dann stellt der erste [loadBalance] einmalig nach Plan 2.4
/// um ([activateOvertimeLedger], Startwert aus dem lokalen Saldo, Ablage
/// [GuestOvertimeLedgerStore]); danach rechnet [calculateOvertimeBalance]
/// über die lokalen Einträge, und [getOvertime] liefert den Saldo am Ende
/// von heute (Uhr [_clock]). Der alte lokale Saldo bleibt stehen, wird aber
/// nicht mehr gelesen.
class LocalOvertimeRepositoryImpl implements OvertimeRepository {
  static const String _overtimeKey = 'local_overtime_minutes';
  static const String _overtimeDateKey = 'local_overtime_date';

  final SharedPreferences _prefs;
  final DateTime Function() _clock;
  final ReportSettings Function() _settings;
  final List<WorkEntryEntity> Function() _entries;
  final DateTime _ledgerStart;

  /// [clock] liefert „heute“ für [getOvertime] und den Zeitpunkt der
  /// Umstellung (Default `DateTime.now`, im Betrieb `clockProvider`).
  /// [settings] und [entries] lesen Soll und Einträge des Gasts (Default:
  /// die Gast-Schlüssel in [_prefs]). [ledgerStart] nur für Tests.
  LocalOvertimeRepositoryImpl(
    this._prefs, {
    DateTime Function()? clock,
    ReportSettings Function()? settings,
    List<WorkEntryEntity> Function()? entries,
    DateTime? ledgerStart,
  })  : _clock = clock ?? DateTime.now,
        _settings = settings ??
            (() => SettingsRepositoryImpl.readGuestTargetSettings(_prefs)),
        _entries = entries ??
            (() => LocalWorkRepositoryImpl(_prefs).readAllLocalEntries()),
        _ledgerStart = ledgerStart ?? guestLedgerStartDate;

  GuestOvertimeLedgerStore get _store => GuestOvertimeLedgerStore(_prefs);

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Lokal (Gast-Modus) ist der Saldo immer aktuell (#573).
  @override
  OvertimeFreshness get overtimeFreshness => OvertimeFreshness.current;

  @override
  Duration getOvertime() {
    final doc = _store.read();
    if (doc != null) return _ledgerBalance(doc, _dayOf(_clock())).balance;
    return _legacyOvertime();
  }

  Duration _legacyOvertime() {
    final minutes = _prefs.getInt(_overtimeKey) ?? 0;
    logger.i(
        '[LocalOvertimeRepository] getOvertime, key: $_overtimeKey, value: $minutes min');
    return Duration(minutes: minutes);
  }

  @override
  Future<void> saveOvertime(Duration overtime,
      {bool keepLastUpdated = false}) async {
    // keepLastUpdated ist hier wirkungslos: lokal wird das Datum nur über
    // saveLastUpdateDate geschrieben, nie in saveOvertime (#406).
    logger.i(
        '[LocalOvertimeRepository] saveOvertime, key: $_overtimeKey, value: ${toStoredMinutes(overtime)} min');
    final success =
        await _prefs.setInt(_overtimeKey, toStoredMinutes(overtime));
    logger.i('[LocalOvertimeRepository] Save success: $success');

    // Verifiziere, dass der Wert gespeichert wurde
    final savedValue = _prefs.getInt(_overtimeKey);
    logger.i(
        '[LocalOvertimeRepository] Verification - saved value: $savedValue min');
  }

  @override
  DateTime? getLastUpdateDate() {
    final dateString = _prefs.getString(_overtimeDateKey);
    return dateString != null ? DateTime.tryParse(dateString) : null;
  }

  @override
  Future<void> saveLastUpdateDate(DateTime date) async {
    await _prefs.setString(_overtimeDateKey, date.toIso8601String());
  }

  @override
  Future<Duration> ensureOvertimeLoaded() async => getOvertime();

  @override
  Future<DateTime?> ensureLastUpdateLoaded() async => getLastUpdateDate();

  @override
  OvertimeMode? get knownMode =>
      _store.read() != null ? OvertimeMode.ledger : null;

  @override
  Future<OvertimeBalance> loadBalance(DateTime date) async {
    final day = _dayOf(date);
    var doc = _store.read();
    if (doc == null && day.isBefore(_ledgerStart)) {
      return OvertimeBalance.legacy(
          date: day,
          balance: _legacyOvertime(),
          lastUpdated: getLastUpdateDate());
    }
    if (doc == null) {
      doc = _activate(day);
      await _store.write(doc);
      logger.i('[LocalOvertimeRepository] Gast-Saldo umgestellt');
    }
    return _ledgerBalance(doc, day);
  }

  /// Gast-Saldo für die Übernahme nach der Anmeldung (#536, R6): mit
  /// Gast-Ledger der Saldo am Ende von [date] (lokale Einträge), sonst der
  /// gespeicherte Wert. Muss **vor** der Übernahme der Einträge gelesen
  /// werden (danach sind sie gelöscht).
  Duration transferOvertime(DateTime date) {
    final doc = _store.read();
    if (doc == null) return _legacyOvertime();
    return _ledgerBalance(doc, _dayOf(date)).balance;
  }

  /// Entfernt den Gast-Ledger nach der Übernahme.
  Future<void> clearLedger() => _store.clear();

  /// Umstellung am Bezugstag [day] (Plan 2.4): Startwert aus dem lokalen
  /// Saldo, Stichtag [day], erster Eintrag der Soll-Historie = heutige
  /// Einstellungen.
  GuestLedgerDoc _activate(DateTime day) {
    final legacyMinutes = _prefs.getInt(_overtimeKey);
    final legacyLastUpdated = getLastUpdateDate();
    final settings = _settings();
    final target = ReportSettings(
      weeklyTargetHours: settings.weeklyTargetHours,
      workdays: [...settings.workdays]..sort(),
    );
    final activation = activateOvertimeLedger(
      _entries(),
      legacyMinutes: legacyMinutes,
      legacyLastUpdated: legacyLastUpdated,
      activationDate: day,
      settings: target,
    );
    return GuestLedgerDoc(
      startDate: activation.startDate,
      startMinutes: activation.startMinutes,
      activatedAt: _clock(),
      legacyMinutes: legacyMinutes,
      legacyLastUpdated: legacyLastUpdated,
      startAdjustmentMinutes: activation.startAdjustmentMinutes,
      targetHistory: [
        TargetPeriod(from: activation.startDate, settings: target)
      ],
    );
  }

  // ── Korrekturbuchungen im Gast-Ledger (#536, M4) ──────────────────────────
  // Gleiche Regeln wie das Backend (`OvertimeCorrectionRequest`,
  // `AddCorrectionAsync`), gleiche `code`s.

  static const _maxCorrectionMinutes = 100000;
  static const _maxCorrections = 500;
  static const _maxNoteLength = 200;

  GuestLedgerDoc _requireLedger() {
    final doc = _store.read();
    if (doc == null) {
      throw const OvertimeCorrectionException(
          OvertimeCorrectionException.ledgerInactive);
    }
    return doc;
  }

  @override
  Future<List<OvertimeCorrection>> loadCorrections() async {
    final list = [..._requireLedger().corrections]..sort((a, b) {
        final byDay = b.date.compareTo(a.date);
        return byDay != 0 ? byDay : b.createdAt.compareTo(a.createdAt);
      });
    return [for (final c in list) _toCorrection(c)];
  }

  /// Differenz zum Saldo am Ende von [date] (Korrekturen nach [date] zählen
  /// nicht), kaufmännisch auf Minuten ([differenceToTarget]); 0 bucht nichts.
  @override
  Future<OvertimeCorrectionResult> adjustBalanceTo(
      DateTime date, Duration target,
      {String? note}) async {
    final day = _dayOf(date);
    final trimmed = note?.trim();
    if (trimmed != null && trimmed.length > _maxNoteLength) {
      throw const OvertimeCorrectionException(
          OvertimeCorrectionException.invalidNote,
          field: 'note');
    }
    if (target.inMilliseconds % Duration.millisecondsPerMinute != 0 ||
        target.inMinutes.abs() > _maxCorrectionMinutes) {
      throw const OvertimeCorrectionException(
          OvertimeCorrectionException.invalidAmount,
          field: 'targetBalanceMs');
    }
    final doc = _requireLedger();
    if (day.isBefore(doc.startDate)) {
      throw const OvertimeCorrectionException(
          OvertimeCorrectionException.beforeStart,
          field: 'date');
    }
    if (doc.corrections.length >= _maxCorrections) {
      throw const OvertimeCorrectionException(
          OvertimeCorrectionException.tooManyCorrections);
    }
    final before = _ledgerBalance(doc, day);
    final diff = differenceToTarget(target, before.balance);
    if (diff == Duration.zero) {
      return OvertimeCorrectionResult(balance: before);
    }
    if (diff.inMinutes.abs() > _maxCorrectionMinutes) {
      throw const OvertimeCorrectionException(
          OvertimeCorrectionException.invalidAmount,
          field: 'targetBalanceMs');
    }
    final correction = GuestLedgerCorrection(
      id: const Uuid().v4().replaceAll('-', ''),
      date: day,
      minutes: diff.inMinutes,
      note: (trimmed == null || trimmed.isEmpty) ? null : trimmed,
      createdAt: _clock(),
    );
    final updated = doc.copyWith(corrections: [...doc.corrections, correction]);
    await _store.write(updated);
    logger.i('[LocalOvertimeRepository] Gast-Korrektur gebucht');
    return OvertimeCorrectionResult(
        correction: _toCorrection(correction),
        balance: _ledgerBalance(updated, day));
  }

  @override
  Future<void> deleteCorrection(String id) async {
    final doc = _requireLedger();
    final remaining = [
      for (final c in doc.corrections)
        if (c.id != id) c
    ];
    if (remaining.length == doc.corrections.length) {
      throw const OvertimeCorrectionException(
          OvertimeCorrectionException.notFound);
    }
    await _store.write(doc.copyWith(corrections: remaining));
  }

  static OvertimeCorrection _toCorrection(GuestLedgerCorrection c) =>
      OvertimeCorrection(
        id: c.id,
        date: c.date,
        amount: Duration(minutes: c.minutes),
        note: c.note,
        createdAt: c.createdAt,
      );

  OvertimeBalance _ledgerBalance(GuestLedgerDoc doc, DateTime day) {
    final result =
        calculateOvertimeBalance(_entries(), doc.toLedger(), day, _settings());
    return OvertimeBalance(
      mode: OvertimeMode.ledger,
      date: day,
      balance: result.balance,
      referenceDay: result.referenceDay,
      startDate: result.startDate,
      startBalance: result.startBalance,
      corrections: result.corrections,
      openEntryDates: result.openEntryDates,
      months: result.months,
    );
  }
}

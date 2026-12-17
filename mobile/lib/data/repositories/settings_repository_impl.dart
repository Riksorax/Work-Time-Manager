import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/core/utils/logger.dart';
import 'package:flutter_work_time/core/utils/timezone_utils.dart';

import '../../domain/entities/app_theme_mode.dart';
import '../../domain/entities/bundesland.dart';
import '../../domain/repositories/settings_repository.dart';
import '../../domain/utils/leave_balance_utils.dart';
import '../../domain/utils/report_calculator.dart' show ReportSettings;
import '../datasources/remote/firestore_datasource.dart';
import 'guest_overtime_ledger_store.dart';
import 'settings_sync_queue.dart';

class SettingsRepositoryImpl implements SettingsRepository {
  // Theme ist global (nicht userId-spezifisch)
  static const String _themeModeKey = 'theme_mode';
  // Rechtliche Zustimmungen sind global (nicht userId-spezifisch)
  static const String _acceptedTermsOfServiceKey = 'accepted_terms_of_service';
  static const String _acceptedPrivacyPolicyKey = 'accepted_privacy_policy';
  // Benachrichtigungen sind global (nicht userId-spezifisch)
  static const String _notificationsEnabledKey = 'notifications_enabled';
  static const String _notificationTimeKey = 'notification_time';
  static const String _notificationDaysKey = 'notification_days';
  static const String _notifyWorkStartKey = 'notify_work_start';
  static const String _notifyWorkEndKey = 'notify_work_end';
  static const String _notifyBreaksKey = 'notify_breaks';
  // Alter globaler Key (vor #279, nicht profil-/kontospezifisch) - nur noch
  // als Fallback beim Lesen relevant.
  static const String _legacyGlobalBundeslandKey = 'bundesland';
  static const String _warnOnOvertimeThresholdKey =
      'warn_on_overtime_threshold';
  static const String _overtimeThresholdHoursKey = 'overtime_threshold_hours';
  static const String _warnOnUndertimeThresholdKey =
      'warn_on_undertime_threshold';
  static const String _undertimeThresholdHoursKey = 'undertime_threshold_hours';
  // Zeitformat ist geräteweit, nicht userId-spezifisch (wie Theme/Benachrichtigungen).
  static const String _use24HourFormatKey = 'use_24_hour_format';
  // Sprache ist geräteweit, nicht userId-spezifisch (wie Zeitformat) - siehe #221.
  static const String _localeKey = 'locale';

  final SharedPreferences _prefs;
  final FirestoreDataSource _firestoreDataSource;
  final String _userId;

  /// Aktives Arbeitszeit-Profil (siehe #138). Soll-Wochenstunden, Arbeitstage,
  /// Urlaubsanspruch und Bundesland sind profil-spezifisch - alle anderen
  /// Einstellungen (Theme, Benachrichtigungen, Zeitformat, Sprache, ...)
  /// bleiben bewusst geräte-/kontoweit (siehe Kommentare unten).
  final String? _profileId;

  /// Warteschlange der noch nicht gespeicherten Änderungen (#597). Im
  /// Betrieb die gemeinsame Instanz aus `settingsSyncQueueProvider`; ohne
  /// Angabe eine eigene (Tests, Aufrufer ohne Provider).
  final SettingsSyncQueue _queue;

  /// Uhr für den Bezugstag `effectiveDate` (lokaler Kalendertag).
  final DateTime Function() _clock;

  /// Zeitlimit eines PATCH-Aufrufs; danach gilt er als Netzwerkfehler und die
  /// Änderung bleibt in der Warteschlange.
  static const sendTimeout = Duration(seconds: 30);

  SettingsRepositoryImpl(this._prefs, this._firestoreDataSource, this._userId,
      [this._profileId,
      SettingsSyncQueue? syncQueue,
      DateTime Function()? clock])
      : _queue = syncQueue ?? SettingsSyncQueue(_prefs),
        _clock = clock ?? DateTime.now;

  bool get _isGuest => _userId == 'local' || _userId.isEmpty;

  /// Schlüssel der Warteschlange (`pending_settings_<uid>[_<profil>]`).
  String get _pendingKey => SettingsSyncQueue.keyFor(_userId, _profileId);

  String get _profileSuffix =>
      (_profileId == null || _profileId == 'default') ? '' : '_$_profileId';

  // Generiere userId- (und profil-)spezifische Keys für Einstellungen
  String get _targetHoursKey => 'target_weekly_hours_$_userId$_profileSuffix';
  String get _workdaysKey => 'workdays_$_userId$_profileSuffix';
  // Urlaubsanspruch ist profil-spezifisch (siehe #278).
  String get _vacationDaysKey =>
      'vacation_days_per_year_$_userId$_profileSuffix';
  // Bundesland ist profil-spezifisch (siehe #279).
  String get _bundeslandKey => 'bundesland_$_userId$_profileSuffix';
  // Dashboard-Anzeige (#526) ist profil-spezifisch wie im Backend
  // (`settings/current` je Profil).
  String get _showWorkLocationKey =>
      'show_work_location_on_dashboard_$_userId$_profileSuffix';
  String get _showHomeOfficeKey =>
      'show_home_office_on_dashboard_$_userId$_profileSuffix';
  // Vor dem Login gewähltes Bundesland (Nutzer 'local', gleiches Profil).
  String get _localBundeslandKey => 'bundesland_local$_profileSuffix';
  // Alter Schlüssel (reine Anzahl statt konkreter Wochentage) - nur noch
  // zur Migration bestehender Nutzer beim ersten Lesen relevant (#217).
  String get _legacyWorkdaysPerWeekKey =>
      'workdays_per_week_$_userId$_profileSuffix';

  @override
  AppThemeMode getThemeMode() {
    final themeModeString = _prefs.getString(_themeModeKey);
    if (themeModeString == 'dark') {
      return AppThemeMode.dark;
    } else if (themeModeString == 'light') {
      return AppThemeMode.light;
    } else {
      return AppThemeMode.system;
    }
  }

  @override
  Future<void> setThemeMode(AppThemeMode mode) async {
    await _prefs.setString(_themeModeKey, mode.name);
  }

  @override
  double getTargetWeeklyHours() {
    final value = _prefs.getDouble(_targetHoursKey);
    return value ?? 40.0;
  }

  @override
  Future<void> setTargetWeeklyHours(double hours) async {
    logger.i(
        '[SettingsRepository] setTargetWeeklyHours for user $_userId: $hours');
    await _prefs.setDouble(_targetHoursKey, hours);
    await _enqueue({'weeklyTargetHours': hours});
  }

  @override
  List<int> getWorkdays() =>
      _readWorkdays(_prefs, _workdaysKey, _legacyWorkdaysPerWeekKey);

  static List<int> _readWorkdays(
      SharedPreferences prefs, String workdaysKey, String legacyKey) {
    final stored = prefs.getString(workdaysKey);
    if (stored != null && stored.isNotEmpty) {
      return stored.split(',').map(int.parse).toList();
    }
    // Migration: bestehende Nutzer hatten nur eine Anzahl gespeichert -
    // das entsprach implizit "die ersten N Tage ab Montag" (siehe #217).
    final legacyCount = prefs.getInt(legacyKey);
    if (legacyCount != null) {
      return List.generate(legacyCount.clamp(0, 7), (i) => i + 1);
    }
    return const [1, 2, 3, 4, 5];
  }

  /// Wochenstunden und Arbeitstage des Gasts (Nutzer `local`, Standard-
  /// Profil) für den Gast-Saldo (#536), ohne Repository-Instanz.
  static ReportSettings readGuestTargetSettings(SharedPreferences prefs) =>
      ReportSettings(
        weeklyTargetHours: prefs.getDouble('target_weekly_hours_local') ?? 40.0,
        workdays:
            _readWorkdays(prefs, 'workdays_local', 'workdays_per_week_local'),
      );

  @override
  Future<void> setWorkdays(List<int> days) async {
    logger.i('[SettingsRepository] setWorkdays for user $_userId: $days');
    await _prefs.setString(_workdaysKey, days.join(','));
    await _enqueue({'workdays': days});
  }

  @override
  int getVacationDaysPerYear() {
    try {
      final value = _prefs.getInt(_vacationDaysKey);
      if (value != null && value >= 0 && value <= maxVacationDaysPerYear) {
        return value;
      }
    } catch (_) {
      // Fremdtyp unter dem Key - auf Default zurückfallen.
    }
    return defaultVacationDaysPerYear;
  }

  @override
  Future<void> setVacationDaysPerYear(int days) async {
    logger.i(
        '[SettingsRepository] setVacationDaysPerYear for user $_userId: $days');
    await _prefs.setInt(_vacationDaysKey, days);
    await _enqueue({'vacationDaysPerYear': days});
  }

  @override
  bool getShowWorkLocationOnDashboard() =>
      _readBool(_showWorkLocationKey) ?? defaultShowWorkLocationOnDashboard;

  @override
  Future<void> setShowWorkLocationOnDashboard(bool value) async {
    await _prefs.setBool(_showWorkLocationKey, value);
    await _enqueue({'showWorkLocationOnDashboard': value});
  }

  @override
  bool getShowHomeOfficeOnDashboard() =>
      _readBool(_showHomeOfficeKey) ?? defaultShowHomeOfficeOnDashboard;

  @override
  Future<void> setShowHomeOfficeOnDashboard(bool value) async {
    await _prefs.setBool(_showHomeOfficeKey, value);
    await _enqueue({'showHomeOfficeOnDashboard': value});
  }

  bool? _readBool(String key) {
    try {
      return _prefs.getBool(key);
    } catch (_) {
      // Fremdtyp unter dem Key - auf Default zurückfallen.
      return null;
    }
  }

  /// Beim Start bzw. Login: Server-Einstellungen in die SharedPreferences
  /// übernehmen. Nur weeklyTargetHours, workdays, vacationDaysPerYear,
  /// bundesland und die Dashboard-Anzeige (#526) werden abgeglichen —
  /// Benachrichtigungen sind gerätespezifisch.
  ///
  /// **Startregel (#597):** Felder mit einer noch nicht gespeicherten lokalen
  /// Änderung (Warteschlange) behalten den lokalen Wert; danach wird die
  /// Warteschlange gesendet. So gewinnt eine ungesicherte Änderung gegen den
  /// Serverstand.
  ///
  /// Liefert `true`, wenn sich dadurch das Bundesland oder die
  /// Dashboard-Anzeige geändert hat (damit die UI neu laden kann, siehe #279).
  Future<bool> syncFromFirestore() async {
    if (_isGuest) return false;
    var changed = false;
    try {
      final since = _queue.sequence;
      final data = await _firestoreDataSource.getSettings(_userId,
          profileId: _profileId);
      if (data != null) {
        changed = await _applyServerSettings(data, since: since);
        logger.i('[SettingsRepository] Einstellungen vom Server geladen.');
      }
    } catch (e, st) {
      if (isExpectedLoadFailure(e)) {
        logger.i('[SettingsRepository] Server-Einstellungen nicht geladen: '
            '${errorLabel(e)}');
      } else {
        logger.w(
            '[SettingsRepository] Server-Einstellungen nicht geladen: '
            '${errorLabel(e)}',
            stackTrace: st);
      }
    }
    if (_queue.pending(_pendingKey).isNotEmpty) unawaited(flush());
    return changed;
  }

  /// Übernimmt [data] (Form wie `GET /api/settings`) für alle Felder ohne
  /// ausstehende lokale Änderung. Ebenso übersprungen werden Felder, die
  /// nach dem Zählerstand [since] (vor dem Abruf) geändert wurden: deren
  /// Änderung kann während des Abrufs schon gesendet worden sein, [data] wäre
  /// dann älter. Liefert `true`, wenn sich Bundesland oder Dashboard-Anzeige
  /// geändert haben.
  Future<bool> _applyServerSettings(Map<String, dynamic> data,
      {required int since}) async {
    final pending = _queue.pending(_pendingKey);
    bool keepLocal(String field) =>
        pending.containsKey(field) ||
        _queue.changedSince(_pendingKey, field, since);

    final before = getBundesland();
    final displayBefore =
        (getShowWorkLocationOnDashboard(), getShowHomeOfficeOnDashboard());
    if (!keepLocal('weeklyTargetHours') && data['weeklyTargetHours'] is num) {
      await _prefs.setDouble(
          _targetHoursKey, (data['weeklyTargetHours'] as num).toDouble());
    }
    if (!keepLocal('workdays')) {
      if (data['workdays'] != null) {
        final days =
            (data['workdays'] as List).map((e) => (e as num).toInt()).toList();
        await _prefs.setString(_workdaysKey, days.join(','));
      } else if (data['workdaysPerWeek'] != null) {
        final legacyCount = (data['workdaysPerWeek'] as num).toInt();
        await _prefs.setString(
          _workdaysKey,
          List.generate(legacyCount.clamp(0, 7), (i) => i + 1).join(','),
        );
      }
    }
    final vacation = data['vacationDaysPerYear'];
    if (!keepLocal('vacationDaysPerYear') &&
        vacation is num &&
        vacation == vacation.toInt() &&
        vacation >= 0 &&
        vacation <= maxVacationDaysPerYear) {
      await _prefs.setInt(_vacationDaysKey, vacation.toInt());
    }
    if (!keepLocal('bundesland')) {
      await _syncBundeslandFromRemote(data['bundesland']);
    }
    // GET liefert konkrete Werte; Fremdtypen/fehlend ignorieren.
    final showLocation = data['showWorkLocationOnDashboard'];
    if (!keepLocal('showWorkLocationOnDashboard') && showLocation is bool) {
      await _prefs.setBool(_showWorkLocationKey, showLocation);
    }
    final showHomeOffice = data['showHomeOfficeOnDashboard'];
    if (!keepLocal('showHomeOfficeOnDashboard') && showHomeOffice is bool) {
      await _prefs.setBool(_showHomeOfficeKey, showHomeOffice);
    }
    final displayAfter =
        (getShowWorkLocationOnDashboard(), getShowHomeOfficeOnDashboard());
    return getBundesland() != before || displayAfter != displayBefore;
  }

  Future<void> _syncBundeslandFromRemote(Object? remote) async {
    if (remote is String && remote.isNotEmpty) {
      // Nur gültige Namen übernehmen, Unbekanntes ignorieren.
      if (bundeslandFromName(remote) != null) {
        await _prefs.setString(_bundeslandKey, remote);
      }
      return;
    }
    if (remote != null && remote is! String) return; // Fremdtyp
    // Remote leer/nicht vorhanden.
    if (_hasOwnBundeslandKey()) {
      // Remote leer = nicht gewählt.
      await _prefs.setString(_bundeslandKey, '');
      return;
    }
    // Legacy-Migration: lokal gewählt (Fallback-Kette), aber noch nie
    // hochgeladen -> hochladen und in den neuen Key übernehmen.
    final legacy = getBundesland();
    if (legacy != null) {
      await _prefs.setString(_bundeslandKey, legacy.name);
      await _enqueue({'bundesland': legacy.name});
    }
  }

  bool _hasOwnBundeslandKey() {
    try {
      return _prefs.getString(_bundeslandKey) != null;
    } catch (_) {
      return true;
    }
  }

  /// Trägt eine Änderung in die Warteschlange ein und stößt das Senden an,
  /// ohne darauf zu warten (Gast: nur lokal).
  Future<void> _enqueue(Map<String, Object?> fields) async {
    if (_isGuest) {
      // Gast mit Ledger (#536, Plan 1.5): Soll-Änderungen gelten ab heute.
      if (fields.containsKey('weeklyTargetHours') ||
          fields.containsKey('workdays')) {
        await _recordGuestTargetChange();
      }
      return;
    }
    await _queue.add(_pendingKey, fields);
    unawaited(flush());
  }

  Future<void> _recordGuestTargetChange() async {
    if (_profileSuffix.isNotEmpty) return;
    try {
      await GuestOvertimeLedgerStore(_prefs).recordTargetChange(
          ReportSettings(
              weeklyTargetHours: getTargetWeeklyHours(),
              workdays: getWorkdays()),
          _clock());
    } catch (e) {
      logger.w('[SettingsRepository] Gast-Soll-Historie nicht gespeichert '
          '(${e.runtimeType})');
    }
  }

  /// Sendet die Warteschlange (#597): serialisiert je Nutzer und Profil, als
  /// **ein** `PATCH` mit allen ausstehenden Feldern. Wirft nie; Fehler bleiben
  /// in der Warteschlange (Netz, Server) bzw. werden verworfen (vom Server
  /// abgelehnt, 4xx).
  Future<void> flush() {
    if (_isGuest) return Future.value();
    return _queue.run(_pendingKey, _sendOnce);
  }

  @override
  Future<void>? whenSynced({Duration timeout = const Duration(seconds: 5)}) {
    if (_isGuest ||
        (!_queue.isRunning(_pendingKey) &&
            _queue.pending(_pendingKey).isEmpty)) {
      return null;
    }
    return flush().timeout(timeout, onTimeout: () {
      logger.i('[SettingsRepository] Einstellungen nach '
          '${timeout.inSeconds} s noch nicht gespeichert');
    });
  }

  /// Ein Sendeversuch. `true` = weitermachen (gespeichert oder abgelehntes
  /// Feld verworfen), `false` = später erneut (Netz-/Serverfehler).
  Future<bool> _sendOnce() async {
    final fields = _queue.pending(_pendingKey);
    if (fields.isEmpty) return false;
    // Bezugstag nur bei Änderungen, die das Soll betreffen (Soll-Historie im
    // Backend, #536).
    final affectsTarget = fields.containsKey('weeklyTargetHours') ||
        fields.containsKey('workdays');
    try {
      await _firestoreDataSource
          .patchSettings(_userId, fields,
              profileId: _profileId,
              effectiveDate: affectsTarget ? _clock() : null)
          .timeout(sendTimeout);
      await _queue.removeIfUnchanged(_pendingKey, fields);
      logger.i('[SettingsRepository] Einstellungen gespeichert '
          '(${fields.keys.join(', ')})');
      _queue.onSynced?.call();
      return true;
    } catch (e, st) {
      if (e is ApiException && isRejectedSettingsStatus(e.statusCode)) {
        await _discardRejected(e, fields);
        return true;
      }
      if (isExpectedLoadFailure(e)) {
        logger.i('[SettingsRepository] Einstellungen nicht gespeichert, '
            'später erneut: ${errorLabel(e)}');
      } else {
        logger.e(
            '[SettingsRepository] Einstellungen nicht gespeichert, '
            'später erneut: ${errorLabel(e)}',
            stackTrace: st);
      }
      return false;
    }
  }

  /// Der Server hat den Patch abgelehnt (4xx): ein erneutes Senden würde
  /// wieder scheitern. Verworfen wird das gemeldete Feld (`field` der
  /// Problem-Details), sonst der ganze Patch; danach gilt lokal wieder der
  /// Serverwert. Nur `logger.i` mit Status und Code, keine Werte.
  Future<void> _discardRejected(
      ApiException e, Map<String, Object?> sent) async {
    final field = e.field?.toLowerCase();
    final match = field == null
        ? null
        : sent.keys.where((k) => k.toLowerCase() == field).firstOrNull;
    final rejected = match == null ? sent : {match: sent[match]};
    logger.i('[SettingsRepository] Einstellungen vom Server abgelehnt '
        '(${errorLabel(e)}, ${e.code ?? '-'}), verworfen: '
        '${rejected.keys.join(', ')}');
    await _queue.removeIfUnchanged(_pendingKey, rejected);
    try {
      final since = _queue.sequence;
      final data = await _firestoreDataSource.getSettings(_userId,
          profileId: _profileId);
      if (data != null) await _applyServerSettings(data, since: since);
    } catch (err, st) {
      if (isExpectedLoadFailure(err)) {
        logger.i('[SettingsRepository] Serverstand nach Ablehnung nicht '
            'geladen: ${errorLabel(err)}');
      } else {
        logger.e(
            '[SettingsRepository] Serverstand nach Ablehnung nicht geladen: '
            '${errorLabel(err)}',
            stackTrace: st);
      }
    }
    _queue.onServerStateApplied?.call();
  }

  @override
  bool hasAcceptedTermsOfService() {
    return _prefs.getBool(_acceptedTermsOfServiceKey) ?? false;
  }

  @override
  Future<void> setAcceptedTermsOfService(bool accepted) async {
    await _prefs.setBool(_acceptedTermsOfServiceKey, accepted);
  }

  @override
  bool hasAcceptedPrivacyPolicy() {
    return _prefs.getBool(_acceptedPrivacyPolicyKey) ?? false;
  }

  @override
  Future<void> setAcceptedPrivacyPolicy(bool accepted) async {
    await _prefs.setBool(_acceptedPrivacyPolicyKey, accepted);
  }

  @override
  bool getNotificationsEnabled() {
    return _prefs.getBool(_notificationsEnabledKey) ?? false;
  }

  @override
  Future<void> setNotificationsEnabled(bool enabled) async {
    await _prefs.setBool(_notificationsEnabledKey, enabled);
  }

  @override
  String getNotificationTime() {
    return _prefs.getString(_notificationTimeKey) ?? '18:00';
  }

  @override
  Future<void> setNotificationTime(String time) async {
    await _prefs.setString(_notificationTimeKey, time);
  }

  @override
  List<int> getNotificationDays() {
    final daysString = _prefs.getString(_notificationDaysKey);
    if (daysString == null || daysString.isEmpty) {
      return [1, 2, 3, 4, 5]; // Default: Monday to Friday
    }
    return daysString.split(',').map((e) => int.parse(e)).toList();
  }

  @override
  Future<void> setNotificationDays(List<int> days) async {
    await _prefs.setString(_notificationDaysKey, days.join(','));
  }

  @override
  bool getNotifyWorkStart() {
    return _prefs.getBool(_notifyWorkStartKey) ?? true;
  }

  @override
  Future<void> setNotifyWorkStart(bool enabled) async {
    await _prefs.setBool(_notifyWorkStartKey, enabled);
  }

  @override
  bool getNotifyWorkEnd() {
    return _prefs.getBool(_notifyWorkEndKey) ?? true;
  }

  @override
  Future<void> setNotifyWorkEnd(bool enabled) async {
    await _prefs.setBool(_notifyWorkEndKey, enabled);
  }

  @override
  bool getNotifyBreaks() {
    return _prefs.getBool(_notifyBreaksKey) ?? true;
  }

  @override
  Future<void> setNotifyBreaks(bool enabled) async {
    await _prefs.setBool(_notifyBreaksKey, enabled);
  }

  @override
  Bundesland? getBundesland() {
    try {
      final own = _prefs.getString(_bundeslandKey);
      if (own != null) {
        // '' = bewusst nicht gewählt, kein Fallback.
        return bundeslandFromName(own);
      }
      if (_userId != 'local') {
        final local = _prefs.getString(_localBundeslandKey);
        if (local != null) return bundeslandFromName(local);
      }
      return bundeslandFromName(_prefs.getString(_legacyGlobalBundeslandKey));
    } catch (_) {
      // Fremdtyp unter dem Key - als nicht gewählt behandeln.
      return null;
    }
  }

  @override
  Future<void> setBundesland(Bundesland? bundesland) async {
    if (bundesland == null) {
      // '' statt remove: markiert "bewusst nicht gewählt", damit die
      // Fallback-Kette nicht wieder einen Altwert liefert. Das Backend löscht
      // das Feld ebenfalls nur über ''. Achtung: Das Löschen des globalen
      // Legacy-Keys betrifft alle Profile ohne eigenen Key.
      await _prefs.setString(_bundeslandKey, '');
      await _prefs.remove(_legacyGlobalBundeslandKey);
    } else {
      await _prefs.setString(_bundeslandKey, bundesland.name);
    }
    await _enqueue({'bundesland': bundesland?.name ?? ''});
  }

  @override
  bool getWarnOnOvertimeThreshold() {
    return _prefs.getBool(_warnOnOvertimeThresholdKey) ?? false;
  }

  @override
  Future<void> setWarnOnOvertimeThreshold(bool enabled) async {
    await _prefs.setBool(_warnOnOvertimeThresholdKey, enabled);
  }

  @override
  double getOvertimeThresholdHours() {
    return _prefs.getDouble(_overtimeThresholdHoursKey) ?? 10.0;
  }

  @override
  Future<void> setOvertimeThresholdHours(double hours) async {
    await _prefs.setDouble(_overtimeThresholdHoursKey, hours);
  }

  @override
  bool getWarnOnUndertimeThreshold() {
    return _prefs.getBool(_warnOnUndertimeThresholdKey) ?? false;
  }

  @override
  Future<void> setWarnOnUndertimeThreshold(bool enabled) async {
    await _prefs.setBool(_warnOnUndertimeThresholdKey, enabled);
  }

  @override
  double getUndertimeThresholdHours() {
    return _prefs.getDouble(_undertimeThresholdHoursKey) ?? 10.0;
  }

  @override
  Future<void> setUndertimeThresholdHours(double hours) async {
    await _prefs.setDouble(_undertimeThresholdHoursKey, hours);
  }

  @override
  bool getUse24HourFormat() {
    return _prefs.getBool(_use24HourFormatKey) ?? true;
  }

  @override
  Future<void> setUse24HourFormat(bool use24Hour) async {
    await _prefs.setBool(_use24HourFormatKey, use24Hour);
  }

  @override
  String? getTimezoneOverride() {
    return _prefs.getString(timezoneOverridePrefsKey);
  }

  @override
  Future<void> setTimezoneOverride(String? timezone) async {
    if (timezone == null) {
      await _prefs.remove(timezoneOverridePrefsKey);
    } else {
      await _prefs.setString(timezoneOverridePrefsKey, timezone);
    }
  }

  @override
  String getLocale() {
    return _prefs.getString(_localeKey) ?? 'de';
  }

  @override
  Future<void> setLocale(String locale) async {
    await _prefs.setString(_localeKey, locale);
  }
}

/// Status, bei denen der Server eine Einstellungs-Änderung abgelehnt hat und
/// ein erneutes Senden nicht hilft (#597): 4xx außer 401 (Anmeldung),
/// 408 (Zeitüberschreitung) und 429 (zu viele Anfragen), die vorübergehend
/// sind.
bool isRejectedSettingsStatus(int status) =>
    status >= 400 &&
    status < 500 &&
    status != 401 &&
    status != 408 &&
    status != 429;

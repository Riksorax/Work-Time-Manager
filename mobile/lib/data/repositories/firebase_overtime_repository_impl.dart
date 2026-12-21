import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_work_time/core/utils/logger.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/data/datasources/remote/firestore_datasource.dart';
import 'package:flutter_work_time/domain/entities/overtime_freshness.dart';
import 'package:flutter_work_time/domain/repositories/overtime_repository.dart';
import 'package:flutter_work_time/core/utils/time_precision.dart';
import 'package:flutter_work_time/core/utils/timezone_utils.dart';
import 'package:flutter_work_time/data/models/overtime_balance_model.dart';
import 'package:flutter_work_time/data/repositories/overtime_balance_gate.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/overtime_correction_result.dart';

/// Repository für Überstunden, das Firestore als Backend nutzt.
/// Wird verwendet, wenn der User eingeloggt ist.
///
/// **Zuletzt bekannter Saldo (#573):** Nach jedem erfolgreichen Laden und
/// Speichern merkt sich das Repository Saldo und `lastUpdated` in den
/// SharedPreferences, getrennt je Nutzer und Arbeitszeit-Profil
/// ([minutesKeyFor]/[lastUpdateKeyFor]). Scheitert das Laden mit einem
/// erwartbaren Ladefehler (`isExpectedLoadFailure`: kein Netz, kein
/// angemeldeter Nutzer), liefert es diesen Stand ([OvertimeFreshness.cached]);
/// gibt es keinen, wird der Fehler weitergereicht
/// ([OvertimeFreshness.unknown]). Andere Fehler haben keinen Ersatzwert.
///
/// **Saldo mit Modus (#536):** [loadBalance] ruft `GET /api/overtime/balance`
/// (nach einer laufenden Datenübernahme, [OvertimeBalanceGate]); 404/405
/// einer älteren API fällt auf den alten Weg zurück (Modus `legacy`). Im
/// Modus `ledger` merkt das Repository die ganze Antwort unter
/// [balanceKeyFor] (JSON mit `fetchedAt`), im Modus `legacy` wie bisher
/// Minuten und `lastUpdated`. Ohne Netz liefert [loadBalance] den zuletzt
/// bekannten Stand dieses Profils.
class FirebaseOvertimeRepositoryImpl implements OvertimeRepository {
  final FirestoreDataSource _dataSource;
  final String _userId;

  /// Aktives Arbeitszeit-Profil (siehe #138) - `null`/`'default'` verwendet
  /// den bestehenden, nicht migrierten Datenpfad.
  final String? _profileId;

  /// Speicher für den zuletzt bekannten Saldo (#573); `null` = nicht merken.
  final SharedPreferences? _prefs;

  /// Sperre während der Datenübernahme nach der Anmeldung (#536, R6).
  final OvertimeBalanceGate? _gate;

  /// IANA-Zone des Geräts für `GET /api/overtime/balance`.
  final Future<String> Function() _timeZone;

  /// Uhr für `fetchedAt` des gemerkten Stands.
  final DateTime Function() _clock;

  // Lokaler Cache für schnelle synchrone Reads
  Duration? _cachedOvertime;
  DateTime? _cachedLastUpdate;
  OvertimeFreshness _freshness = OvertimeFreshness.current;

  /// Letzte Antwort von [loadBalance] in dieser Instanz (#536).
  OvertimeBalance? _lastBalance;

  FirebaseOvertimeRepositoryImpl({
    required FirestoreDataSource dataSource,
    required String userId,
    String? profileId,
    SharedPreferences? prefs,
    OvertimeBalanceGate? gate,
    Future<String> Function()? timeZone,
    DateTime Function()? clock,
  })  : _dataSource = dataSource,
        _userId = userId,
        _profileId = profileId,
        _prefs = prefs,
        _gate = gate,
        _timeZone = timeZone ?? const DeviceTimeZone().ianaName,
        _clock = clock ?? DateTime.now;

  static String _suffix(String userId, String? profileId) {
    final profile =
        (profileId == null || profileId == 'default') ? '' : '_$profileId';
    return '$userId$profile';
  }

  /// Schlüssel des gemerkten Saldos (Minuten) je Nutzer und Profil (#573).
  static String minutesKeyFor({required String userId, String? profileId}) =>
      'last_known_overtime_minutes_${_suffix(userId, profileId)}';

  /// Schlüssel des gemerkten `lastUpdated` je Nutzer und Profil (#573).
  static String lastUpdateKeyFor({required String userId, String? profileId}) =>
      'last_known_overtime_updated_${_suffix(userId, profileId)}';

  /// Schlüssel des gemerkten Saldos im Modus `ledger` je Nutzer und Profil
  /// (#536, Plan 4.6): JSON der letzten Antwort mit `fetchedAt`.
  static String balanceKeyFor({required String userId, String? profileId}) =>
      'last_known_balance_${_suffix(userId, profileId)}';

  /// Modus aus dem gemerkten Stand (#536), ohne Repository-Instanz und ohne
  /// Abruf: `ledger`, wenn ein Ledger-Stand gemerkt ist, sonst `null`.
  static OvertimeMode? rememberedMode(SharedPreferences prefs,
      {required String userId, String? profileId}) {
    final raw =
        prefs.getString(balanceKeyFor(userId: userId, profileId: profileId));
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      return json is Map && json['mode'] == 'ledger'
          ? OvertimeMode.ledger
          : null;
    } catch (_) {
      return null;
    }
  }

  String get _balanceKey =>
      balanceKeyFor(userId: _userId, profileId: _profileId);

  String get _minutesKey =>
      minutesKeyFor(userId: _userId, profileId: _profileId);
  String get _lastUpdateKey =>
      lastUpdateKeyFor(userId: _userId, profileId: _profileId);

  Duration? _rememberedOvertime() {
    final minutes = _prefs?.getInt(_minutesKey);
    return minutes == null ? null : Duration(minutes: minutes);
  }

  DateTime? _rememberedLastUpdate() {
    final raw = _prefs?.getString(_lastUpdateKey);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  /// Gemerkter Stand im Modus `ledger` (#536); andere Modi werden nie
  /// gemerkt, ein unlesbarer Wert gilt als keiner.
  OvertimeBalance? _rememberedBalance() {
    final raw = _prefs?.getString(_balanceKey);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;
      final b = overtimeBalanceFromJson(json, requestedDate: _clock());
      return b.isLedger ? b : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _rememberBalance(OvertimeBalance balance) async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      if (balance.isLedger) {
        await prefs.setString(_balanceKey,
            jsonEncode(overtimeBalanceToJson(balance.withFetchedAt(_clock()))));
      } else {
        // Zurück auf legacy (Ledger im Backend gelöscht, Rückweg 0.1): der
        // gemerkte Ledger-Stand gilt nicht mehr.
        await prefs.remove(_balanceKey);
        await _rememberOvertime(balance.balance);
        await _rememberLastUpdate(balance.lastUpdated);
      }
    } catch (e) {
      logger.w(
          '[FirebaseOvertimeRepository] Saldo-Stand nicht gemerkt: ${errorLabel(e)}');
    }
  }

  Future<void> _rememberOvertime(Duration overtime) async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      await prefs.setInt(_minutesKey, toStoredMinutes(overtime));
    } catch (e) {
      // Merken ist nur ein Ersatz für später; der Saldo selbst ist geladen
      // bzw. gespeichert.
      logger.w(
          '[FirebaseOvertimeRepository] Saldo nicht gemerkt: ${errorLabel(e)}');
    }
  }

  Future<void> _rememberLastUpdate(DateTime? date) async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      if (date == null) {
        await prefs.remove(_lastUpdateKey);
      } else {
        await prefs.setString(_lastUpdateKey, date.toIso8601String());
      }
    } catch (e) {
      logger.w(
          '[FirebaseOvertimeRepository] Datum nicht gemerkt: ${errorLabel(e)}');
    }
  }

  @override
  OvertimeFreshness get overtimeFreshness => _freshness;

  @override
  Duration getOvertime() {
    // Synchroner Zugriff - gibt gecachten Wert zurück, sonst den gemerkten
    // Stand (#573) oder Duration.zero. Der eigentliche Wert wird beim ersten
    // async-Zugriff geladen.
    if (_cachedOvertime != null) {
      logger.i(
          '[FirebaseOvertimeRepository] getOvertime (cached): ${_cachedOvertime!.inMinutes} min');
      return _cachedOvertime!;
    }

    // Starte async Laden im Hintergrund
    _loadFromFirestore();

    final remembered = _rememberedBalance()?.balance ?? _rememberedOvertime();
    if (remembered != null) {
      _freshness = OvertimeFreshness.cached;
      return remembered;
    }
    _freshness = OvertimeFreshness.unknown;
    logger.i(
        '[FirebaseOvertimeRepository] getOvertime: Cache leer, gebe 0 zurück (lädt async)');
    return Duration.zero;
  }

  @override
  Future<void> saveOvertime(Duration overtime,
      {bool keepLastUpdated = false}) async {
    // Minutengenau speichern — der Cache muss denselben Wert halten wie Firestore,
    // sonst driftet die Bilanz zwischen Cache und persistiertem Stand.
    final rounded = roundDurationToMinute(overtime);
    logger.i(
        '[FirebaseOvertimeRepository] saveOvertime: ${rounded.inMinutes} min');
    await _dataSource.saveOvertime(_userId, rounded,
        profileId: _profileId, keepLastUpdated: keepLastUpdated);
    // Erst nach erfolgreichem Write (#427): sonst hielte der Cache einen Saldo,
    // der nie gespeichert wurde.
    _cachedOvertime = rounded;
    _freshness = OvertimeFreshness.current;
    await _rememberOvertime(rounded);
  }

  @override
  DateTime? getLastUpdateDate() {
    // Synchroner Zugriff - gibt gecachten Wert zurück
    if (_cachedLastUpdate != null) {
      return _cachedLastUpdate;
    }

    // Starte async Laden im Hintergrund
    _loadFromFirestore();

    return _rememberedLastUpdate();
  }

  @override
  Future<void> saveLastUpdateDate(DateTime date) async {
    logger.i('[FirebaseOvertimeRepository] saveLastUpdateDate: $date');
    await _dataSource.saveLastOvertimeUpdate(_userId, date,
        profileId: _profileId);
    _cachedLastUpdate = date;
    await _rememberLastUpdate(date);
  }

  /// Lädt Daten async von Firestore und aktualisiert den Cache
  Future<void> _loadFromFirestore() async {
    try {
      final overtime =
          await _dataSource.getOvertime(_userId, profileId: _profileId);
      _cachedOvertime = overtime;
      _freshness = OvertimeFreshness.current;
      await _rememberOvertime(overtime);

      final lastUpdate = await _dataSource.getLastOvertimeUpdate(_userId,
          profileId: _profileId);
      _cachedLastUpdate = lastUpdate;
      await _rememberLastUpdate(lastUpdate);

      logger.i(
          '[FirebaseOvertimeRepository] Daten von Firestore geladen: ${overtime.inMinutes} min, lastUpdate: $lastUpdate');
    } catch (e) {
      if (isExpectedLoadFailure(e)) {
        // Verbindungsabbruch ist kein App-Fehler (#506): nur info.
        logger.i(
            '[FirebaseOvertimeRepository] Netzwerkfehler beim Laden von Firestore: ${errorLabel(e)}');
      } else {
        logger.e(
            '[FirebaseOvertimeRepository] Fehler beim Laden von Firestore: ${errorLabel(e)}');
      }
    }
  }

  /// Lädt die Daten explizit von Firestore (für initiale Synchronisation).
  ///
  /// Ohne Netz (erwartbarer Ladefehler) gilt der zuletzt bekannte Stand
  /// (#573); gibt es keinen, wird der Fehler weitergereicht.
  Future<Duration> loadOvertimeAsync() async {
    try {
      final overtime =
          await _dataSource.getOvertime(_userId, profileId: _profileId);
      _cachedOvertime = overtime;
      _freshness = OvertimeFreshness.current;
      await _rememberOvertime(overtime);
      return overtime;
    } catch (e) {
      if (!isExpectedLoadFailure(e)) rethrow;
      final known = _cachedOvertime ??
          _rememberedBalance()?.balance ??
          _rememberedOvertime();
      if (known == null) {
        _freshness = OvertimeFreshness.unknown;
        rethrow;
      }
      logger.i(
          '[FirebaseOvertimeRepository] Saldo nicht ladbar (${errorLabel(e)}), zuletzt bekannter Stand');
      _cachedOvertime = known;
      _freshness = OvertimeFreshness.cached;
      return known;
    }
  }

  /// Lädt das Update-Datum explizit von Firestore; ohne Netz gilt wie bei
  /// [loadOvertimeAsync] der zuletzt bekannte Stand (`null`, wenn keiner).
  Future<DateTime?> loadLastUpdateAsync() async {
    try {
      final lastUpdate = await _dataSource.getLastOvertimeUpdate(_userId,
          profileId: _profileId);
      _cachedLastUpdate = lastUpdate;
      await _rememberLastUpdate(lastUpdate);
      return lastUpdate;
    } catch (e) {
      if (!isExpectedLoadFailure(e)) rethrow;
      logger.i(
          '[FirebaseOvertimeRepository] Datum nicht ladbar (${errorLabel(e)}), zuletzt bekannter Stand');
      return _cachedLastUpdate ?? _rememberedLastUpdate();
    }
  }

  @override
  Future<Duration> ensureOvertimeLoaded() => loadOvertimeAsync();

  @override
  OvertimeMode? get knownMode =>
      _lastBalance?.mode ??
      (_rememberedBalance() != null ? OvertimeMode.ledger : null);

  @override
  Future<OvertimeBalance> loadBalance(DateTime date) async {
    final gate = _gate;
    if (gate != null) await gate.whenOpen();
    final day = DateTime(date.year, date.month, date.day);
    try {
      final balance = await _fetchBalance(day);
      _lastBalance = balance;
      _freshness = OvertimeFreshness.current;
      _cachedOvertime = balance.balance;
      if (!balance.isLedger) _cachedLastUpdate = balance.lastUpdated;
      await _rememberBalance(balance);
      return balance;
    } catch (e) {
      if (!isExpectedLoadFailure(e)) rethrow;
      final known = _lastBalance ?? _rememberedBalance();
      if (known != null) {
        logger.i('[FirebaseOvertimeRepository] Saldo nicht ladbar '
            '(${errorLabel(e)}), zuletzt bekannter Stand');
        _freshness = OvertimeFreshness.cached;
        return known;
      }
      final minutes = _cachedOvertime ?? _rememberedOvertime();
      if (minutes == null) {
        _freshness = OvertimeFreshness.unknown;
        rethrow;
      }
      logger.i('[FirebaseOvertimeRepository] Saldo nicht ladbar '
          '(${errorLabel(e)}), zuletzt bekannter Stand (legacy)');
      _freshness = OvertimeFreshness.cached;
      return OvertimeBalance.legacy(
          date: day,
          balance: minutes,
          lastUpdated: _cachedLastUpdate ?? _rememberedLastUpdate());
    }
  }

  /// Ein Abruf: der neue Endpunkt, bei 404/405 (älterer API-Stand) der alte
  /// Weg als Modus `legacy` (Web `getBalance`).
  Future<OvertimeBalance> _fetchBalance(DateTime day) async {
    try {
      return await _dataSource.getOvertimeBalance(
          _userId, day, await _timeZone(),
          profileId: _profileId);
    } on ApiException catch (e) {
      if (e.statusCode != 404 && e.statusCode != 405) rethrow;
      logger.i('[FirebaseOvertimeRepository] Saldo-Endpunkt fehlt '
          '(${errorLabel(e)}), alter Weg');
      final overtime =
          await _dataSource.getOvertime(_userId, profileId: _profileId);
      final lastUpdate = await _dataSource.getLastOvertimeUpdate(_userId,
          profileId: _profileId);
      return OvertimeBalance.legacy(
          date: day, balance: overtime, lastUpdated: lastUpdate);
    }
  }

  @override
  Future<DateTime?> ensureLastUpdateLoaded() => loadLastUpdateAsync();

  // ── Korrekturbuchungen (#536, M4) ─────────────────────────────────────────

  /// Fachliche Fehler des Backends (Problem-Details mit `code`) als
  /// [OvertimeCorrectionException]; alles andere (Netz, 5xx, ältere API ohne
  /// `code`) unverändert weiter.
  Future<T> _correctionCall<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on ApiException catch (e, st) {
      final code = e.code;
      if (code == null || e.statusCode < 400 || e.statusCode >= 500) rethrow;
      Error.throwWithStackTrace(
          OvertimeCorrectionException(code, field: e.field), st);
    }
  }

  @override
  Future<List<OvertimeCorrection>> loadCorrections() => _correctionCall(
      () => _dataSource.getOvertimeCorrections(_userId, profileId: _profileId));

  /// Übernimmt nach der Buchung den Saldo der Antwort wie ein
  /// [loadBalance] (Cache, Herkunft, gemerkter Stand #573).
  @override
  Future<OvertimeCorrectionResult> adjustBalanceTo(
      DateTime date, Duration target,
      {String? note}) async {
    final day = DateTime(date.year, date.month, date.day);
    final result = await _correctionCall(() =>
        _dataSource.addOvertimeCorrection(_userId,
            date: day,
            targetBalance: target,
            note: note,
            profileId: _profileId));
    final balance = result.balance;
    _lastBalance = balance;
    _freshness = OvertimeFreshness.current;
    _cachedOvertime = balance.balance;
    await _rememberBalance(balance);
    return result;
  }

  @override
  Future<void> deleteCorrection(String id) => _correctionCall(() =>
      _dataSource.deleteOvertimeCorrection(_userId, id, profileId: _profileId));
}

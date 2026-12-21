import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'package:flutter_work_time/core/config/api_config.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/core/utils/logger.dart';
import 'package:flutter_work_time/core/utils/startup_timer.dart';
import '../../../domain/entities/break_entity.dart';
import '../../../domain/entities/home_office_report.dart';
import '../../../domain/entities/insights_report.dart';
import '../../../domain/entities/trend_report.dart';
import '../../../domain/entities/yearly_comparison.dart';
import '../../../domain/entities/yearly_leave_report.dart';
import '../../../domain/entities/overtime_balance.dart';
import '../../models/home_office_report_model.dart';
import '../../models/overtime_balance_model.dart';
import '../../models/overtime_correction_model.dart';
import '../../../domain/entities/overtime_correction_result.dart';
import '../../models/insights_report_model.dart';
import '../../models/trend_report_model.dart';
import '../../models/yearly_comparison_model.dart';
import '../../models/yearly_leave_report_model.dart';
import '../../../domain/entities/work_entry_entity.dart';
import '../../../domain/utils/entry_day.dart';
import '../../../domain/utils/work_locations.dart';
import '../../models/work_entry_model.dart';
import 'package:flutter_work_time/core/utils/time_precision.dart';

/// Low-Level-Client für die .NET-Backend-API: HTTP + Firebase-ID-Token +
/// JSON↔Model-Mapping. Wird von [ApiDataSource] (Work/Overtime/Settings) und
/// direkt vom ReportsViewModel (Reports) genutzt.
class ApiClient {
  final firebase.FirebaseAuth _auth;
  final http.Client _http;

  ApiClient(this._auth, this._http);

  /// [profileId] wird nur als Query-Parameter angehängt, wenn es ein
  /// zusätzliches Arbeitszeit-Profil bezeichnet (siehe #239) — `null` oder
  /// `'default'` verwenden weiterhin den bestehenden, nicht migrierten Pfad
  /// ohne Parameter, damit sich an bestehenden Aufrufen nichts ändert.
  Uri _uri(String path, [String? profileId]) {
    final base = Uri.parse('${ApiConfig.baseUrl}/api$path');
    if (profileId == null || profileId == 'default') return base;
    return base.replace(queryParameters: {'profileId': profileId});
  }

  /// Wirft [NotSignedInException], wenn niemand angemeldet ist: Ohne Token
  /// antwortet das Backend immer mit 401, der Aufruf wäre also nutzlos und
  /// würde als Fehler gemeldet (#522).
  Future<Map<String, String>> _headers(String op) async {
    final user = _auth.currentUser;
    if (user == null) throw NotSignedInException(op);
    final String? token;
    // Startzeit-Messung (#596): Token-Zeit getrennt von der HTTP-Zeit
    // (`StartupTimingClient`), nur in der Startphase; [op] ist ein fester
    // Methodenname, keine Nutzerdaten.
    final startupSpan = StartupTimer.instance.spanStart();
    try {
      token = await user.getIdToken();
    } on firebase.FirebaseAuthException catch (e) {
      // Der Nutzer wurde zwischen `currentUser` und dem Token-Abruf
      // abgemeldet: derselbe Fall wie oben, nur einen Moment später.
      if (e.code == 'no-current-user') throw NotSignedInException(op);
      rethrow;
    } finally {
      StartupTimer.instance.spanEnd('token $op', startupSpan);
    }
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Never _fail(String op, http.Response res) {
    logger.e('[ApiClient] $op fehlgeschlagen: ${res.statusCode} ${res.body}');
    throw ApiException(op, res.statusCode);
  }

  // ── Work Entries ────────────────────────────────────────────────────────

  Future<List<WorkEntryModel>> getWorkEntriesForMonth(int year, int month,
      {String? profileId}) async {
    final res = await _http.get(_uri('/work-entries/$year/$month', profileId),
        headers: await _headers('getWorkEntriesForMonth'));
    if (res.statusCode != 200) _fail('getWorkEntriesForMonth', res);
    final list = jsonDecode(res.body) as List<dynamic>;
    return list.map((e) => _entryFromJson(e as Map<String, dynamic>)).toList();
  }

  Future<WorkEntryModel?> getWorkEntry(int year, int month, int day,
      {String? profileId}) async {
    final res = await _http.get(
        _uri('/work-entries/$year/$month/$day', profileId),
        headers: await _headers('getWorkEntry'));
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) _fail('getWorkEntry', res);
    return _entryFromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<void> saveWorkEntry(WorkEntryModel model, {String? profileId}) async {
    final res = await _http.put(
      _uri('/work-entries', profileId),
      headers: await _headers('saveWorkEntry'),
      body: jsonEncode(_entryToJson(model)),
    );
    if (res.statusCode != 200 && res.statusCode != 204)
      _fail('saveWorkEntry', res);
  }

  Future<void> deleteWorkEntry(int year, int month, int day,
      {String? profileId}) async {
    final res = await _http.delete(
        _uri('/work-entries/$year/$month/$day', profileId),
        headers: await _headers('deleteWorkEntry'));
    if (res.statusCode != 200 && res.statusCode != 204)
      _fail('deleteWorkEntry', res);
  }

  // ── Overtime ──────────────────────────────────────────────────────────────

  /// Liefert (Saldo, lastUpdated). Saldo in Minuten.
  Future<({int minutes, DateTime? lastUpdated})> getOvertime(
      {String? profileId}) async {
    final res = await _http.get(_uri('/overtime', profileId),
        headers: await _headers('getOvertime'));
    if (res.statusCode != 200) _fail('getOvertime', res);
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    return (
      minutes: (json['minutes'] as num?)?.toInt() ?? 0,
      lastUpdated: json['lastUpdated'] != null
          ? DateTime.parse(json['lastUpdated'] as String).toLocal()
          : null,
    );
  }

  Future<void> saveOvertime(int minutes,
      {String? profileId, bool keepLastUpdated = false}) async {
    final res = await _http.put(
      _uri('/overtime', profileId),
      headers: await _headers('saveOvertime'),
      // Das Feld nur bei true senden: der Default-Body bleibt unverändert, ältere
      // APIs (vor #408) ignorieren das unbekannte Feld ohnehin.
      body: jsonEncode({
        'minutes': minutes,
        if (keepLastUpdated) 'keepLastUpdated': true,
      }),
    );
    if (res.statusCode != 200 && res.statusCode != 204)
      _fail('saveOvertime', res);
  }

  /// Saldo mit Modus zum Bezugstag [date] (#536):
  /// `GET /api/overtime/balance?date=yyyy-MM-dd&tz=<IANA>`. [date] ist der
  /// lokale Kalendertag des Clients (nur seine Kalenderfelder gehen in die
  /// Anfrage), [timeZone] die Gerätezone (braucht das Backend nur bei der
  /// Umstellung). Dieser Aufruf ist die einzige Stelle, an der das Backend
  /// ein berechtigtes Profil umstellt.
  ///
  /// 404/405 (älterer API-Stand ohne den Endpunkt) werfen [ApiException]
  /// ohne Log: der Aufrufer fällt dann auf den alten Weg zurück, das ist kein
  /// Fehler. Andere Status werden wie üblich geloggt.
  Future<OvertimeBalance> getOvertimeBalance(DateTime date, String timeZone,
      {String? profileId}) async {
    const op = 'getOvertimeBalance';
    final base = _uri('/overtime/balance', profileId);
    final uri = base.replace(queryParameters: {
      ...base.queryParameters,
      'date': localDayKey(date),
      'tz': timeZone,
    });
    final res = await _http.get(uri, headers: await _headers(op));
    if (res.statusCode == 404 || res.statusCode == 405) {
      throw ApiException(op, res.statusCode);
    }
    if (res.statusCode != 200) _fail(op, res);
    return overtimeBalanceFromJson(jsonDecode(res.body) as Map<String, dynamic>,
        requestedDate: date);
  }

  // ── Settings ────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> getSettings({String? profileId}) async {
    final res = await _http.get(_uri('/settings', profileId),
        headers: await _headers('getSettings'));
    if (res.statusCode != 200) _fail('getSettings', res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<void> putSettings(Map<String, dynamic> settings,
      {String? profileId}) async {
    final res = await _http.put(
      _uri('/settings', profileId),
      headers: await _headers('putSettings'),
      body: jsonEncode(settings),
    );
    if (res.statusCode != 200 && res.statusCode != 204)
      _fail('putSettings', res);
  }

  /// Teil-Update der Einstellungen (#597): `PATCH /api/settings`. Das
  /// Backend merged nur die gesendeten Felder (kein Lesen vorher), zwei
  /// Änderungen verschiedener Felder überschreiben sich also nicht.
  /// [effectiveDate] ist der lokale Kalendertag der Änderung (`yyyy-MM-dd`,
  /// nur Kalenderfelder). Liefert die vollständigen Einstellungen nach dem
  /// Merge (Form wie [getSettings]).
  ///
  /// Fehler werfen [ApiException] mit `code`/`field` aus den Problem-Details
  /// und werden hier **nicht** geloggt: der Body kann Einstellungswerte
  /// enthalten, und ob ein Fehler erwartbar ist, entscheidet der Aufrufer
  /// (`SettingsRepositoryImpl`).
  Future<Map<String, dynamic>> patchSettings(Map<String, dynamic> fields,
      {String? profileId, DateTime? effectiveDate}) async {
    const op = 'patchSettings';
    final res = await _http.patch(
      _uri('/settings', profileId),
      headers: await _headers(op),
      body: jsonEncode({
        ...fields,
        if (effectiveDate != null) 'effectiveDate': localDayKey(effectiveDate),
      }),
    );
    if (res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    _problem(op, res);
  }

  /// [ApiException] mit `code`/`field` aus den Problem-Details; der Body
  /// wird nicht geloggt (kann Eingaben enthalten), das entscheidet der
  /// Aufrufer.
  Never _problem(String op, http.Response res) {
    String? problem(String key) {
      try {
        final json = jsonDecode(res.body);
        final value = json is Map ? json[key] : null;
        return value is String ? value : null;
      } catch (_) {
        return null;
      }
    }

    throw ApiException(op, res.statusCode,
        code: problem('code'), field: problem('field'));
  }

  // ── Korrekturbuchungen (#536, M4) ─────────────────────────────────────────

  Uri _correctionsUri(String? profileId, [String? id]) => _uri(
      id == null
          ? '/overtime/corrections'
          : '/overtime/corrections/${Uri.encodeComponent(id)}',
      profileId);

  /// `GET /api/overtime/corrections`: absteigend nach Tag, dann Anlagezeit.
  /// Fehler (z. B. 409 `ledger_inactive`) als [ApiException] mit `code`.
  Future<List<OvertimeCorrection>> getOvertimeCorrections(
      {String? profileId}) async {
    const op = 'getOvertimeCorrections';
    final res = await _http.get(_correctionsUri(profileId),
        headers: await _headers(op));
    if (res.statusCode != 200) _problem(op, res);
    return overtimeCorrectionsFromJson(jsonDecode(res.body));
  }

  /// `POST /api/overtime/corrections`: genau eins von [amount] und
  /// [targetBalance] („Saldo anpassen“, das Backend rechnet die Differenz
  /// zum Saldo am Ende von [date]). [date] ist der lokale Kalendertag, nur
  /// seine Kalenderfelder gehen in die Anfrage. 201 (gebucht) und 200
  /// (Differenz 0, `correction: null`) liefern das Ergebnis, alles andere
  /// [ApiException] mit `code`/`field`.
  Future<OvertimeCorrectionResult> addOvertimeCorrection({
    required DateTime date,
    Duration? amount,
    Duration? targetBalance,
    String? note,
    String? profileId,
  }) async {
    const op = 'addOvertimeCorrection';
    assert((amount == null) != (targetBalance == null));
    final trimmed = note?.trim();
    final res = await _http.post(
      _correctionsUri(profileId),
      headers: await _headers(op),
      body: jsonEncode({
        'date': localDayKey(date),
        if (amount != null) 'amountMs': amount.inMilliseconds,
        if (targetBalance != null)
          'targetBalanceMs': targetBalance.inMilliseconds,
        if (trimmed != null && trimmed.isNotEmpty) 'note': trimmed,
      }),
    );
    if (res.statusCode != 200 && res.statusCode != 201) _problem(op, res);
    return overtimeCorrectionResultFromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
        requestedDate: date);
  }

  /// `DELETE /api/overtime/corrections/{id}`: 204, sonst [ApiException]
  /// (404 `not_found`, 409 `ledger_inactive`).
  Future<void> deleteOvertimeCorrection(String id, {String? profileId}) async {
    const op = 'deleteOvertimeCorrection';
    final res = await _http.delete(_correctionsUri(profileId, id),
        headers: await _headers(op));
    if (res.statusCode != 204 && res.statusCode != 200) _problem(op, res);
  }

  // ── Reports (Roh-JSON; Zeiten in ms) ──────────────────────────────────────

  Future<Map<String, dynamic>> getDailyReport(int year, int month, int day,
          {String? profileId}) =>
      _getJson('/reports/daily/$year/$month/$day', 'getDailyReport', profileId);

  Future<Map<String, dynamic>> getWeeklyReport(int year, int month, int day,
          {String? profileId}) =>
      _getJson(
          '/reports/weekly/$year/$month/$day', 'getWeeklyReport', profileId);

  /// Monatsbericht. [date] ist der Bezugstag des Clients (lokaler
  /// Kalendertag, #536): bei einem umgestellten Profil ist
  /// `totalOvertimeMs` der Saldo am Ende dieses Tags; ohne [date] nimmt das
  /// Backend heute in Europe/Berlin.
  Future<Map<String, dynamic>> getMonthlyReport(int year, int month,
      {String? profileId, DateTime? date}) async {
    const op = 'getMonthlyReport';
    final base = _uri('/reports/monthly/$year/$month', profileId);
    final uri = date == null
        ? base
        : base.replace(queryParameters: {
            ...base.queryParameters,
            'date': localDayKey(date),
          });
    final res = await _http.get(uri, headers: await _headers(op));
    if (res.statusCode != 200) _fail(op, res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Urlaubsbilanz eines Kalenderjahres (`GET /api/reports/yearly/{year}`,
  /// #535): `year`, `vacationDaysPerYear`, `vacationDaysTaken`,
  /// `vacationDaysRemaining`, `sickDays`; weitere Felder sind möglich.
  Future<Map<String, dynamic>> getYearlyLeave(int year, {String? profileId}) =>
      _getJson('/reports/yearly/$year', 'getYearlyLeave', profileId);

  /// Urlaubs- und Krankheitsauswertung (#284), derselbe Endpunkt wie
  /// [getYearlyLeave], gelesen über die typisierte Lesegrenze
  /// `yearlyLeaveReportFromJson` (Monate, Zeiträume als Kalendertage).
  Future<YearlyLeaveReport> getYearlyLeaveReport(int year,
      {String? profileId}) async {
    final json = await _getJson(
        '/reports/yearly/$year', 'getYearlyLeaveReport', profileId);
    return yearlyLeaveReportFromJson(json, requestedYear: year);
  }

  /// Trend (#531): `GET /api/reports/trend/{y}/{m}/{d}?granularity=…`.
  /// [date] ist der Bezugstag des Clients (lokaler Kalendertag aus
  /// `todayProvider`); nur seine Kalenderfelder gehen in den Pfad.
  Future<TrendReport> getTrendReport(
      DateTime date, TrendGranularity granularity,
      {String? profileId}) async {
    final base = _uri(
        '/reports/trend/${date.year}/${date.month}/${date.day}', profileId);
    final uri = base.replace(queryParameters: {
      ...base.queryParameters,
      'granularity': granularity.apiValue,
    });
    const op = 'getTrendReport';
    final res = await _http.get(uri, headers: await _headers(op));
    if (res.statusCode != 200) _fail(op, res);
    return trendReportFromJson(jsonDecode(res.body) as Map<String, dynamic>,
        requested: granularity);
  }

  /// Jahresvergleich mit dem Vorjahr (#530):
  /// `GET /api/reports/yearly-comparison/{year}?until=MM-dd`.
  ///
  /// [until] ist der Stichtag als lokaler Kalendertag (z. B. heute aus
  /// `todayProvider`); nur Monat und Tag seiner lokalen Felder gehen als
  /// `MM-dd` in die Anfrage. Ohne [until] gilt das ganze Jahr. Ob ein Stichtag
  /// mitgeht (nur im laufenden Jahr), entscheidet der Aufrufer.
  Future<YearlyComparison> getYearlyComparison(int year,
      {DateTime? until, String? profileId}) async {
    final base = _uri('/reports/yearly-comparison/$year', profileId);
    final uri = until == null
        ? base
        : base.replace(queryParameters: {
            ...base.queryParameters,
            'until': '${until.month.toString().padLeft(2, '0')}-'
                '${until.day.toString().padLeft(2, '0')}',
          });
    const op = 'getYearlyComparison';
    final res = await _http.get(uri, headers: await _headers(op));
    if (res.statusCode != 200) _fail(op, res);
    return yearlyComparisonFromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
        requestedYear: year);
  }

  /// Home-Office-Auswertung eines Kalenderjahres (#537):
  /// `GET /api/reports/home-office/{year}`. Gelesen über die Lesegrenze
  /// `homeOfficeReportFromJson` (zwölf Monate, Tage als Kalendertage).
  Future<HomeOfficeReport> getHomeOfficeReport(int year,
      {String? profileId}) async {
    final json = await _getJson(
        '/reports/home-office/$year', 'getHomeOfficeReport', profileId);
    return homeOfficeReportFromJson(json, requestedYear: year);
  }

  /// Arbeitszeit-Insights (#537): `GET /api/reports/insights/{y}/{m}/{d}?tz=`.
  /// [date] ist der Bezugstag des Clients (lokaler Kalendertag aus
  /// `todayProvider`); nur seine Kalenderfelder gehen in den Pfad. [timeZone]
  /// (IANA-Name, Pflicht) bestimmt die Startstunde der Heatmap.
  Future<InsightsReport> getInsightsReport(DateTime date, String timeZone,
      {String? profileId}) async {
    final base = _uri(
        '/reports/insights/${date.year}/${date.month}/${date.day}', profileId);
    final uri = base.replace(queryParameters: {
      ...base.queryParameters,
      'tz': timeZone,
    });
    const op = 'getInsightsReport';
    final res = await _http.get(uri, headers: await _headers(op));
    if (res.statusCode != 200) _fail(op, res);
    final window = insightsWindow(date);
    return insightsReportFromJson(jsonDecode(res.body) as Map<String, dynamic>,
        fallbackFrom: window.from, fallbackTo: window.to);
  }

  Future<Map<String, dynamic>> _getJson(String path, String op,
      [String? profileId]) async {
    final res =
        await _http.get(_uri(path, profileId), headers: await _headers(op));
    if (res.statusCode != 200) _fail(op, res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  // ── Mapping ───────────────────────────────────────────────────────────────

  Map<String, dynamic> _entryToJson(WorkEntryModel m) => entryToJson(m);

  WorkEntryModel _entryFromJson(Map<String, dynamic> j) => entryFromJson(j);

  /// Schreibformat eines Eintrags (`PUT /api/work-entries`). Öffentlich für
  /// den Offline-Speicher (#580, `CachingWorkRepository`), der Einträge im
  /// selben JSON ablegt und über [entryFromJson] wieder liest.
  static Map<String, dynamic> entryToJson(WorkEntryEntity m) => {
        'id': m.id,
        // Anders als `isHomeOffice` nur bei gesetztem Feld (#526): `null`
        // (Schnelleintrag, Batch, Neu-Eintrag) lässt gespeicherte Orte
        // unangetastet, `[]` entfernt sie. Bereinigt wie das Backend.
        if (m.workLocations != null)
          'workLocations': normalizeWorkLocations(m.workLocations),
        // UTC-Mitternacht aus lokalen Y/M/D — analog WorkEntryModel.toMap (Flutter-kanonisch)
        'date': DateTime.utc(m.date.year, m.date.month, m.date.day)
            .toIso8601String(),
        'workStart': m.workStart?.toUtc().toIso8601String(),
        'workEnd': m.workEnd?.toUtc().toIso8601String(),
        'type': m.type.name,
        // Immer mitsenden (true/false): Mobile kennt das Feld (#277).
        'isHomeOffice': m.isHomeOffice,
        'isManuallyEntered': m.isManuallyEntered,
        'manualOvertimeMinutes': m.manualOvertime?.inMinutes,
        'description': m.description,
        'breaks': m.breaks
            .map((b) => {
                  'id': b.id,
                  'name': b.name,
                  'isAutomatic': b.isAutomatic,
                  'start': b.start.toUtc().toIso8601String(),
                  'end': b.end?.toUtc().toIso8601String(),
                })
            .toList(),
      };

  /// Lesegrenze für Einträge der API (#418); auch für den Offline-Speicher
  /// (#580), damit gemerkte Einträge denselben Weg gehen wie frische.
  static WorkEntryModel entryFromJson(Map<String, dynamic> j) => WorkEntryModel(
        id: j['id'] as String,
        // `date` ist die UTC-Mitternacht des Kalendertags (Backend: Offset 0,
        // `...Z` oder `...+00:00`). Der Tag kommt aus der Id (`yyyy-MM-dd`),
        // sonst aus den UTC-Feldern von `date` - nie über `.toLocal()`: westlich
        // von UTC wäre das der Vortag (#418). Ergebnis: lokale Mitternacht.
        date: localDateFromEntryId(j['id'] as String) ??
            calendarDateFromUtcMidnight(DateTime.parse(j['date'] as String)),
        // Minutengenau normalisieren — Altdaten können Sekunden enthalten.
        workStart: j['workStart'] != null
            ? roundToMinute(DateTime.parse(j['workStart'] as String).toLocal())
            : null,
        workEnd: j['workEnd'] != null
            ? roundToMinute(DateTime.parse(j['workEnd'] as String).toLocal())
            : null,
        breaks: ((j['breaks'] as List<dynamic>?) ?? [])
            .map((b) => BreakEntity(
                  id: (b['id'] as String?) ?? const Uuid().v4(),
                  name: (b['name'] as String?) ?? 'Pause',
                  start: roundToMinute(
                      DateTime.parse(b['start'] as String).toLocal()),
                  end: b['end'] != null
                      ? roundToMinute(
                          DateTime.parse(b['end'] as String).toLocal())
                      : null,
                  isAutomatic: (b['isAutomatic'] as bool?) ?? false,
                ))
            .toList(),
        manualOvertime: j['manualOvertimeMinutes'] != null
            ? Duration(minutes: (j['manualOvertimeMinutes'] as num).toInt())
            : null,
        description: j['description'] as String?,
        isManuallyEntered: (j['isManuallyEntered'] as bool?) ?? false,
        type: WorkEntryType.values.firstWhere(
          (e) => e.name == j['type'],
          orElse: () => WorkEntryType.work,
        ),
        isHomeOffice: (j['isHomeOffice'] as bool?) ?? false,
        // GET liefert immer eine Liste; fehlt sie (ältere API), gilt leer.
        workLocations: readWorkLocations(j['workLocations']),
      );
}

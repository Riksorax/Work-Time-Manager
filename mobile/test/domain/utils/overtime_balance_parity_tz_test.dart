import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/domain/entities/break_entity.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:flutter_work_time/domain/utils/overtime_balance_calculator.dart';
import 'package:flutter_work_time/domain/utils/report_calculator.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../support/api_backed_work_repository.dart';
import '../../support/timezone_guard.dart';

/// Gemeinsame Saldo-Testfälle (#536): dieselbe Datei prüft das Backend
/// (`ReportParityTests.cs`, `OvertimeBalanceCalculator`). Die erwarteten Werte
/// stammen aus dem Backend (`testdata/report-parity/README.md`, „Saldo“);
/// hier wird nichts angepasst.
///
/// Geprüft werden alle Fälle mit `ledger` aus `cases` und `balanceCases`
/// (`expected.balance`) sowie der Abschnitt `activation` (Startwert bei der
/// Umstellung, Plan 2.4).
///
/// Zonen-Regressionstest (`*_tz_test.dart`, #418): Die Einträge kommen als
/// API-JSON (`date` = UTC-Mitternacht) durch die echte Lesegrenze
/// (`ApiClient._entryFromJson`). Jeder Eintrag läuft **einzeln** durch ein
/// eigenes Fake-Backend, damit zwei Einträge mit derselben `id`
/// (`saldo-zwei-abwesenheiten-am-selben-tag`) nicht zusammenfallen.
///
/// Ausnahme Sekunden: Die Lesegrenze schneidet Zeitpunkte auf die Minute ab
/// (`roundToMinute`, Altdaten). Fälle mit Sekunden
/// (`activation-sekunden-gerundet`, prüft die Minutenrundung des Startwerts)
/// werden deshalb direkt in Entities übersetzt, sonst prüften sie die
/// Lesegrenze statt der Rechnung.
///
/// Lokal: `TZ=America/Los_Angeles flutter test <datei>` (ebenso
/// `Pacific/Auckland`, `Europe/Berlin`, `UTC`).
void main() {
  registerTimezoneCanary();
  tz_data.initializeTimeZones();

  // `flutter test` läuft im Paketordner `mobile/`; die Datei liegt in der
  // Repo-Wurzel und wird nicht kopiert.
  final root = jsonDecode(
          File('../testdata/report-parity/cases.json').readAsStringSync())
      as Map<String, dynamic>;
  List<Map<String, dynamic>> section(String key) =>
      ((root[key] as List<dynamic>?) ?? const []).cast<Map<String, dynamic>>();

  final balance = [
    ...section('cases').where((c) => c['ledger'] != null),
    ...section('balanceCases'),
  ];
  final activation = section('activation');

  test('lädt die gemeinsamen Saldo-Fälle', () {
    expect(balance.length, greaterThanOrEqualTo(15));
    expect(activation.length, greaterThanOrEqualTo(5));
    final names = [...balance, ...activation].map((c) => c['name']).toList();
    expect(names.toSet().length, names.length);
  });

  group('Saldo', () {
    for (final c in balance) {
      final name = c['name'] as String;
      test(name, () async {
        final entries = await _readThroughApi(_rawEntries(c));
        final r = calculateOvertimeBalance(
          entries,
          _ledger(c['ledger'] as Map<String, dynamic>),
          _day(c['referenceDate']),
          _settings(c['settings']),
        );
        expect(_balanceJson(r),
            (c['expected'] as Map<String, dynamic>)['balance']);
      });
    }
  });

  group('Umstellung', () {
    for (final c in activation) {
      final name = c['name'] as String;
      test(name, () async {
        final entries = await _readThroughApi(_rawEntries(c));
        final settings = _settings(c['settings']);
        final day = _day(c['activationDate']);
        final lastUpdated = c['legacyLastUpdated'] as String?;

        final a = activateOvertimeLedger(
          entries,
          legacyMinutes: c['legacyMinutes'] as int?,
          legacyLastUpdated:
              lastUpdated == null ? null : DateTime.parse(lastUpdated),
          activationDate: day,
          settings: settings,
          location: tz.getLocation(c['tz'] as String),
        );
        // Wie `ComputeActivation` im Backend: Saldo am Umstellungstag mit
        // diesem Startwert, ohne Korrekturen und Soll-Historie.
        final b = calculateOvertimeBalance(
          entries,
          OvertimeLedger(
            startDate: a.startDate,
            startBalance: Duration(minutes: a.startMinutes),
          ),
          day,
          settings,
        );
        expect({
          'startDate': _key(a.startDate),
          'startMinutes': a.startMinutes,
          'startAdjustmentMinutes': a.startAdjustmentMinutes,
          'referenceDayIncluded': a.referenceDayIncluded,
          'balanceMs': b.balance.inMilliseconds,
        }, c['expected']);
      });
    }
  });

  group('lastCountedWorkEnd (nicht in cases.json)', () {
    const settings =
        ReportSettings(weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5]);
    final ledger = OvertimeLedger(
        startDate: DateTime(2027, 1, 18), startBalance: Duration.zero);

    test('spätestes Ende der gezählten Einträge, offene zählen nicht', () {
      final r = calculateOvertimeBalance([
        WorkEntryEntity(
          id: '2027-01-18',
          date: DateTime(2027, 1, 18),
          workStart: DateTime.utc(2027, 1, 18, 8),
          workEnd: DateTime.utc(2027, 1, 18, 16),
        ),
        WorkEntryEntity(
          id: '2027-01-19',
          date: DateTime(2027, 1, 19),
          workStart: DateTime.utc(2027, 1, 19, 7),
          workEnd: DateTime.utc(2027, 1, 19, 15),
        ),
        WorkEntryEntity(
          id: '2027-01-20',
          date: DateTime(2027, 1, 20),
          workStart: DateTime.utc(2027, 1, 20, 8),
        ),
      ], ledger, DateTime(2027, 1, 20), settings);
      expect(r.lastCountedWorkEnd, DateTime.utc(2027, 1, 19, 15));
      expect(r.openEntryDates, [DateTime(2027, 1, 20)]);
    });

    test('ohne gezählte Arbeit null', () {
      final r = calculateOvertimeBalance(
          const [], ledger, DateTime(2027, 1, 20), settings);
      expect(r.lastCountedWorkEnd, isNull);
    });
  });

  group('Umstellung ohne Zone (Gerätezone)', () {
    test('nimmt den lokalen Kalendertag von lastUpdated', () {
      final day = DateTime(2027, 1, 20);
      final entry = WorkEntryEntity(
        id: '2027-01-20',
        date: day,
        workStart: DateTime(2027, 1, 20, 8),
        workEnd: DateTime(2027, 1, 20, 17),
      );
      final a = activateOvertimeLedger(
        [entry],
        legacyMinutes: 100,
        legacyLastUpdated: DateTime(2027, 1, 20, 18).toUtc(),
        activationDate: day,
        settings: const ReportSettings(
            weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5]),
      );
      expect(a.referenceDayIncluded, isTrue);
      expect(a.startMinutes, 40);
      expect(a.startAdjustmentMinutes, -60);
    });
  });
}

List<Map<String, dynamic>> _rawEntries(Map<String, dynamic> c) =>
    (c['entries'] as List<dynamic>).cast<Map<String, dynamic>>();

/// Schickt jeden Eintrag einzeln durch die echte Lesegrenze der App (eigenes
/// Fake-Backend je Eintrag, siehe Dateikommentar).
Future<List<WorkEntryEntity>> _readThroughApi(
    List<Map<String, dynamic>> raw) async {
  if (raw.any(_hasSeconds)) return [for (final e in raw) _entryDirect(e)];
  final result = <WorkEntryEntity>[];
  for (final e in raw) {
    final id = e['id'] as String;
    final work = ApiBackedWork();
    work.backend.entries[id] = e;
    result.addAll(await work.repository.getWorkEntriesForMonth(
        int.parse(id.substring(0, 4)), int.parse(id.substring(5, 7))));
  }
  expect(result.length, raw.length, reason: 'alle Einträge gelesen');
  return result;
}

const _timeKeys = ['workStart', 'workEnd'];

/// Enthält ein Zeitpunkt des Eintrags Sekunden oder Millisekunden?
bool _hasSeconds(Map<String, dynamic> e) {
  bool sub(Object? iso) {
    if (iso == null) return false;
    final t = DateTime.parse(iso as String);
    return t.second != 0 || t.millisecond != 0 || t.microsecond != 0;
  }

  return _timeKeys.any((k) => sub(e[k])) ||
      ((e['breaks'] as List<dynamic>?) ?? const [])
          .cast<Map<String, dynamic>>()
          .any((b) => sub(b['start']) || sub(b['end']));
}

/// Eintrag ohne Lesegrenze (nur für Fälle mit Sekunden, siehe oben): Tag aus
/// der `id`, Zeitpunkte unverändert.
WorkEntryEntity _entryDirect(Map<String, dynamic> e) {
  DateTime? t(Object? iso) =>
      iso == null ? null : DateTime.parse(iso as String);
  final manual = e['manualOvertimeMinutes'] as int?;
  return WorkEntryEntity(
    id: e['id'] as String,
    date: _day(e['id']),
    workStart: t(e['workStart']),
    workEnd: t(e['workEnd']),
    type: WorkEntryType.values.byName(e['type'] as String),
    manualOvertime: manual == null ? null : Duration(minutes: manual),
    breaks: [
      for (final b in ((e['breaks'] as List<dynamic>?) ?? const [])
          .cast<Map<String, dynamic>>())
        BreakEntity(
          id: b['id'] as String? ?? '',
          name: b['name'] as String? ?? '',
          start: t(b['start'])!,
          end: t(b['end']),
        ),
    ],
  );
}

ReportSettings _settings(Object? json) {
  final s = json as Map<String, dynamic>;
  return ReportSettings(
    weeklyTargetHours: (s['weeklyTargetHours'] as num).toDouble(),
    workdays: (s['workdays'] as List<dynamic>).cast<int>(),
  );
}

OvertimeLedger _ledger(Map<String, dynamic> l) => OvertimeLedger(
      startDate: _day(l['startDate']),
      startBalance: Duration(minutes: l['startMinutes'] as int),
      corrections: [
        for (final k in ((l['corrections'] as List<dynamic>?) ?? const [])
            .cast<Map<String, dynamic>>())
          OvertimeCorrection(
            id: k['id'] as String,
            date: _day(k['date']),
            amount: Duration(minutes: k['minutes'] as int),
            note: k['note'] as String?,
          ),
      ],
      targetHistory: [
        for (final p in ((l['targetHistory'] as List<dynamic>?) ?? const [])
            .cast<Map<String, dynamic>>())
          TargetPeriod(from: _day(p['from']), settings: _settings(p)),
      ],
    );

Map<String, Object?> _balanceJson(OvertimeBalanceResult r) => {
      'date': _key(r.date),
      'balanceMs': r.balance.inMilliseconds,
      'referenceDayMs': r.referenceDay.inMilliseconds,
      'startDate': _key(r.startDate),
      'startBalanceMs': r.startBalance.inMilliseconds,
      'correctionsMs': r.corrections.inMilliseconds,
      'openEntryDates': [for (final d in r.openEntryDates) _key(d)],
      'months': [
        for (final m in r.months)
          {
            'month': '${m.month.year.toString().padLeft(4, '0')}-'
                '${m.month.month.toString().padLeft(2, '0')}',
            'overtimeMs': m.overtime.inMilliseconds,
            'correctionsMs': m.corrections.inMilliseconds,
            'endBalanceMs': m.endBalance.inMilliseconds,
          },
      ],
    };

/// Kalendertag `yyyy-MM-dd` als lokale Mitternacht.
DateTime _day(Object? key) {
  final s = key as String;
  return DateTime(int.parse(s.substring(0, 4)), int.parse(s.substring(5, 7)),
      int.parse(s.substring(8, 10)));
}

String _key(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

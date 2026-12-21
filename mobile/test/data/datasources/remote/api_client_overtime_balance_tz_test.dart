import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';

import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/data/datasources/remote/api_client.dart';
import 'package:flutter_work_time/data/models/overtime_balance_model.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';

import '../../../support/fake_signed_in_auth.dart';
import '../../../support/reported_logs.dart';
import '../../../support/timezone_guard.dart';

// Saldo-Endpunkt (#536, Teil M3): `GET /api/overtime/balance?date=&tz=`.
// Zonen-Regressionstest (#418): Bezugstag und alle Kalendertage der Antwort
// sind lokale Kalendertage, in jeder Zone gleich.

class _RecordingHttpClient extends Fake implements http.Client {
  Uri? lastUri;
  http.Response nextResponse = http.Response('{}', 200);

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    lastUri = url;
    return nextResponse;
  }
}

Map<String, dynamic> ledgerJson() => {
      'mode': 'ledger',
      'date': '2027-01-05',
      'balanceMs': 5400000,
      'referenceDayMs': -1800000,
      'startDate': '2027-01-01',
      'startBalanceMs': 3600000,
      'correctionsMs': 600000,
      'openEntryDates': ['2027-01-04', 'kaputt'],
      'months': [
        {
          'month': '2027-01',
          'overtimeMs': 1200000,
          'correctionsMs': 600000,
          'endBalanceMs': 5400000,
        },
      ],
      'lastUpdated': null,
    };

void main() {
  registerTimezoneCanary();
  final events = <LogEvent>[];
  captureLogs(events);

  late _RecordingHttpClient http_;
  late ApiClient api;

  setUp(() {
    http_ = _RecordingHttpClient();
    api = ApiClient(FakeSignedInAuth(), http_);
  });

  group('getOvertimeBalance', () {
    test('URL: date als lokaler Kalendertag, tz, ohne Profil', () async {
      http_.nextResponse = http.Response(jsonEncode(ledgerJson()), 200);
      // 23:30 lokal: der Tag ist der 05., nie der UTC-Tag
      await api.getOvertimeBalance(
          DateTime(2027, 1, 5, 23, 30), 'Europe/Berlin');
      final uri = http_.lastUri!;
      expect(uri.path, endsWith('/api/overtime/balance'));
      expect(
          uri.queryParameters, {'date': '2027-01-05', 'tz': 'Europe/Berlin'});
    });

    test('URL: Zusatzprofil, Standard-Profil ohne profileId', () async {
      http_.nextResponse = http.Response(jsonEncode(ledgerJson()), 200);
      await api.getOvertimeBalance(DateTime(2027, 1, 5), 'UTC',
          profileId: 'p1');
      expect(http_.lastUri!.queryParameters['profileId'], 'p1');
      await api.getOvertimeBalance(DateTime(2027, 1, 5), 'UTC',
          profileId: 'default');
      expect(http_.lastUri!.queryParameters.containsKey('profileId'), isFalse);
    });

    test('ledger: alle Felder, Kalendertage lokale Mitternacht', () async {
      http_.nextResponse = http.Response(jsonEncode(ledgerJson()), 200);
      final b = await api.getOvertimeBalance(DateTime(2027, 1, 5), 'UTC');
      expect(b.mode, OvertimeMode.ledger);
      expect(b.date, DateTime(2027, 1, 5));
      expect(b.balance, const Duration(minutes: 90));
      expect(b.referenceDay, const Duration(minutes: -30));
      expect(b.startDate, DateTime(2027, 1, 1));
      expect(b.startBalance, const Duration(hours: 1));
      expect(b.corrections, const Duration(minutes: 10));
      expect(b.openEntryDates, [DateTime(2027, 1, 4)]);
      expect(b.months.single.month, DateTime(2027, 1, 1));
      expect(b.months.single.endBalance, const Duration(minutes: 90));
      expect(b.lastUpdated, isNull);
      expect(b.ledgerBase(DateTime(2027, 1, 5)), const Duration(hours: 2));
      expect(b.ledgerBase(DateTime(2027, 1, 4)), const Duration(minutes: 90));
    });

    test('legacy: Saldo und lastUpdated', () async {
      http_.nextResponse = http.Response(
          jsonEncode({
            'mode': 'legacy',
            'date': '2026-12-17',
            'balanceMs': -900000,
            'referenceDayMs': 0,
            'correctionsMs': 0,
            'openEntryDates': [],
            'months': [],
            'lastUpdated': '2026-12-17T10:00:00Z',
          }),
          200);
      final b = await api.getOvertimeBalance(DateTime(2026, 12, 17), 'UTC');
      expect(b.mode, OvertimeMode.legacy);
      expect(b.balance, const Duration(minutes: -15));
      expect(b.startDate, isNull);
      expect(b.lastUpdated!.isAtSameMomentAs(DateTime.utc(2026, 12, 17, 10)),
          isTrue);
    });

    test('unbekannter Modus und fehlende Felder: legacy, 0, Bezugstag',
        () async {
      http_.nextResponse =
          http.Response(jsonEncode({'mode': 'irgendwas'}), 200);
      final b = await api.getOvertimeBalance(DateTime(2027, 3, 2, 8), 'UTC');
      expect(b.mode, OvertimeMode.legacy);
      expect(b.date, DateTime(2027, 3, 2));
      expect(b.balance, Duration.zero);
      expect(b.openEntryDates, isEmpty);
    });

    for (final status in [404, 405]) {
      test('$status (älteres Backend): ApiException ohne Fehler-Log', () async {
        http_.nextResponse = http.Response('', status);
        await expectLater(
            api.getOvertimeBalance(DateTime(2027, 1, 5), 'UTC'),
            throwsA(isA<ApiException>()
                .having((e) => e.statusCode, 'statusCode', status)));
        expect(reported(events, 'getOvertimeBalance'), isEmpty);
      });
    }

    test('500: ApiException mit Fehler-Log', () async {
      http_.nextResponse = http.Response('boom', 500);
      await expectLater(api.getOvertimeBalance(DateTime(2027, 1, 5), 'UTC'),
          throwsA(isA<ApiException>()));
      expect(reported(events, 'getOvertimeBalance'), isNotEmpty);
    });
  });

  group('getMonthlyReport mit date (#536)', () {
    test('sendet den lokalen Kalendertag', () async {
      http_.nextResponse = http.Response('{}', 200);
      await api.getMonthlyReport(2027, 1, date: DateTime(2027, 1, 5, 23, 30));
      expect(http_.lastUri!.path, endsWith('/api/reports/monthly/2027/1'));
      expect(http_.lastUri!.queryParameters, {'date': '2027-01-05'});
    });

    test('ohne date kein Parameter', () async {
      http_.nextResponse = http.Response('{}', 200);
      await api.getMonthlyReport(2027, 1, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });
  });

  group('gemerkter Stand (Roundtrip)', () {
    test('toJson/fromJson erhält alle Felder inkl. fetchedAt', () {
      final b = overtimeBalanceFromJson(ledgerJson(),
              requestedDate: DateTime(2027, 1, 5))
          .withFetchedAt(DateTime(2027, 1, 5, 12, 30));
      final back = overtimeBalanceFromJson(
          jsonDecode(jsonEncode(overtimeBalanceToJson(b)))
              as Map<String, dynamic>,
          requestedDate: DateTime(2000));
      expect(back.mode, b.mode);
      expect(back.date, b.date);
      expect(back.balance, b.balance);
      expect(back.referenceDay, b.referenceDay);
      expect(back.startDate, b.startDate);
      expect(back.startBalance, b.startBalance);
      expect(back.corrections, b.corrections);
      expect(back.openEntryDates, b.openEntryDates);
      expect(back.months.single.month, b.months.single.month);
      expect(back.fetchedAt, DateTime(2027, 1, 5, 12, 30));
    });
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';

import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/data/datasources/remote/api_client.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';

import '../../../support/fake_signed_in_auth.dart';
import '../../../support/reported_logs.dart';
import '../../../support/timezone_guard.dart';

// Korrekturbuchungen (#536, Teil M4): `GET/POST /api/overtime/corrections`,
// `DELETE /api/overtime/corrections/{id}`. Zonen-Regressionstest (#418): der
// Buchungstag und die Tage der Antwort sind lokale Kalendertage.

class _RecordingHttpClient extends Fake implements http.Client {
  String? lastMethod;
  Uri? lastUri;
  Object? lastBody;
  http.Response nextResponse = http.Response('[]', 200);

  Future<http.Response> _record(String method, Uri url, Object? body) async {
    lastMethod = method;
    lastUri = url;
    lastBody = body;
    return nextResponse;
  }

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) =>
      _record('GET', url, null);

  @override
  Future<http.Response> post(Uri url,
          {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
      _record('POST', url, body);

  @override
  Future<http.Response> delete(Uri url,
          {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
      _record('DELETE', url, body);
}

Map<String, dynamic> _correctionJson() => {
      'id': 'abc123',
      'date': '2027-01-05',
      'amountMs': -5400000,
      'note': 'Abgleich',
      'createdAt': '2027-01-05T08:30:00+00:00',
    };

Map<String, dynamic> _balanceJson() => {
      'mode': 'ledger',
      'date': '2027-01-05',
      'balanceMs': 1800000,
      'referenceDayMs': 600000,
      'startDate': '2027-01-01',
      'startBalanceMs': 7200000,
      'correctionsMs': -5400000,
      'openEntryDates': [],
      'months': [],
      'lastUpdated': null,
    };

http.Response _problem(int status, String code, [String? field]) =>
    http.Response(
        jsonEncode({
          'type': 'about:blank',
          'title': 'x',
          'status': status,
          'code': code,
          'field': field,
        }),
        status);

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

  group('getOvertimeCorrections', () {
    test('URL ohne/mit Profil, Liste über die Lesegrenze', () async {
      http_.nextResponse = http.Response(
          jsonEncode([
            _correctionJson(),
            {'id': 'ohne-tag', 'amountMs': 60000},
            {
              'id': 'x2',
              'date': '2027-01-04',
              'amountMs': 60000,
              'note': null,
              'createdAt': '2027-01-04T22:30:00Z',
            },
          ]),
          200);
      final list = await api.getOvertimeCorrections();
      expect(http_.lastMethod, 'GET');
      expect(http_.lastUri!.path, endsWith('/api/overtime/corrections'));
      expect(http_.lastUri!.queryParameters, isEmpty);
      expect(list.map((c) => c.id), ['abc123', 'x2']);
      final c = list.first;
      expect(c.date, DateTime(2027, 1, 5));
      expect(c.amount, const Duration(minutes: -90));
      expect(c.note, 'Abgleich');
      expect(c.createdAt!.isAtSameMomentAs(DateTime.utc(2027, 1, 5, 8, 30)),
          isTrue);
      // Der Tag kommt aus `date`, nie aus `createdAt` (westlich von UTC wäre
      // das der Vortag, östlich der Folgetag).
      expect(list.last.date, DateTime(2027, 1, 4));
      expect(list.last.note, isNull);

      await api.getOvertimeCorrections(profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
      await api.getOvertimeCorrections(profileId: 'default');
      expect(http_.lastUri!.queryParameters, isEmpty);
    });

    test('409 ledger_inactive: ApiException mit code, kein Log', () async {
      http_.nextResponse = _problem(409, 'ledger_inactive');
      await expectLater(
          api.getOvertimeCorrections(),
          throwsA(isA<ApiException>()
              .having((e) => e.statusCode, 'status', 409)
              .having((e) => e.code, 'code', 'ledger_inactive')
              .having((e) => e.field, 'field', isNull)));
      expect(reported(events, 'ApiClient'), isEmpty);
    });
  });

  group('addOvertimeCorrection', () {
    test('Body: date als lokaler Kalendertag, targetBalanceMs, Notiz getrimmt',
        () async {
      http_.nextResponse = http.Response(
          jsonEncode(
              {'correction': _correctionJson(), 'balance': _balanceJson()}),
          201);
      // 23:30 lokal: der Tag ist der 05., nie der UTC-Tag
      final r = await api.addOvertimeCorrection(
          date: DateTime(2027, 1, 5, 23, 30),
          targetBalance: const Duration(minutes: 30),
          note: '  Abgleich  ',
          profileId: 'p1');
      expect(http_.lastMethod, 'POST');
      expect(http_.lastUri!.path, endsWith('/api/overtime/corrections'));
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
      expect(jsonDecode(http_.lastBody! as String), {
        'date': '2027-01-05',
        'targetBalanceMs': 1800000,
        'note': 'Abgleich',
      });
      expect(r.unchanged, isFalse);
      expect(r.correction!.id, 'abc123');
      expect(r.balance.mode, OvertimeMode.ledger);
      expect(r.balance.date, DateTime(2027, 1, 5));
      expect(r.balance.balance, const Duration(minutes: 30));
      expect(r.balance.ledgerBase(DateTime(2027, 1, 5)),
          const Duration(minutes: 20));
    });

    test('leere Notiz fehlt im Body; Betrag statt Zielwert', () async {
      http_.nextResponse = http.Response(
          jsonEncode(
              {'correction': _correctionJson(), 'balance': _balanceJson()}),
          201);
      await api.addOvertimeCorrection(
          date: DateTime(2027, 1, 5),
          amount: const Duration(minutes: -90),
          note: '   ');
      expect(jsonDecode(http_.lastBody! as String),
          {'date': '2027-01-05', 'amountMs': -5400000});
    });

    test('200 mit correction null: unverändert, Saldo übernommen', () async {
      http_.nextResponse = http.Response(
          jsonEncode({'correction': null, 'balance': _balanceJson()}), 200);
      final r = await api.addOvertimeCorrection(
          date: DateTime(2027, 1, 5), targetBalance: Duration.zero);
      expect(r.unchanged, isTrue);
      expect(r.balance.balance, const Duration(minutes: 30));
    });

    for (final (status, code, field) in [
      (400, 'invalid_note', 'note'),
      (400, 'invalid_amount', 'targetBalanceMs'),
      (400, 'before_start', 'date'),
      (400, 'too_many_corrections', null),
      (409, 'concurrent_update', null),
      (409, 'ledger_inactive', null),
    ]) {
      test('$status $code: ApiException mit code/field, Body nicht im Log',
          () async {
        http_.nextResponse = _problem(status, code, field);
        await expectLater(
            api.addOvertimeCorrection(
                date: DateTime(2027, 1, 5),
                targetBalance: Duration.zero,
                note: 'geheim'),
            throwsA(isA<ApiException>()
                .having((e) => e.statusCode, 'status', status)
                .having((e) => e.code, 'code', code)
                .having((e) => e.field, 'field', field)));
        expect(events.where((e) => '${e.message}'.contains(code)), isEmpty);
      });
    }

    test('500 ohne Problem-Details: ApiException ohne code', () async {
      http_.nextResponse = http.Response('kaputt', 500);
      await expectLater(
          api.addOvertimeCorrection(
              date: DateTime(2027, 1, 5), targetBalance: Duration.zero),
          throwsA(isA<ApiException>()
              .having((e) => e.statusCode, 'status', 500)
              .having((e) => e.code, 'code', isNull)));
    });
  });

  group('deleteOvertimeCorrection', () {
    test('204, ID im Pfad kodiert, Profil', () async {
      http_.nextResponse = http.Response('', 204);
      await api.deleteOvertimeCorrection('a/b c', profileId: 'p1');
      expect(http_.lastMethod, 'DELETE');
      expect(
          http_.lastUri!.path, endsWith('/api/overtime/corrections/a%2Fb%20c'));
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('404 not_found', () async {
      http_.nextResponse = _problem(404, 'not_found');
      await expectLater(
          api.deleteOvertimeCorrection('x'),
          throwsA(isA<ApiException>()
              .having((e) => e.statusCode, 'status', 404)
              .having((e) => e.code, 'code', 'not_found')));
    });
  });
}

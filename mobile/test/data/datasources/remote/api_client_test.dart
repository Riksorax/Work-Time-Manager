import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/data/datasources/remote/api_client.dart';
import 'package:flutter_work_time/data/models/work_entry_model.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';

import 'package:logger/logger.dart';

import '../../../support/fake_signed_in_auth.dart';
import '../../../support/reported_logs.dart';

/// Zeichnet den letzten Request auf, statt echte HTTP-Aufrufe zu machen.
class _RecordingHttpClient extends Fake implements http.Client {
  Uri? lastUri;
  Object? lastBody;
  http.Response nextResponse = http.Response('{}', 200);

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    lastUri = url;
    return nextResponse;
  }

  @override
  Future<http.Response> put(Uri url,
      {Map<String, String>? headers, Object? body, Encoding? encoding}) async {
    lastUri = url;
    lastBody = body;
    return nextResponse;
  }

  String? lastMethod;

  @override
  Future<http.Response> patch(Uri url,
      {Map<String, String>? headers, Object? body, Encoding? encoding}) async {
    lastMethod = 'PATCH';
    lastUri = url;
    lastBody = body;
    return nextResponse;
  }

  @override
  Future<http.Response> delete(Uri url,
      {Map<String, String>? headers, Object? body, Encoding? encoding}) async {
    lastUri = url;
    return nextResponse;
  }
}

void main() {
  final logs = <LogEvent>[];
  captureLogs(logs);

  late _RecordingHttpClient http_;
  late FakeSignedInAuth auth;
  late ApiClient api;

  setUp(() {
    http_ = _RecordingHttpClient();
    auth = FakeSignedInAuth();
    api = ApiClient(auth, http_);
  });

  group('ApiClient — Fehlerfälle (#522)', () {
    test('ohne angemeldeten Nutzer: NotSignedInException, kein Request',
        () async {
      auth.signedIn = false;
      await expectLater(
        api.getWorkEntriesForMonth(2026, 10),
        throwsA(isA<NotSignedInException>()
            .having((e) => e.operation, 'operation', 'getWorkEntriesForMonth')),
      );
      expect(http_.lastUri, isNull);
    });

    test(
        'Abmeldung während des Token-Abrufs (no-current-user): '
        'NotSignedInException, kein Request', () async {
      auth.tokenError = firebase.FirebaseAuthException(
          code: 'no-current-user', message: 'No user currently signed in.');
      await expectLater(
          api.getOvertime(), throwsA(isA<NotSignedInException>()));
      expect(http_.lastUri, isNull);
    });

    test('anderer Auth-Fehler beim Token-Abruf wird weitergereicht', () async {
      auth.tokenError = firebase.FirebaseAuthException(
          code: 'network-request-failed', message: 'offline');
      await expectLater(
        api.getOvertime(),
        throwsA(isA<firebase.FirebaseAuthException>()
            .having((e) => e.code, 'code', 'network-request-failed')),
      );
    });

    test('Antwort mit anderem Status: ApiException mit Status, ohne Body',
        () async {
      http_.nextResponse = http.Response('{"geheim":"wert"}', 503);
      await expectLater(
        api.getWorkEntriesForMonth(2026, 10),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 503)
            .having((e) => e.toString(), 'toString',
                'API getWorkEntriesForMonth fehlgeschlagen (503)')),
      );
    });
  });

  group('ApiClient — profileId-Query-Parameter (siehe #239/#291/#292)', () {
    test('getDailyReport ohne profileId hängt keinen Query-Parameter an',
        () async {
      await api.getDailyReport(2026, 9, 26);
      expect(http_.lastUri!.queryParameters, isEmpty);
      expect(http_.lastUri!.path, '/api/reports/daily/2026/9/26');
    });

    test(
        'getDailyReport mit profileId "default" hängt keinen Query-Parameter an',
        () async {
      await api.getDailyReport(2026, 9, 26, profileId: 'default');
      expect(http_.lastUri!.queryParameters, isEmpty);
    });

    test('getDailyReport mit zusätzlichem Profil hängt ?profileId= an',
        () async {
      await api.getDailyReport(2026, 9, 26, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('getWeeklyReport gibt profileId weiter', () async {
      await api.getWeeklyReport(2026, 9, 26, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
      expect(http_.lastUri!.path, '/api/reports/weekly/2026/9/26');
    });

    test('getMonthlyReport gibt profileId weiter', () async {
      await api.getMonthlyReport(2026, 9, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
      expect(http_.lastUri!.path, '/api/reports/monthly/2026/9');
    });

    test('getYearlyLeave: Pfad und Antwort (#535)', () async {
      http_.nextResponse = http.Response(
          '{"year":2026,"vacationDaysPerYear":30,"vacationDaysTaken":4,'
          '"vacationDaysRemaining":26,"sickDays":2,"extra":1}',
          200);
      final json = await api.getYearlyLeave(2026);
      expect(http_.lastUri!.path, '/api/reports/yearly/2026');
      expect(http_.lastUri!.queryParameters, isEmpty);
      expect(json['vacationDaysTaken'], 4);
      expect(json['sickDays'], 2);
    });

    test('getYearlyLeave gibt profileId weiter', () async {
      await api.getYearlyLeave(2026, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('getYearlyLeave: Fehlerstatus als ApiException', () async {
      http_.nextResponse = http.Response('', 500);
      await expectLater(
        api.getYearlyLeave(2026),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.operation, 'operation', 'getYearlyLeave')),
      );
    });

    test('getYearlyLeave ohne Anmeldung: NotSignedInException', () async {
      auth.signedIn = false;
      await expectLater(
          api.getYearlyLeave(2026), throwsA(isA<NotSignedInException>()));
      expect(http_.lastUri, isNull);
    });

    test('getWorkEntriesForMonth gibt profileId weiter', () async {
      http_.nextResponse = http.Response('[]', 200);
      await api.getWorkEntriesForMonth(2026, 9, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('saveWorkEntry gibt profileId weiter', () async {
      http_.nextResponse = http.Response('', 204);
      final entry = WorkEntryModel(
        id: '2026-9-26',
        date: DateTime(2026, 9, 26),
        type: WorkEntryType.work,
      );
      await api.saveWorkEntry(entry, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('deleteWorkEntry gibt profileId weiter', () async {
      http_.nextResponse = http.Response('', 204);
      await api.deleteWorkEntry(2026, 9, 26, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('getOvertime ohne profileId hängt keinen Query-Parameter an',
        () async {
      http_.nextResponse = http.Response('{"minutes": 0}', 200);
      await api.getOvertime();
      expect(http_.lastUri!.queryParameters, isEmpty);
    });

    test('getOvertime gibt profileId weiter', () async {
      http_.nextResponse = http.Response('{"minutes": 0}', 200);
      await api.getOvertime(profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('saveOvertime gibt profileId weiter', () async {
      http_.nextResponse = http.Response('', 204);
      await api.saveOvertime(30, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('getSettings gibt profileId weiter', () async {
      http_.nextResponse = http.Response('{}', 200);
      await api.getSettings(profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });

    test('putSettings gibt profileId weiter', () async {
      http_.nextResponse = http.Response('', 204);
      await api.putSettings({}, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
    });
  });

  group('ApiClient — patchSettings (#597)', () {
    Map<String, dynamic> body() =>
        jsonDecode(http_.lastBody! as String) as Map<String, dynamic>;

    test('PATCH mit nur den Feldern, Antwort = Einstellungen nach dem Merge',
        () async {
      http_.nextResponse =
          http.Response('{"weeklyTargetHours":35,"workdays":[1,2,3]}', 200);
      final result = await api.patchSettings({'vacationDaysPerYear': 25});
      expect(http_.lastMethod, 'PATCH');
      expect(http_.lastUri!.path, '/api/settings');
      expect(http_.lastUri!.queryParameters, isEmpty);
      expect(body(), {'vacationDaysPerYear': 25});
      expect(result['weeklyTargetHours'], 35);
    });

    test('effectiveDate als lokaler Kalendertag yyyy-MM-dd', () async {
      http_.nextResponse = http.Response('{}', 200);
      await api.patchSettings({'weeklyTargetHours': 30},
          effectiveDate: DateTime(2026, 3, 2, 23, 59));
      expect(body(), {'weeklyTargetHours': 30, 'effectiveDate': '2026-03-02'});
    });

    test('Zusatzprofil: profileId als Query', () async {
      http_.nextResponse = http.Response('{}', 200);
      await api.patchSettings({
        'workdays': [1]
      }, profileId: 'p1');
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
      await api.patchSettings({
        'workdays': [1]
      }, profileId: 'default');
      expect(http_.lastUri!.queryParameters, isEmpty);
    });

    test('400: ApiException mit code und field, nichts an Crashlytics',
        () async {
      http_.nextResponse = http.Response(
          '{"title":"x","code":"invalid_value","field":"weeklyTargetHours",'
          '"detail":"geheim 999"}',
          400);
      await expectLater(
        api.patchSettings({'weeklyTargetHours': 999}),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 400)
            .having((e) => e.code, 'code', 'invalid_value')
            .having((e) => e.field, 'field', 'weeklyTargetHours')),
      );
      expect(reported(logs, 'patchSettings'), isEmpty);
      expect(logs.map((e) => '${e.message}').join(), isNot(contains('999')));
    });

    test('500 ohne JSON: ApiException ohne code', () async {
      http_.nextResponse = http.Response('kaputt', 500);
      await expectLater(
        api.patchSettings({
          'workdays': [1]
        }),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.code, 'code', isNull)),
      );
    });
  });

  group('ApiClient — saveOvertime keepLastUpdated (#406)', () {
    Map<String, dynamic> body() =>
        jsonDecode(http_.lastBody! as String) as Map<String, dynamic>;

    setUp(() => http_.nextResponse = http.Response('', 204));

    test('ohne Parameter bleibt der Body unverändert {minutes}', () async {
      await api.saveOvertime(30);
      expect(body(), {'minutes': 30});
      expect(body().containsKey('keepLastUpdated'), isFalse);
    });

    test('keepLastUpdated: true sendet das Feld im Body', () async {
      await api.saveOvertime(30, keepLastUpdated: true);
      expect(body(), {'minutes': 30, 'keepLastUpdated': true});
    });

    test('mit profileId: Query nur profileId, Feld im Body', () async {
      await api.saveOvertime(30, profileId: 'p1', keepLastUpdated: true);
      expect(http_.lastUri!.queryParameters, {'profileId': 'p1'});
      expect(body(), {'minutes': 30, 'keepLastUpdated': true});
    });

    test('keepLastUpdated: false explizit sendet kein Feld', () async {
      await api.saveOvertime(30, keepLastUpdated: false);
      expect(body(), {'minutes': 30});
    });
  });

  group('ApiClient — isHomeOffice (#277)', () {
    Map<String, dynamic> sentJson() =>
        jsonDecode(http_.lastBody! as String) as Map<String, dynamic>;

    Future<void> save(bool flag) async {
      http_.nextResponse = http.Response('', 204);
      await api.saveWorkEntry(WorkEntryModel(
        id: '2026-06-05',
        date: DateTime(2026, 6, 5),
        isHomeOffice: flag,
      ));
    }

    test('PUT sendet isHomeOffice true und false immer mit', () async {
      await save(true);
      expect(sentJson()['isHomeOffice'], isTrue);
      await save(false);
      expect(sentJson().containsKey('isHomeOffice'), isTrue);
      expect(sentJson()['isHomeOffice'], isFalse);
    });

    Future<bool> read(Map<String, dynamic> extra) async {
      http_.nextResponse = http.Response(
          jsonEncode({
            'id': '2026-06-05',
            'date': '2026-06-05T00:00:00Z',
            'type': 'work',
            ...extra,
          }),
          200);
      final e = await api.getWorkEntry(2026, 6, 5);
      return e!.isHomeOffice;
    }

    test('GET liest true, false, null und fehlendes Feld', () async {
      expect(await read({'isHomeOffice': true}), isTrue);
      expect(await read({'isHomeOffice': false}), isFalse);
      expect(await read({'isHomeOffice': null}), isFalse);
      expect(await read({}), isFalse);
    });
  });

  group('ApiClient — workLocations (#526)', () {
    Map<String, dynamic> sentJson() =>
        jsonDecode(http_.lastBody! as String) as Map<String, dynamic>;

    Future<void> save(List<String>? locations) async {
      http_.nextResponse = http.Response('', 204);
      await api.saveWorkEntry(WorkEntryModel(
        id: '2026-06-05',
        date: DateTime(2026, 6, 5),
        workLocations: locations,
      ));
    }

    test('null wird nicht gesendet (gespeicherte Orte bleiben)', () async {
      await save(null);
      expect(sentJson().containsKey('workLocations'), isFalse);
      // isHomeOffice dagegen immer.
      expect(sentJson().containsKey('isHomeOffice'), isTrue);
    });

    test('[] wird gesendet (entfernt die Orte)', () async {
      await save(const []);
      expect(sentJson()['workLocations'], isEmpty);
      expect(sentJson()['workLocations'], isA<List>());
    });

    test('Liste wird bereinigt gesendet', () async {
      await save(const [' Büro ', 'büro', 'Kunde', '']);
      expect(sentJson()['workLocations'], ['Büro', 'Kunde']);
    });

    test('frische Einträge (Schnelleintrag/Batch/Neu-Eintrag) senden nichts',
        () async {
      http_.nextResponse = http.Response('', 204);
      await api.saveWorkEntry(WorkEntryModel.fromEntity(WorkEntryEntity(
        id: '2026-06-05',
        date: DateTime(2026, 6, 5),
        type: WorkEntryType.vacation,
        isManuallyEntered: true,
      )));
      expect(sentJson().containsKey('workLocations'), isFalse);
    });

    Future<List<String>?> read(Map<String, dynamic> extra) async {
      http_.nextResponse = http.Response(
          jsonEncode({
            'id': '2026-06-05',
            'date': '2026-06-05T00:00:00Z',
            'type': 'work',
            ...extra,
          }),
          200);
      return (await api.getWorkEntry(2026, 6, 5))!.workLocations;
    }

    test('GET liest Liste; fehlend/null ergibt leer, nie null', () async {
      expect(
          await read({
            'workLocations': ['A', 'B']
          }),
          ['A', 'B']);
      expect(await read({'workLocations': <String>[]}), isEmpty);
      expect(await read({'workLocations': null}), isEmpty);
      expect(await read({}), isNotNull);
      expect(await read({}), isEmpty);
    });
  });
}

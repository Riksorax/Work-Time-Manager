import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/data/repositories/caching_work_repository.dart';
import 'package:flutter_work_time/data/repositories/hybrid_work_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/local_work_repository_impl.dart';
import 'package:flutter_work_time/domain/entities/break_entity.dart';
import 'package:flutter_work_time/domain/entities/overtime_freshness.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:flutter_work_time/domain/repositories/work_repository.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/reported_logs.dart';

// #580: Offline-Speicher der Einträge (Plan 4.2/4.3). Feste Uhr und feste
// Tage, keine Abhängigkeit von Datum oder Zeitzone.

/// API-Repository im Speicher; [offline] wirft wie `package:http` ohne Netz.
class _Api implements WorkRepository {
  final Map<String, WorkEntryEntity> store = {};
  bool offline = false;
  Object? failWith;
  int reads = 0;

  void _check() {
    if (offline) throw const SocketException('offline');
    final f = failWith;
    if (f != null) throw f;
  }

  static String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  @override
  Future<WorkEntryEntity> getWorkEntry(DateTime date) async {
    reads++;
    _check();
    return store[_key(date)] ??
        WorkEntryEntity(
            id: _key(date), date: DateTime(date.year, date.month, date.day));
  }

  @override
  Future<List<WorkEntryEntity>> getWorkEntriesForMonth(
      int year, int month) async {
    reads++;
    _check();
    return store.values
        .where((e) => e.date.year == year && e.date.month == month)
        .toList();
  }

  @override
  Future<void> saveWorkEntry(WorkEntryEntity entry) async {
    _check();
    store[entry.id] = entry;
  }

  @override
  Future<void> deleteWorkEntry(String entryId) async {
    _check();
    store.remove(entryId);
  }

  @override
  OvertimeFreshness get entriesFreshness => OvertimeFreshness.current;

  @override
  DateTime? get entriesFetchedAt => null;
}

WorkEntryEntity _entry(int y, int m, int d,
        {int start = 8, int end = 16, List<String>? locations}) =>
    WorkEntryEntity(
      id: '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}',
      date: DateTime(y, m, d),
      workStart: DateTime(y, m, d, start),
      workEnd: DateTime(y, m, d, end),
      breaks: [
        BreakEntity(
          id: 'b$d',
          name: 'Mittag',
          start: DateTime(y, m, d, 12),
          end: DateTime(y, m, d, 12, 30),
        ),
      ],
      isHomeOffice: d.isEven,
      workLocations: locations,
    );

const _uid = 'uidAlice0000000000000000001';
const _uidB = 'uidBob000000000000000000002';

void main() {
  final logs = <LogEvent>[];
  captureLogs(logs);

  late SharedPreferences prefs;
  late _Api api;
  late DateTime now;

  CachingWorkRepository repo(
          {String userId = _uid, String? profileId, _Api? inner}) =>
      CachingWorkRepository(
        inner: inner ?? api,
        prefs: prefs,
        userId: userId,
        profileId: profileId,
        clock: () => now,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    api = _Api();
    now = DateTime(2026, 12, 14, 9, 30);
    api.store['2026-12-10'] = _entry(2026, 12, 10, locations: ['Büro']);
    api.store['2026-12-11'] = _entry(2026, 12, 11, start: 7);
  });

  group('Lesen', () {
    test('online: immer der Server, Frische current, Stand gemerkt', () async {
      final r = repo();
      final entries = await r.getWorkEntriesForMonth(2026, 12);
      expect(entries, hasLength(2));
      expect(r.entriesFreshness, OvertimeFreshness.current);
      expect(r.entriesFetchedAt, isNull);
      expect(prefs.getString(CachingWorkRepository.keyFor(userId: _uid)),
          isNotNull);
      // Auch mit gemerktem Stand liest online der Server.
      api.store['2026-12-12'] = _entry(2026, 12, 12);
      expect(await r.getWorkEntriesForMonth(2026, 12), hasLength(3));
      expect(api.reads, 2);
    });

    test('offline mit Speicher: gemerkter Monat, cached mit Abrufzeit',
        () async {
      await repo().getWorkEntriesForMonth(2026, 12);
      final fetched = now;
      now = DateTime(2026, 12, 15, 7);
      api.offline = true;
      // Neuer Aufbau (Neustart der App): Stand kommt aus den Prefs.
      final r = repo();
      final entries = await r.getWorkEntriesForMonth(2026, 12);
      expect(r.entriesFreshness, OvertimeFreshness.cached);
      expect(r.entriesFetchedAt, fetched);
      expect(entries.map((e) => e.id), ['2026-12-10', '2026-12-11']);
      final e10 = entries.first;
      final orig = api.store['2026-12-10']!;
      expect(e10.date, DateTime(2026, 12, 10));
      expect(e10.workStart, orig.workStart);
      expect(e10.workEnd, orig.workEnd);
      expect(e10.breaks.single.start, orig.breaks.single.start);
      expect(e10.breaks.single.end, orig.breaks.single.end);
      expect(e10.isHomeOffice, isTrue);
      expect(e10.workLocations, ['Büro']);
      // Erwartbar: kein Crashlytics-Report.
      expect(reported(logs, '[CachingWorkRepository]'), isEmpty);
    });

    test('offline ohne Speicher: Fehler geht weiter (Fehlerzustand #573)',
        () async {
      api.offline = true;
      final r = repo();
      await expectLater(
          r.getWorkEntriesForMonth(2026, 12), throwsA(isA<SocketException>()));
      await expectLater(r.getWorkEntry(DateTime(2026, 12, 14)),
          throwsA(isA<SocketException>()));
      expect(r.entriesFreshness, OvertimeFreshness.current);
    });

    for (final entry in transientNetworkErrors.entries) {
      test('offline (${entry.key}) nutzt den Speicher', () async {
        await repo().getWorkEntriesForMonth(2026, 12);
        api.failWith = entry.value;
        final r = repo();
        expect(await r.getWorkEntriesForMonth(2026, 12), hasLength(2));
        expect(r.entriesFreshness, OvertimeFreshness.cached);
      });
    }

    for (final (name, error) in [
      ('NotSignedInException', const NotSignedInException('get')),
      ('ApiException(500)', const ApiException('get', 500)),
    ]) {
      test('$name: nie der Speicher, Fehler geht weiter', () async {
        await repo().getWorkEntriesForMonth(2026, 12);
        api.failWith = error;
        final r = repo();
        await expectLater(r.getWorkEntriesForMonth(2026, 12), throwsA(error));
        await expectLater(
            r.getWorkEntry(DateTime(2026, 12, 10)), throwsA(error));
      });
    }

    test('Tag offline: aus dem Monat, bekannt leer, unbekannt wirft', () async {
      await repo().getWorkEntriesForMonth(2026, 12);
      api.offline = true;
      final r = repo();
      final e = await r.getWorkEntry(DateTime(2026, 12, 11));
      expect(e.workStart, DateTime(2026, 12, 11, 7));
      expect(r.entriesFreshness, OvertimeFreshness.cached);
      // Ganzer Monat geladen: ein Tag ohne Eintrag ist bekannt leer.
      final empty = await r.getWorkEntry(DateTime(2026, 12, 14));
      expect(empty.workStart, isNull);
      expect(empty.date, DateTime(2026, 12, 14));
      // November nie geladen.
      await expectLater(r.getWorkEntry(DateTime(2026, 11, 3)),
          throwsA(isA<SocketException>()));
    });

    test('nur einzelne Tage bekannt: Monat offline nicht lieferbar', () async {
      final online = repo();
      await online.getWorkEntry(DateTime(2026, 12, 14)); // leer
      await online.getWorkEntry(DateTime(2026, 12, 10));
      final fetched = now;
      api.offline = true;
      final r = repo();
      await expectLater(
          r.getWorkEntriesForMonth(2026, 12), throwsA(isA<SocketException>()));
      expect((await r.getWorkEntry(DateTime(2026, 12, 14))).workStart, isNull);
      expect((await r.getWorkEntry(DateTime(2026, 12, 10))).workStart,
          DateTime(2026, 12, 10, 8));
      expect(r.entriesFetchedAt, fetched);
      await expectLater(r.getWorkEntry(DateTime(2026, 12, 11)),
          throwsA(isA<SocketException>()));
    });

    test('Abrufzeit eines Tags: der spätere von Monat und Tag', () async {
      final r = repo();
      await r.getWorkEntriesForMonth(2026, 12);
      now = DateTime(2026, 12, 14, 11);
      await r.getWorkEntry(DateTime(2026, 12, 11));
      api.offline = true;
      await r.getWorkEntry(DateTime(2026, 12, 11));
      expect(r.entriesFetchedAt, DateTime(2026, 12, 14, 11));
      await r.getWorkEntry(DateTime(2026, 12, 10));
      expect(r.entriesFetchedAt, DateTime(2026, 12, 14, 9, 30));
    });

    test('nach dem Netz wieder current', () async {
      final r = repo();
      await r.getWorkEntriesForMonth(2026, 12);
      api.offline = true;
      await r.getWorkEntriesForMonth(2026, 12);
      expect(r.entriesFreshness, OvertimeFreshness.cached);
      api.offline = false;
      await r.getWorkEntry(DateTime(2026, 12, 10));
      expect(r.entriesFreshness, OvertimeFreshness.current);
      expect(r.entriesFetchedAt, isNull);
    });

    test('unlesbarer Speicher: wie ohne Speicher, online überschrieben',
        () async {
      await prefs.setString(
          CachingWorkRepository.keyFor(userId: _uid), '{kaputt');
      api.offline = true;
      await expectLater(repo().getWorkEntriesForMonth(2026, 12),
          throwsA(isA<SocketException>()));
      api.offline = false;
      await repo().getWorkEntriesForMonth(2026, 12);
      api.offline = true;
      expect(await repo().getWorkEntriesForMonth(2026, 12), hasLength(2));
      // Unerwartet, aber ohne Nutzerdaten in der Meldung.
      expect(
          reported(logs, '[CachingWorkRepository]')
              .every((e) => !e.message.toString().contains('kaputt')),
          isTrue);
    });
  });

  group('Write-through', () {
    test('Speichern zieht den Tag nach, Orte null behalten die alten',
        () async {
      final r = repo();
      await r.getWorkEntriesForMonth(2026, 12);
      // Neuer Eintrag und Änderung ohne Orte (Schnelleintrag, #526).
      await r.saveWorkEntry(_entry(2026, 12, 14, start: 9));
      await r.saveWorkEntry(_entry(2026, 12, 10, end: 18));
      api.offline = true;
      final offline = repo();
      final entries = await offline.getWorkEntriesForMonth(2026, 12);
      expect(entries.map((e) => e.id).toSet(),
          {'2026-12-10', '2026-12-11', '2026-12-14'});
      final e10 = entries.firstWhere((e) => e.id == '2026-12-10');
      expect(e10.workEnd, DateTime(2026, 12, 10, 18));
      expect(e10.workLocations, ['Büro']);
      expect((await offline.getWorkEntry(DateTime(2026, 12, 14))).workStart,
          DateTime(2026, 12, 14, 9));
    });

    test('Speichern ohne gemerkten Monat: Tag ist danach bekannt', () async {
      final r = repo();
      await r.saveWorkEntry(_entry(2026, 12, 14));
      api.offline = true;
      expect((await repo().getWorkEntry(DateTime(2026, 12, 14))).workStart,
          DateTime(2026, 12, 14, 8));
    });

    test('Löschen entfernt den Tag, er ist danach bekannt leer', () async {
      final r = repo();
      await r.getWorkEntriesForMonth(2026, 12);
      await r.deleteWorkEntry('2026-12-11');
      api.offline = true;
      final offline = repo();
      expect((await offline.getWorkEntriesForMonth(2026, 12)).map((e) => e.id),
          ['2026-12-10']);
      expect((await offline.getWorkEntry(DateTime(2026, 12, 11))).workStart,
          isNull);
    });

    test('Speichern scheitert: Speicher unverändert, Fehler geht weiter',
        () async {
      final r = repo();
      await r.getWorkEntriesForMonth(2026, 12);
      final before =
          prefs.getString(CachingWorkRepository.keyFor(userId: _uid));
      api.offline = true;
      await expectLater(r.saveWorkEntry(_entry(2026, 12, 14)),
          throwsA(isA<SocketException>()));
      await expectLater(
          r.deleteWorkEntry('2026-12-10'), throwsA(isA<SocketException>()));
      expect(
          prefs.getString(CachingWorkRepository.keyFor(userId: _uid)), before);
    });
  });

  group('Trennung je Nutzer und Profil', () {
    test('Schlüssel enthalten UID und Profil', () {
      expect(CachingWorkRepository.keyFor(userId: _uid),
          'work_entries_cache_$_uid');
      expect(CachingWorkRepository.keyFor(userId: _uid, profileId: 'default'),
          'work_entries_cache_$_uid');
      expect(CachingWorkRepository.keyFor(userId: _uid, profileId: 'p1'),
          'work_entries_cache_${_uid}_p1');
    });

    test('anderer Nutzer und anderes Profil sehen nie fremde Einträge',
        () async {
      await repo().getWorkEntriesForMonth(2026, 12);
      api.offline = true;
      await expectLater(repo(userId: _uidB).getWorkEntriesForMonth(2026, 12),
          throwsA(isA<SocketException>()));
      await expectLater(repo(profileId: 'p1').getWorkEntriesForMonth(2026, 12),
          throwsA(isA<SocketException>()));
      // Zusatzprofil mit eigenem Stand.
      final apiP1 = _Api()..store['2026-12-02'] = _entry(2026, 12, 2);
      await repo(profileId: 'p1', inner: apiP1)
          .getWorkEntriesForMonth(2026, 12);
      apiP1.offline = true;
      expect(
          (await repo(profileId: 'p1', inner: apiP1)
                  .getWorkEntriesForMonth(2026, 12))
              .map((e) => e.id),
          ['2026-12-02']);
      expect((await repo().getWorkEntriesForMonth(2026, 12)), hasLength(2));
    });
  });

  group('Umfang', () {
    test('höchstens drei Monate: aktueller und Vormonat bleiben', () async {
      final r = repo();
      // Dezember (aktuell) zuerst, dann drei ältere Monate.
      await r.getWorkEntriesForMonth(2026, 12);
      now = now.add(const Duration(minutes: 1));
      await r.getWorkEntriesForMonth(2026, 11);
      now = now.add(const Duration(minutes: 1));
      await r.getWorkEntriesForMonth(2026, 8);
      now = now.add(const Duration(minutes: 1));
      await r.getWorkEntriesForMonth(2026, 9);
      final stored = jsonDecode(
              prefs.getString(CachingWorkRepository.keyFor(userId: _uid))!)
          as Map<String, dynamic>;
      expect(stored.keys.toSet(), {'2026-12', '2026-11', '2026-09'});
      // Erneutes Lesen eines älteren Monats verdrängt den anderen älteren.
      now = now.add(const Duration(minutes: 1));
      await r.getWorkEntriesForMonth(2026, 8);
      final again = jsonDecode(
              prefs.getString(CachingWorkRepository.keyFor(userId: _uid))!)
          as Map<String, dynamic>;
      expect(again.keys.toSet(), {'2026-12', '2026-11', '2026-08'});
    });

    test('Jahreswechsel: Dezember ist im Januar der Vormonat', () async {
      now = DateTime(2027, 1, 5, 8);
      final r = repo();
      await r.getWorkEntriesForMonth(2026, 12);
      now = now.add(const Duration(minutes: 1));
      await r.getWorkEntriesForMonth(2026, 10);
      now = now.add(const Duration(minutes: 1));
      await r.getWorkEntriesForMonth(2026, 9);
      now = now.add(const Duration(minutes: 1));
      await r.getWorkEntriesForMonth(2027, 1);
      final stored = jsonDecode(
              prefs.getString(CachingWorkRepository.keyFor(userId: _uid))!)
          as Map<String, dynamic>;
      expect(stored.keys.toSet(), {'2027-01', '2026-12', '2026-09'});
    });
  });

  group('HybridWorkRepositoryImpl', () {
    test('angemeldet reicht die Frische des Speichers durch', () async {
      final cache = repo();
      final hybrid = HybridWorkRepositoryImpl(
        firebaseRepository: cache,
        localRepository: LocalWorkRepositoryImpl(prefs),
        userId: _uid,
      );
      await hybrid.getWorkEntriesForMonth(2026, 12);
      api.offline = true;
      await hybrid.getWorkEntriesForMonth(2026, 12);
      expect(hybrid.entriesFreshness, OvertimeFreshness.cached);
      expect(hybrid.entriesFetchedAt, DateTime(2026, 12, 14, 9, 30));
    });

    test('Gast: immer current, kein Offline-Speicher', () async {
      final hybrid = HybridWorkRepositoryImpl(
        firebaseRepository: repo(),
        localRepository: LocalWorkRepositoryImpl(prefs),
        userId: null,
      );
      await hybrid.getWorkEntriesForMonth(2026, 12);
      expect(hybrid.entriesFreshness, OvertimeFreshness.current);
      expect(
          prefs
              .getKeys()
              .where((k) => k.startsWith(CachingWorkRepository.keyPrefix)),
          isEmpty);
    });
  });
}

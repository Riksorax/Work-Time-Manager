import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/providers/clock_provider.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/providers/settings_sync_provider.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/data/datasources/remote/api_data_source.dart';
import 'package:flutter_work_time/data/repositories/settings_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/settings_sync_queue.dart';
import 'package:flutter_work_time/domain/entities/bundesland.dart';
import 'package:flutter_work_time/domain/repositories/settings_repository.dart';
import 'package:flutter_work_time/domain/utils/entry_day.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/reported_logs.dart';

// #597: Einstellungen gehen nicht verloren (Warteschlange mit Nachholen beim
// Neustart), zwei schnelle Änderungen überholen sich nicht (PATCH, nur
// unveränderte Felder werden entfernt), beim Start gewinnt eine ungesicherte
// lokale Änderung, vom Server abgelehnte Änderungen werden verworfen.
// Feste Uhr, kein Bezug auf das Ausführungsdatum oder die Zeitzone.

final _now = DateTime(2026, 3, 2, 23, 30);

class _Patch {
  _Patch(this.profileId, this.fields, this.effectiveDate);
  final String? profileId;
  final Map<String, dynamic> fields;
  final DateTime? effectiveDate;
}

/// Backend mit `settings/current` je Profil, Merge wie `PATCH`.
class _Server extends Fake implements ApiDataSource {
  final Map<String, Map<String, dynamic>> docs = {};
  final List<_Patch> patches = [];
  int gets = 0;
  Object? failPatch;

  /// Wie [failPatch], aber nur für den nächsten Aufruf.
  Object? failNextPatch;
  Object? failGet;
  Completer<void>? holdPatch;
  Completer<void>? holdGet;

  String _key(String? profileId) => profileId ?? 'default';

  @override
  Future<Map<String, dynamic>?> getSettings(String userId,
      {String? profileId}) async {
    gets++;
    final snapshot = Map<String, dynamic>.of(docs[_key(profileId)] ?? {});
    if (holdGet != null) await holdGet!.future;
    if (failGet != null) throw failGet!;
    return snapshot;
  }

  @override
  Future<Map<String, dynamic>?> patchSettings(
      String userId, Map<String, dynamic> fields,
      {String? profileId, DateTime? effectiveDate}) async {
    patches.add(_Patch(profileId,
        jsonDecode(jsonEncode(fields)) as Map<String, dynamic>, effectiveDate));
    if (holdPatch != null) await holdPatch!.future;
    final once = failNextPatch;
    failNextPatch = null;
    if (once != null) throw once;
    if (failPatch != null) throw failPatch!;
    final doc = docs.putIfAbsent(_key(profileId), () => {});
    doc.addAll(fields);
    return Map.of(doc);
  }
}

class _User extends Fake implements firebase.User {
  _User(this.uid);
  @override
  final String uid;
}

class _Auth extends Fake implements firebase.FirebaseAuth {
  _Auth(this.uid);
  final String? uid;
  @override
  firebase.User? get currentUser => uid == null ? null : _User(uid!);
}

class _Profile extends ActiveWorkProfileIdNotifier {
  _Profile(this.id);
  final String? id;
  @override
  String? build() => id;
}

void main() {
  final logs = <LogEvent>[];
  captureLogs(logs);

  late SharedPreferences prefs;
  late _Server server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    server = _Server();
  });

  /// Ein „App-Start“: neuer Container, gleicher Speicher, gleicher Server.
  ProviderContainer start({String? uid = 'u1', String? profileId}) {
    final c = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      firebaseAuthProvider.overrideWithValue(_Auth(uid)),
      activeWorkProfileIdProvider.overrideWith(() => _Profile(profileId)),
      apiDataSourceProvider.overrideWithValue(server),
      clockProvider.overrideWithValue(() => _now),
    ]);
    addTearDown(c.dispose);
    // autoDispose-Repository am Leben halten wie eine beobachtende Ansicht.
    c.listen(settingsRepositoryProvider, (_, __) {});
    return c;
  }

  SettingsRepository repoOf(ProviderContainer c) =>
      c.read(settingsRepositoryProvider);

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Map<String, Object?> pending(String uid, [String? profileId]) =>
      SettingsSyncQueue(prefs)
          .pending(SettingsSyncQueue.keyFor(uid, profileId));

  group('Fehlschlag und Nachholen', () {
    test(
        'Netzfehler: Änderung bleibt ausstehend und wird beim Neustart gesendet',
        () async {
      server.docs['default'] = {'weeklyTargetHours': 40.0};
      server.failPatch = transientNetworkErrors['SocketException'];
      final first = start();
      await settle();
      final repo = repoOf(first);
      await repo.setTargetWeeklyHours(30);
      await repo.whenSynced();

      expect(pending('u1'), {'weeklyTargetHours': 30.0});
      expect(server.docs['default']!['weeklyTargetHours'], 40.0);
      expect(reported(logs, '[SettingsRepository]'), isEmpty,
          reason: 'Netzfehler nur logger.i');
      first.dispose();

      // Neustart mit Netz: der Serverstand (40) überschreibt die lokale
      // Änderung nicht, sie wird nachgeholt.
      server.failPatch = null;
      server.patches.clear();
      final second = start();
      await settle();
      await repoOf(second).whenSynced();

      expect(repoOf(second).getTargetWeeklyHours(), 30);
      expect(server.patches, hasLength(1));
      expect(server.patches.single.fields, {'weeklyTargetHours': 30.0});
      expect(localDayKey(server.patches.single.effectiveDate!), '2026-03-02');
      expect(server.docs['default']!['weeklyTargetHours'], 30.0);
      expect(pending('u1'), isEmpty);
      expect(prefs.containsKey('pending_settings_u1'), isFalse);
    });

    test('Serverfehler (500): logger.e mit Status, Eintrag bleibt', () async {
      server.failPatch = const ApiException('patchSettings', 500);
      final c = start();
      await settle();
      final repo = repoOf(c);
      await repo.setWorkdays([1, 2, 3]);
      await repo.whenSynced();

      expect(pending('u1'), {
        'workdays': [1, 2, 3]
      });
      final r = reported(logs, '[SettingsRepository]').toList();
      expect(r, hasLength(1));
      expect(r.single.message.toString(), contains('ApiException(500)'));
      expect(r.single.message.toString(), isNot(contains('1, 2, 3')));
    });

    test('ohne Anmeldung (NotSignedInException) nur logger.i', () async {
      server.failPatch = const NotSignedInException('patchSettings');
      final c = start();
      await settle();
      await repoOf(c).setVacationDaysPerYear(20);
      await repoOf(c).whenSynced();
      expect(pending('u1'), {'vacationDaysPerYear': 20});
      expect(reported(logs, '[SettingsRepository]'), isEmpty);
    });

    test(
        'API wieder erreichbar (#580): ausstehende Änderung wird ohne '
        'Neustart gesendet', () async {
      server.failPatch = transientNetworkErrors['SocketException'];
      final c = start();
      await settle();
      await repoOf(c).setTargetWeeklyHours(32);
      await repoOf(c).whenSynced();
      expect(pending('u1'), {'weeklyTargetHours': 32.0});

      // Ein anderer API-Aufruf kommt nach dem Netzwerkfehler wieder durch.
      server.failPatch = null;
      server.patches.clear();
      final reachability = c.read(apiReachabilityProvider)
        ..reportError(transientNetworkErrors['SocketException']!);
      reachability.reportResponse();
      await settle();
      await repoOf(c).whenSynced();

      expect(server.patches, hasLength(1));
      expect(server.patches.single.fields, {'weeklyTargetHours': 32.0});
      expect(pending('u1'), isEmpty);
    });

    test('API wieder erreichbar ohne ausstehende Änderung: kein Aufruf',
        () async {
      final c = start();
      await settle();
      server.patches.clear();
      c.read(apiReachabilityProvider)
        ..reportError(transientNetworkErrors['SocketException']!)
        ..reportResponse();
      await settle();
      expect(server.patches, isEmpty);
    });

    test('whenSynced kehrt nach dem Zeitlimit zurück, wenn der Server hängt',
        () async {
      final c = start();
      await settle();
      server.holdPatch = Completer<void>();
      await repoOf(c).setTargetWeeklyHours(35);
      await repoOf(c).whenSynced(timeout: const Duration(milliseconds: 20));
      expect(pending('u1'), {'weeklyTargetHours': 35.0});
      server.holdPatch!.complete();
      await repoOf(c).whenSynced();
      expect(pending('u1'), isEmpty);
    });
  });

  group('Wettlauf', () {
    test('zwei Felder schnell nacheinander: beide landen beim Server',
        () async {
      server.docs['default'] = {
        'weeklyTargetHours': 40.0,
        'workdays': [1, 2, 3, 4, 5],
      };
      final c = start();
      await settle();
      final repo = repoOf(c);
      server.holdPatch = Completer<void>();

      await repo.setTargetWeeklyHours(32);
      await settle(); // erstes PATCH unterwegs
      await repo.setWorkdays([1, 2, 3, 4]);
      server.holdPatch!.complete();
      server.holdPatch = null;
      await repo.whenSynced();

      expect(server.patches.map((p) => p.fields).toList(), [
        {'weeklyTargetHours': 32.0},
        {
          'workdays': [1, 2, 3, 4]
        },
      ]);
      expect(server.docs['default'], {
        'weeklyTargetHours': 32.0,
        'workdays': [1, 2, 3, 4],
      });
      expect(pending('u1'), isEmpty);
    });

    test('gleiches Feld während des Sendens geändert: neuer Wert gewinnt',
        () async {
      final c = start();
      await settle();
      final repo = repoOf(c);
      server.holdPatch = Completer<void>();

      await repo.setTargetWeeklyHours(32);
      await settle();
      await repo.setTargetWeeklyHours(30);
      server.holdPatch!.complete();
      server.holdPatch = null;
      await repo.whenSynced();

      expect(server.patches.map((p) => p.fields['weeklyTargetHours']),
          [32.0, 30.0]);
      expect(server.docs['default']!['weeklyTargetHours'], 30.0);
      expect(pending('u1'), isEmpty);
    });

    test(
        'veralteter Serverstand vom Start überschreibt eine inzwischen '
        'gespeicherte Änderung nicht', () async {
      server.docs['default'] = {'weeklyTargetHours': 40.0};
      server.holdGet = Completer<void>();
      final c = start(); // GET hängt mit dem Stand 40
      await settle();
      final repo = repoOf(c);
      await repo.setTargetWeeklyHours(30);
      await repo.whenSynced(); // PATCH gespeichert, Warteschlange leer
      expect(pending('u1'), isEmpty);

      server.holdGet!.complete();
      await settle();
      expect(repo.getTargetWeeklyHours(), 30);
    });
  });

  group('Start', () {
    test('ohne ausstehende Änderung gilt der Serverstand', () async {
      await prefs.setDouble('target_weekly_hours_u1', 38);
      server.docs['default'] = {'weeklyTargetHours': 40.0};
      final c = start();
      await settle();
      expect(repoOf(c).getTargetWeeklyHours(), 40);
      expect(server.patches, isEmpty);
    });

    test('nur das ausstehende Feld gewinnt, die übrigen kommen vom Server',
        () async {
      await prefs.setDouble('target_weekly_hours_u1', 30);
      await prefs.setString(
          'pending_settings_u1', jsonEncode({'weeklyTargetHours': 30.0}));
      server.docs['default'] = {
        'weeklyTargetHours': 40.0,
        'vacationDaysPerYear': 25,
        'bundesland': 'bayern',
      };
      final c = start();
      await settle();
      await repoOf(c).whenSynced();

      final repo = repoOf(c);
      expect(repo.getTargetWeeklyHours(), 30);
      expect(repo.getVacationDaysPerYear(), 25);
      expect(repo.getBundesland(), Bundesland.bayern);
      expect(server.docs['default']!['weeklyTargetHours'], 30.0);
      expect(pending('u1'), isEmpty);
    });

    test('Start ohne Netz: lokale Änderung bleibt, kein logger.e', () async {
      await prefs.setString(
          'pending_settings_u1', jsonEncode({'vacationDaysPerYear': 12}));
      server.failGet = transientNetworkErrors['SocketException'];
      server.failPatch = transientNetworkErrors['SocketException'];
      final c = start();
      await settle();
      await repoOf(c).whenSynced();
      expect(pending('u1'), {'vacationDaysPerYear': 12});
      expect(reported(logs, '[SettingsRepository]'), isEmpty);
    });
  });

  group('Profile', () {
    test('Standard- und Zusatzprofil haben getrennte Warteschlangen', () async {
      server.failPatch = transientNetworkErrors['SocketException'];
      final def = start();
      await settle();
      await repoOf(def).setTargetWeeklyHours(30);
      await repoOf(def).whenSynced();
      def.dispose();

      final extra = start(profileId: 'p1');
      await settle();
      await repoOf(extra).setTargetWeeklyHours(20);
      await repoOf(extra).whenSynced();
      extra.dispose();

      expect(pending('u1'), {'weeklyTargetHours': 30.0});
      expect(pending('u1', 'p1'), {'weeklyTargetHours': 20.0});
      expect(prefs.containsKey('pending_settings_u1_p1'), isTrue);

      // Neustart im Zusatzprofil holt nur dessen Änderung nach.
      server.failPatch = null;
      server.patches.clear();
      final again = start(profileId: 'p1');
      await settle();
      await repoOf(again).whenSynced();
      expect(server.patches, hasLength(1));
      expect(server.patches.single.profileId, 'p1');
      expect(server.patches.single.fields, {'weeklyTargetHours': 20.0});
      expect(server.docs['p1']!['weeklyTargetHours'], 20.0);
      expect(server.docs['default'], isNull);
      expect(pending('u1', 'p1'), isEmpty);
      expect(pending('u1'), {'weeklyTargetHours': 30.0});
    });

    test('Profil "default" nutzt den Schlüssel ohne Suffix', () {
      expect(SettingsSyncQueue.keyFor('u1', 'default'), 'pending_settings_u1');
      expect(SettingsSyncQueue.keyFor('u1', null), 'pending_settings_u1');
      expect(SettingsSyncQueue.keyFor('u1', 'p1'), 'pending_settings_u1_p1');
    });
  });

  group('Vom Server abgelehnt (4xx)', () {
    test(
        'Feld mit field: nur dieses verwerfen, Serverwert übernehmen, Rest '
        'senden, nur logger.i', () async {
      server.docs['default'] = {'weeklyTargetHours': 40.0};
      final c = start();
      await settle();
      final tick = c.read(settingsSyncTickProvider);
      final revision = c.read(settingsRevisionProvider);
      final repo = repoOf(c);
      // Beide Felder in einem Patch: Senden anhalten, bis beide eingetragen
      // sind.
      server.holdPatch = Completer<void>();
      server.failNextPatch = const ApiException('patchSettings', 400,
          code: 'invalid_value', field: 'WeeklyTargetHours');
      await repo.setTargetWeeklyHours(200);
      await repo.setVacationDaysPerYear(28);
      server.holdPatch!.complete();
      server.holdPatch = null;
      await repo.whenSynced();

      expect(repo.getTargetWeeklyHours(), 40, reason: 'Serverwert');
      expect(server.docs['default']!['vacationDaysPerYear'], 28);
      expect(server.docs['default']!['weeklyTargetHours'], 40.0);
      expect(pending('u1'), isEmpty);
      expect(reported(logs, '[SettingsRepository]'), isEmpty);
      final info = logs
          .map((e) => e.message.toString())
          .where((m) => m.contains('abgelehnt'))
          .single;
      expect(info, contains('ApiException(400)'));
      expect(info, contains('invalid_value'));
      expect(info, isNot(contains('200')));
      expect(c.read(settingsSyncTickProvider), greaterThan(tick));
      expect(c.read(settingsRevisionProvider), greaterThan(revision));
    });

    test('ohne field: ganzer Patch verworfen, kein Endlos-Wiederholen',
        () async {
      server.docs['default'] = {'vacationDaysPerYear': 30};
      server.failPatch =
          const ApiException('patchSettings', 400, code: 'empty_patch');
      final c = start();
      await settle();
      final repo = repoOf(c);
      await repo.setVacationDaysPerYear(10);
      await repo.whenSynced();

      expect(server.patches, hasLength(1));
      expect(pending('u1'), isEmpty);
      expect(repo.getVacationDaysPerYear(), 30);
      expect(reported(logs, '[SettingsRepository]'), isEmpty);
    });

    test('401, 408 und 429 sind vorübergehend: Eintrag bleibt', () {
      for (final status in [401, 408, 429, 500, 503]) {
        expect(isRejectedSettingsStatus(status), isFalse, reason: '$status');
      }
      for (final status in [400, 403, 404, 409, 422]) {
        expect(isRejectedSettingsStatus(status), isTrue, reason: '$status');
      }
    });
  });

  group('Ereignis und Gast', () {
    test('erfolgreiches Speichern erhöht die Revision', () async {
      final c = start();
      await settle();
      final before = c.read(settingsRevisionProvider);
      await repoOf(c).setShowHomeOfficeOnDashboard(false);
      await repoOf(c).whenSynced();
      expect(c.read(settingsRevisionProvider), before + 1);
      expect(server.patches.single.effectiveDate, isNull,
          reason: 'Bezugstag nur bei Wochenstunden/Arbeitstagen');
    });

    test('Gast: nur lokal, keine Warteschlange, kein Serveraufruf', () async {
      final c = start(uid: null);
      await settle();
      final repo = repoOf(c);
      await repo.setTargetWeeklyHours(25);
      await repo.setWorkdays([1, 2]);
      await repo.whenSynced();
      expect(repo.getTargetWeeklyHours(), 25);
      expect(server.patches, isEmpty);
      expect(server.gets, 0);
      expect(prefs.getKeys().where((k) => k.startsWith('pending_settings_')),
          isEmpty);
    });
  });
}

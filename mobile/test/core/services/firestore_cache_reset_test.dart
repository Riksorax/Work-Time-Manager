import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/services/firestore_cache_reset.dart';
import 'package:flutter_work_time/data/repositories/local_user_data_repository_impl.dart';
import 'package:flutter_work_time/domain/repositories/auth_repository.dart';
import 'package:flutter_work_time/domain/usecases/delete_account.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/reported_logs.dart';

// #589: Nach dem Löschen des Kontos merkt die App vor, den lokalen
// Firestore-Cache beim nächsten Start zu leeren. Ohne Datum/Zeitzone.

class _Auth extends Fake implements AuthRepository {
  _Auth(this.signedIn);
  String? signedIn;
  Object? failWith;
  bool cancel = false;

  @override
  Future<void> deleteAccount() async {
    if (failWith != null) throw failWith!;
    if (cancel) return;
    signedIn = null;
  }
}

class _User extends Fake implements firebase.User {
  _User(this.uid);
  @override
  final String uid;
}

class _FirebaseAuth extends Fake implements firebase.FirebaseAuth {
  _FirebaseAuth(this.auth);
  final _Auth auth;
  @override
  firebase.User? get currentUser =>
      auth.signedIn == null ? null : _User(auth.signedIn!);
}

const _uid = 'uidAlice0000000000000000001';

void main() {
  late SharedPreferences prefs;
  final logs = <LogEvent>[];
  captureLogs(logs);

  setUp(() async {
    SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
    prefs = await SharedPreferences.getInstance();
  });

  group('FirestoreCacheReset.clearIfPending', () {
    test('Marker gesetzt: Cache geleert, Marker weg', () async {
      var calls = 0;
      final reset = FirestoreCacheReset(prefs, clearPersistence: () async {
        calls++;
      });
      await reset.markPending();
      expect(reset.isPending, isTrue);

      expect(await reset.clearIfPending(), isTrue);
      expect(calls, 1);
      expect(reset.isPending, isFalse);
      expect(prefs.containsKey(firestoreCacheClearPendingKey), isFalse);
      expect(prefs.getString('theme_mode'), 'dark');
    });

    test('Leeren scheitert: Marker bleibt, kein Abbruch, logger.w ohne Text',
        () async {
      final reset = FirestoreCacheReset(prefs,
          clearPersistence: () async =>
              throw StateError('failed-precondition geheim'));
      await reset.markPending();

      expect(await reset.clearIfPending(), isFalse);
      expect(reset.isPending, isTrue);
      final r = reported(logs, '[FirestoreCacheReset]');
      expect(r, hasLength(1));
      expect(r.single.level, Level.warning);
      expect(r.single.message.toString(), isNot(contains('geheim')));
      expect(r.single.error, isNull);
    });

    test('Leeren hängt: nach dem Zeitlimit weiter, Marker bleibt', () async {
      final never = Completer<void>();
      final reset = FirestoreCacheReset(prefs,
          clearPersistence: () => never.future,
          timeout: const Duration(milliseconds: 10));
      await reset.markPending();

      expect(await reset.clearIfPending(), isFalse);
      expect(reset.isPending, isTrue);
    });

    test('nächster Start nach einem Fehler versucht es erneut', () async {
      var fail = true;
      var calls = 0;
      final reset = FirestoreCacheReset(prefs, clearPersistence: () async {
        calls++;
        if (fail) throw StateError('x');
      });
      await reset.markPending();
      expect(await reset.clearIfPending(), isFalse);
      fail = false;
      expect(await reset.clearIfPending(), isTrue);
      expect(calls, 2);
      expect(reset.isPending, isFalse);
    });

    test('kein Marker: nichts passiert', () async {
      var calls = 0;
      final reset = FirestoreCacheReset(prefs, clearPersistence: () async {
        calls++;
      });
      final before = {for (final k in prefs.getKeys()) k: prefs.get(k)};

      expect(await reset.clearIfPending(), isFalse);
      expect(calls, 0);
      expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, before);
    });

    test('Marker ist geräteweit, nicht nutzerbezogen', () {
      expect(firestoreCacheClearPendingKey, isNot(contains(_uid)));
      expect(
          LocalUserDataRepositoryImpl.userScopedKeyPrefixes
              .any(firestoreCacheClearPendingKey.startsWith),
          isFalse);
    });
  });

  group('DeleteAccount setzt den Marker', () {
    DeleteAccount useCase(_Auth auth, FirestoreCacheReset reset) =>
        DeleteAccount(auth,
            localUserData: LocalUserDataRepositoryImpl(prefs),
            currentUserId: () => auth.signedIn,
            markFirestoreCacheForClearing: reset.markPending);

    FirestoreCacheReset newReset() =>
        FirestoreCacheReset(prefs, clearPersistence: () async {});

    test('erfolgreich gelöscht: Marker gesetzt', () async {
      final reset = newReset();
      await useCase(_Auth(_uid), reset)();
      expect(reset.isPending, isTrue);
    });

    test('Löschen scheitert: kein Marker', () async {
      final reset = newReset();
      final auth = _Auth(_uid)..failWith = Exception('requires-recent-login');
      await expectLater(useCase(auth, reset)(), throwsException);
      expect(reset.isPending, isFalse);
    });

    test('erneute Anmeldung abgebrochen: kein Marker', () async {
      final reset = newReset();
      await useCase(_Auth(_uid)..cancel = true, reset)();
      expect(reset.isPending, isFalse);
    });

    test('niemand angemeldet: kein Marker', () async {
      final reset = newReset();
      await useCase(_Auth(null), reset)();
      expect(reset.isPending, isFalse);
    });

    test('Marker nicht setzbar: kein Fehler, lokale Daten trotzdem weg',
        () async {
      await prefs.setString('active_work_profile_$_uid', 'p1');
      final auth = _Auth(_uid);
      await DeleteAccount(auth,
          localUserData: LocalUserDataRepositoryImpl(prefs),
          currentUserId: () => auth.signedIn,
          markFirestoreCacheForClearing: () async =>
              throw StateError('geheim'))();
      expect(prefs.containsKey('active_work_profile_$_uid'), isFalse);
      final r = reported(logs, '[DeleteAccount]');
      expect(r, hasLength(1));
      expect(r.single.message.toString(), isNot(contains('geheim')));
    });

    test('über den Provider: Marker nach dem Löschen gesetzt', () async {
      final auth = _Auth(_uid);
      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authRepositoryProvider.overrideWithValue(auth),
        firebaseAuthProvider.overrideWithValue(_FirebaseAuth(auth)),
      ]);
      addTearDown(container.dispose);

      await container.read(deleteAccountUseCaseProvider)();
      expect(prefs.getBool(firestoreCacheClearPendingKey), isTrue);
    });
  });
}

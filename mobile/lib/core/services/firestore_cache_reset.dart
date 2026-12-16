import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/api_errors.dart';
import '../utils/logger.dart';

/// Geräteweiter Marker „Firestore-Cache beim nächsten Start leeren“ (#589).
/// Bewusst ohne UID: Er gilt für das Gerät, nicht für einen Nutzer, und steht
/// deshalb nicht in `LocalUserDataRepositoryImpl.userScopedKeyPrefixes`.
const firestoreCacheClearPendingKey = 'firestore_cache_clear_pending';

/// Wie lange der Start höchstens auf `clearPersistence()` wartet.
const firestoreCacheClearTimeout = Duration(seconds: 3);

/// Leert den lokalen Firestore-Offline-Cache nach dem Löschen des Kontos
/// (#589).
///
/// `FirebaseFirestore.clearPersistence()` geht nur, solange keine
/// Firestore-Instanz aktiv ist. Deshalb setzt [markPending] nach dem
/// erfolgreichen Löschen nur einen Marker; [clearIfPending] leert den Cache
/// beim nächsten App-Start direkt nach `Firebase.initializeApp`, vor der
/// ersten Firestore-Nutzung. Kein `terminate()` zur Laufzeit.
class FirestoreCacheReset {
  FirestoreCacheReset(
    this._prefs, {
    Future<void> Function()? clearPersistence,
    Duration timeout = firestoreCacheClearTimeout,
  })  : _clearPersistence = clearPersistence ?? _clearFirestore,
        _timeout = timeout;

  final SharedPreferences _prefs;
  final Future<void> Function() _clearPersistence;
  final Duration _timeout;

  static Future<void> _clearFirestore() =>
      FirebaseFirestore.instance.clearPersistence();

  /// Ob beim nächsten Start geleert werden soll.
  bool get isPending => _prefs.getBool(firestoreCacheClearPendingKey) ?? false;

  /// Merkt vor, den Cache beim nächsten Start zu leeren.
  Future<void> markPending() =>
      _prefs.setBool(firestoreCacheClearPendingKey, true);

  /// Leert den Cache, wenn der Marker gesetzt ist, und entfernt danach den
  /// Marker. Wirft nie: Ein Fehler (oder Zeitüberschreitung) wird nur
  /// geloggt, der Marker bleibt für den nächsten Start stehen.
  ///
  /// Liefert `true`, wenn der Cache geleert wurde.
  Future<bool> clearIfPending() async {
    if (!isPending) return false;
    try {
      await _clearPersistence().timeout(_timeout);
      await _prefs.remove(firestoreCacheClearPendingKey);
      return true;
    } catch (e) {
      logger.w('[FirestoreCacheReset] Cache nicht geleert (${errorLabel(e)}), '
          'neuer Versuch beim nächsten Start');
      return false;
    }
  }
}

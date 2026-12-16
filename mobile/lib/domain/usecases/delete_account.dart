import '../../core/utils/api_errors.dart';
import '../../core/utils/logger.dart';
import '../repositories/auth_repository.dart';
import '../repositories/local_user_data_repository.dart';

/// Use Case für das Löschen eines Accounts.
///
/// Nach dem **erfolgreichen** Löschen entfernt er die lokalen Daten des
/// Nutzers ([LocalUserDataRepository], #581). Scheitert das Löschen (Fehler)
/// oder bricht der Nutzer die erneute Anmeldung ab (der Nutzer ist danach
/// noch angemeldet), bleibt lokal alles stehen.
///
/// Ebenfalls nur nach dem erfolgreichen Löschen merkt
/// [markFirestoreCacheForClearing] vor, den lokalen Firestore-Cache beim
/// nächsten App-Start zu leeren (#589, `FirestoreCacheReset`).
class DeleteAccount {
  final AuthRepository _repository;
  final LocalUserDataRepository? _localUserData;
  final String? Function() _currentUserId;
  final Future<void> Function()? _markFirestoreCacheForClearing;

  DeleteAccount(
    this._repository, {
    LocalUserDataRepository? localUserData,
    String? Function()? currentUserId,
    Future<void> Function()? markFirestoreCacheForClearing,
  })  : _localUserData = localUserData,
        _currentUserId = currentUserId ?? _none,
        _markFirestoreCacheForClearing = markFirestoreCacheForClearing;

  static String? _none() => null;

  /// Führt die Account-Löschung durch.
  Future<void> call() async {
    final userId = _currentUserId();
    await _repository.deleteAccount();

    if (userId == null) return;
    // Noch derselbe Nutzer angemeldet: nicht gelöscht (z. B. erneute
    // Anmeldung abgebrochen) - lokale Daten bleiben.
    if (_currentUserId() == userId) return;

    final markCache = _markFirestoreCacheForClearing;
    if (markCache != null) {
      try {
        await markCache();
      } catch (e, stackTrace) {
        logger.e(
            '[DeleteAccount] Firestore-Cache nicht vorgemerkt '
            '(${errorLabel(e)})',
            stackTrace: stackTrace);
      }
    }

    final localUserData = _localUserData;
    if (localUserData == null) return;
    try {
      await localUserData.removeUserData(userId);
    } catch (e, stackTrace) {
      // Das Konto ist gelöscht; ein Fehler beim Aufräumen ist kein
      // Löschfehler für den Nutzer.
      logger.e('[DeleteAccount] Lokale Daten nicht entfernt (${errorLabel(e)})',
          stackTrace: stackTrace);
    }
  }
}

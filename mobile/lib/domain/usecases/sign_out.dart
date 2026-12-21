import '../../core/utils/api_errors.dart';
import '../../core/utils/logger.dart';
import '../repositories/auth_repository.dart';
import '../repositories/local_user_data_repository.dart';

/// Use Case für den Sign-Out Prozess.
///
/// Nach dem **erfolgreichen** Abmelden entfernt er den Offline-Speicher der
/// Arbeitseinträge des Nutzers (#580, Frage F6: Einträge sind persönlich,
/// ohne Netz ist ohnehin keine erneute Anmeldung möglich). Der gemerkte
/// Gleitzeit-Saldo und die übrigen lokalen Werte bleiben (#573).
class SignOut {
  final AuthRepository _repository;
  final LocalUserDataRepository? _localUserData;
  final String? Function() _currentUserId;

  SignOut(
    this._repository, {
    LocalUserDataRepository? localUserData,
    String? Function()? currentUserId,
  })  : _localUserData = localUserData,
        _currentUserId = currentUserId ?? _none;

  static String? _none() => null;

  /// Führt den Logout durch.
  Future<void> call() async {
    final userId = _currentUserId();
    await _repository.signOut();

    final localUserData = _localUserData;
    if (userId == null || localUserData == null) return;
    // Noch derselbe Nutzer angemeldet: nicht abgemeldet, Speicher bleibt.
    if (_currentUserId() == userId) return;
    try {
      await localUserData.removeOfflineWorkEntries(userId);
    } catch (e, stackTrace) {
      // Abgemeldet ist der Nutzer trotzdem; das Aufräumen ist kein Fehler
      // für ihn.
      logger.e('[SignOut] Offline-Speicher nicht entfernt (${errorLabel(e)})',
          stackTrace: stackTrace);
    }
  }
}

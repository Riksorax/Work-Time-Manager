import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter/foundation.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/revenuecat_state.dart';
import '../../core/utils/startup_timer.dart';
import '../../domain/entities/user_entity.dart';
import '../../domain/repositories/auth_repository.dart';
import '../datasources/remote/firestore_datasource.dart';

/// Die konkrete Implementierung des AuthRepository-Vertrags.
class AuthRepositoryImpl implements AuthRepository {
  final FirestoreDataSource _dataSource;

  // Die Abhängigkeit (DataSource) wird über den Konstruktor injiziert.
  AuthRepositoryImpl(this._dataSource);

  /// Implementiert den Stream, der auf An- und Abmeldeereignisse lauscht.
  static bool get _isRcInitialized => !kIsWeb && revenueCatConfigured;

  @override
  Stream<UserEntity?> get authStateChanges {
    return _dataSource.authStateChanges.asyncMap((firebaseUser) async {
      // RevenueCat Synchronisation (nur Mobile, nur wenn RC initialisiert)
      if (_isRcInitialized) {
        if (firebaseUser != null) {
          try {
            // Startzeit-Messung (#596): der Auth-Wert wartet auf diesen
            // Aufruf, das Dashboard damit auch.
            await StartupTimer.instance
                .measure('rc_login', () => Purchases.logIn(firebaseUser.uid));
          } catch (e) {
            // Erwarteter Fehlerfall (kein gültiger Key oder Netzwerkproblem) –
            // bewusst nicht als Fehler geloggt (siehe #207), nur zur
            // Nachvollziehbarkeit auf Debug-Level festgehalten.
            logger.d('[Auth] RevenueCat logIn übersprungen: $e');
          }
        } else {
          try {
            await StartupTimer.instance
                .measure('rc_logout', () => Purchases.logOut());
          } catch (e) {
            // Wird geworfen wenn der RC-User anonym ist – erwartet, siehe oben.
            logger.d('[Auth] RevenueCat logOut übersprungen: $e');
          }
        }
      }

      return firebaseUser != null
          ? _mapFirebaseUserToEntity(firebaseUser)
          : null;
    });
  }

  /// Startet den Anmeldevorgang, indem die entsprechende Methode der Datenquelle aufgerufen wird.
  @override
  Future<void> signInWithGoogle() async {
    await _dataSource.signInWithGoogle();
  }

  /// Meldet den Benutzer ab, indem die entsprechende Methode der Datenquelle aufgerufen wird.
  @override
  Future<void> signOut() async {
    await _dataSource.signOut();
  }

  /// Löscht den Account des Benutzers, indem die entsprechende Methode der Datenquelle aufgerufen wird.
  @override
  Future<void> deleteAccount() async {
    await _dataSource.deleteAccount();
  }

  @override
  Future<bool> reauthenticate() => _dataSource.reauthenticate();

  /// Eine private Hilfsmethode, um das Mapping an einer zentralen Stelle zu halten.
  UserEntity _mapFirebaseUserToEntity(firebase.User firebaseUser) {
    return UserEntity(
      id: firebaseUser.uid,
      email: firebaseUser.email,
      displayName: firebaseUser.displayName,
    );
  }
}

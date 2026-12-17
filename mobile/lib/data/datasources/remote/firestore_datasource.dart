import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';
import 'package:flutter_work_time/core/config/google_sign_in_config.dart';
import 'package:flutter_work_time/core/utils/logger.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/core/utils/sign_in_errors.dart';

import '../../models/work_entry_model.dart';
import 'package:flutter_work_time/core/utils/time_precision.dart';
import 'package:flutter_work_time/domain/entities/weekly_reflection_entity.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/overtime_correction_result.dart';

abstract class FirestoreDataSource {
  Stream<firebase.User?> get authStateChanges;
  Future<void> signInWithGoogle();
  Future<void> signOut();
  Future<void> deleteAccount();

  /// Re-Authentifizierung des aktuellen Users (siehe #288). `false` bei
  /// Abbruch, Fehler, anderem Konto oder fehlendem Google-Login.
  Future<bool> reauthenticate();

  // Work Entries (optionales profileId siehe #138 - null/'default' = bestehender,
  // nicht migrierter Pfad; jedes andere Profil lebt in einer Subcollection)
  Future<WorkEntryModel?> getWorkEntry(String userId, DateTime date,
      {String? profileId});
  Future<void> saveWorkEntry(String userId, WorkEntryModel model,
      {String? profileId});
  Future<List<WorkEntryModel>> getWorkEntriesForMonth(
      String userId, int year, int month,
      {String? profileId});
  Future<void> deleteWorkEntry(String userId, String entryId,
      {String? profileId});

  // Overtime
  Future<Duration> getOvertime(String userId, {String? profileId});
  Future<void> saveOvertime(String userId, Duration overtime,
      {String? profileId, bool keepLastUpdated = false});
  Future<DateTime?> getLastOvertimeUpdate(String userId, {String? profileId});
  Future<void> saveLastOvertimeUpdate(String userId, DateTime date,
      {String? profileId});

  /// Saldo mit Modus zum lokalen Kalendertag [date] (#536). Über die API
  /// (`ApiDataSource`) der einzige Weg, der ein Profil umstellt; [timeZone]
  /// ist die IANA-Zone des Geräts.
  Future<OvertimeBalance> getOvertimeBalance(
      String userId, DateTime date, String timeZone,
      {String? profileId});

  /// Korrekturbuchungen des Saldos (#536, M4). Nur über die API
  /// (`ApiDataSource`); direkt aus Firestore gibt es keinen Ledger-Weg.
  Future<List<OvertimeCorrection>> getOvertimeCorrections(String userId,
      {String? profileId});

  /// „Saldo anpassen“ als Korrekturbuchung zum lokalen Kalendertag [date]
  /// (#536, M4); nur über die API.
  Future<OvertimeCorrectionResult> addOvertimeCorrection(String userId,
      {required DateTime date,
      required Duration targetBalance,
      String? note,
      String? profileId});

  /// Löscht eine Korrekturbuchung (#536, M4); nur über die API.
  Future<void> deleteOvertimeCorrection(String userId, String id,
      {String? profileId});

  // User Profile
  Future<void> setUserProfile(String userId, Map<String, dynamic> data);

  // Settings (plattformübergreifend: weeklyTargetHours, workdays)
  Future<Map<String, dynamic>?> getSettings(String userId, {String? profileId});
  Future<void> saveSettings(String userId, Map<String, dynamic> settings,
      {String? profileId});

  /// Teil-Update (#597): schreibt nur [fields], ohne vorher zu lesen.
  /// [effectiveDate] ist der lokale Kalendertag der Änderung (Bezugstag für
  /// die Soll-Historie im Backend). Liefert die Einstellungen nach dem Merge,
  /// wenn die Quelle sie kennt, sonst `null`.
  Future<Map<String, dynamic>?> patchSettings(
      String userId, Map<String, dynamic> fields,
      {String? profileId, DateTime? effectiveDate});

  // Weekly Reflection (siehe #137)
  Future<WeeklyReflectionEntity?> getWeeklyReflection(
      String userId, int year, int week);
  Future<void> saveWeeklyReflection(
      String userId, WeeklyReflectionEntity reflection);

  // Arbeitszeit-Profile (siehe #138)
  Future<List<Map<String, dynamic>>> getWorkProfiles(String userId);
  Future<String> addWorkProfile(String userId, String name);
  Future<void> deleteWorkProfile(String userId, String profileId);
}

class FirestoreDataSourceImpl implements FirestoreDataSource {
  final firebase.FirebaseAuth _firebaseAuth;
  final FirebaseFirestore _firestore;
  final GoogleSignIn _googleSignIn;

  FirestoreDataSourceImpl(
      this._firebaseAuth, this._firestore, this._googleSignIn);

  bool _googleInitialized = false;

  /// google_sign_in darf nur einmal initialisiert werden.
  Future<void> _ensureGoogleInitialized() async {
    if (_googleInitialized) return;
    await _googleSignIn.initialize(
        serverClientId: GoogleSignInConfig.serverClientId);
    _googleInitialized = true;
  }

  @override
  Stream<firebase.User?> get authStateChanges =>
      _firebaseAuth.authStateChanges();

  @override
  Future<void> signInWithGoogle() async {
    try {
      if (kIsWeb) {
        // Auf Web: Verwende Firebase signInWithPopup direkt
        // Dies ist die empfohlene Methode für Web und benötigt kein google_sign_in Package
        await _firebaseAuth.signInWithPopup(firebase.GoogleAuthProvider());
      } else {
        // Auf Mobile: Verwende google_sign_in mit authenticate()
        // WICHTIG: initialize() muss vor authenticate() aufgerufen werden (seit google_sign_in 7.0)
        // und benötigt auf Android zwingend die serverClientId, sonst wirft
        // authenticate() eine clientConfigurationError-Exception.
        await _ensureGoogleInitialized();

        final GoogleSignInAccount? googleUser =
            await _googleSignIn.authenticate(
          scopeHint: ['email', 'profile'],
        );

        if (googleUser == null) {
          logger.w("Google Sign-In wurde abgebrochen");
          return;
        }

        final GoogleSignInAuthentication googleAuth =
            await googleUser.authentication;
        final firebase.AuthCredential credential =
            firebase.GoogleAuthProvider.credential(
          idToken: googleAuth.idToken,
        );

        await _firebaseAuth.signInWithCredential(credential);
      }
    } catch (e) {
      // Abbruch durch den Nutzer und Netzwerkfehler sind kein App-Fehler;
      // geloggt wird nur Typ bzw. Code, nie der Ausnahmetext (#582).
      final label = switch (e) {
        GoogleSignInException(:final code) => 'GoogleSignIn(${code.name})',
        firebase.FirebaseAuthException(:final code) => 'FirebaseAuth($code)',
        _ => errorLabel(e),
      };
      if (isSignInCanceled(e) || isSignInNetworkError(e)) {
        logger.i('Google Sign-In nicht abgeschlossen: $label');
      } else {
        logger.e('Fehler beim Google Sign-In: $label');
      }
      rethrow;
    }
  }

  @override
  Future<void> signOut() async {
    await _firebaseAuth.signOut();
    if (!kIsWeb) {
      await _googleSignIn.signOut();
    }
  }

  @override
  Future<void> deleteAccount() async {
    final user = _firebaseAuth.currentUser;
    if (user == null) return;
    try {
      await user.delete();
    } on firebase.FirebaseAuthException catch (e) {
      if (e.code == 'requires-recent-login') {
        // Re-Auth - plattformspezifisch
        if (kIsWeb) {
          // Auf Web: Verwende Firebase signInWithPopup für Re-Auth
          final userCredential = await _firebaseAuth
              .signInWithPopup(firebase.GoogleAuthProvider());
          await userCredential.user?.delete();
        } else {
          // Auf Mobile: authenticate()
          await _ensureGoogleInitialized();

          final GoogleSignInAccount googleUser;
          try {
            googleUser = await _googleSignIn.authenticate(
              scopeHint: ['email', 'profile'],
            );
          } on GoogleSignInException catch (e) {
            // Ein Fehler innerhalb eines catch-Blocks wird von den Geschwister-
            // catch-Klauseln unten nicht gefangen, daher hier behandeln (#338).
            if (e.code == GoogleSignInExceptionCode.canceled) {
              logger.w("Re-Authentifizierung wurde abgebrochen");
              return;
            }
            rethrow;
          }
          final GoogleSignInAuthentication googleAuth =
              await googleUser.authentication;
          final firebase.AuthCredential credential =
              firebase.GoogleAuthProvider.credential(
            idToken: googleAuth.idToken,
          );

          await user.reauthenticateWithCredential(credential);
          await user.delete();
        }
      } else {
        logger.e("Fehler beim Löschen des Accounts: $e");
        rethrow;
      }
    } on GoogleSignInException catch (e) {
      logger.e(
          "Google Sign-In Exception beim Löschen: code=${e.code.name}, description=${e.description}");
      rethrow;
    } catch (e) {
      logger.e("Unerwarteter Fehler beim Löschen des Accounts: $e");
      rethrow;
    }

    // Die Firestore-Daten räumt der Server ab (Cloud Function
    // `onUserDeleted`, #511). Hier ist das nicht möglich: Nach `user.delete()`
    // ist niemand mehr angemeldet, die Security Rules lehnen jeden Zugriff mit
    // `permission-denied` ab.
    try {
      await _googleSignIn.signOut();
    } catch (e) {
      // Der Account ist bereits gelöscht, ein Fehler hier ändert daran nichts.
      logger.i("Google-Abmeldung nach Account-Löschung fehlgeschlagen: "
          "${e.runtimeType}");
    }
  }

  @override
  Future<bool> reauthenticate() async {
    final user = _firebaseAuth.currentUser;
    if (user == null) return false;
    final usesGoogle =
        user.providerData.any((info) => info.providerId == 'google.com');
    if (!usesGoogle) return false;
    try {
      if (kIsWeb) {
        final result =
            await user.reauthenticateWithPopup(firebase.GoogleAuthProvider());
        return result.user?.uid == user.uid;
      }
      await _ensureGoogleInitialized();
      final googleUser = await _googleSignIn.authenticate(
        scopeHint: ['email', 'profile'],
      );
      final googleAuth = googleUser.authentication;
      final credential = firebase.GoogleAuthProvider.credential(
        idToken: googleAuth.idToken,
      );
      final result = await user.reauthenticateWithCredential(credential);
      return result.user?.uid == user.uid;
    } on GoogleSignInException catch (e) {
      if (e.code != GoogleSignInExceptionCode.canceled) {
        logger.e("Re-Auth: Google Sign-In Exception: code=${e.code.name}");
      }
      return false;
    } on firebase.FirebaseAuthException catch (e) {
      logger.w("Re-Auth fehlgeschlagen: code=${e.code}");
      return false;
    } catch (e) {
      logger.e("Re-Auth: unerwarteter Fehler: $e");
      return false;
    }
  }

  String _getMonthDocId(DateTime date) {
    return DateFormat('yyyy-MM').format(date);
  }

  /// Basis-Dokumentpfad für profil-gebundene Daten (siehe #138): `null`/
  /// `'default'` verweist auf den bestehenden, nicht migrierten Pfad
  /// `users/{uid}/{collection}/{docId}`; jedes andere Profil liegt unter
  /// `users/{uid}/profiles/{profileId}/{collection}/{docId}`.
  DocumentReference<Map<String, dynamic>> _profileScopedDoc(
      String userId, String collection, String docId,
      {String? profileId}) {
    final userDoc = _firestore.collection('users').doc(userId);
    if (profileId == null || profileId == 'default') {
      return userDoc.collection(collection).doc(docId);
    }
    return userDoc
        .collection('profiles')
        .doc(profileId)
        .collection(collection)
        .doc(docId);
  }

  DocumentReference<Map<String, dynamic>> _getMonthDocRef(
      String userId, DateTime date,
      {String? profileId}) {
    return _profileScopedDoc(userId, 'work_entries', _getMonthDocId(date),
        profileId: profileId);
  }

  @override
  Future<WorkEntryModel?> getWorkEntry(String userId, DateTime date,
      {String? profileId}) async {
    logger.i(
        '[Firestore] Lade WorkEntry für User: $userId, Datum: $date, Profil: $profileId');
    final docRef = _getMonthDocRef(userId, date, profileId: profileId);
    final snapshot = await docRef.get();
    final dayKey = date.day.toString();

    if (snapshot.exists && snapshot.data() != null) {
      final monthData = snapshot.data()!;
      final dayData = monthData['days']?[dayKey];

      if (dayData != null) {
        // Tag aus dem Key (`dayKey`), nicht aus dem gespeicherten date (#418).
        return WorkEntryModel.fromDayMap(dayData, date);
      }
    }
    return null;
  }

  @override
  Future<void> saveWorkEntry(String userId, WorkEntryModel model,
      {String? profileId}) async {
    logger.i(
        '[Firestore] Speichere WorkEntry für User: $userId, Datum: ${model.date}, Profil: $profileId');
    final docRef = _getMonthDocRef(userId, model.date, profileId: profileId);
    final dayKey = model.date.day.toString();
    final data = {
      'days': {dayKey: model.toMap()}
    };

    try {
      await docRef.set(data, SetOptions(merge: true));
    } catch (e) {
      logger.e('[Firestore] FEHLER beim Speichern: $e');
      rethrow;
    }
  }

  @override
  Future<List<WorkEntryModel>> getWorkEntriesForMonth(
      String userId, int year, int month,
      {String? profileId}) async {
    final date = DateTime(year, month);
    final docRef = _getMonthDocRef(userId, date, profileId: profileId);
    final snapshot = await docRef.get();
    if (snapshot.exists && snapshot.data() != null) {
      final monthData = snapshot.data()!;
      final daysMap = monthData['days'] as Map<String, dynamic>? ?? {};
      return daysMap.entries
          .map((entry) {
            try {
              final dayData = entry.value as Map<String, dynamic>;
              final entryDate = DateTime(year, month, int.parse(entry.key));
              return WorkEntryModel.fromDayMap(dayData, entryDate);
            } catch (e) {
              logger.w(
                  '[Firestore] Fehler beim Parsen eines Eintrags (Tag ${entry.key}): $e');
              return null;
            }
          })
          .where((element) => element != null)
          .cast<WorkEntryModel>()
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));
    }
    return [];
  }

  @override
  Future<void> deleteWorkEntry(String userId, String entryId,
      {String? profileId}) async {
    final date = WorkEntryModel.parseId(entryId);
    final docRef = _getMonthDocRef(userId, date, profileId: profileId);
    final dayKey = date.day.toString();
    await docRef.update({'days.$dayKey': FieldValue.delete()});
  }

  // ============================================================================
  // OVERTIME METHODS
  // ============================================================================

  DocumentReference<Map<String, dynamic>> _getOvertimeDocRef(String userId,
      {String? profileId}) {
    return _profileScopedDoc(userId, 'overtime', 'balance',
        profileId: profileId);
  }

  @override
  Future<Duration> getOvertime(String userId, {String? profileId}) async {
    logger.i('[Firestore] Lade Overtime für User: $userId, Profil: $profileId');
    final docRef = _getOvertimeDocRef(userId, profileId: profileId);
    final snapshot = await docRef.get();

    if (snapshot.exists && snapshot.data() != null) {
      final data = snapshot.data()!;
      final minutes = data['minutes'] as int? ?? 0;
      logger.i('[Firestore] Overtime geladen: $minutes Minuten');
      return Duration(minutes: minutes);
    }

    logger.i('[Firestore] Keine Overtime-Daten gefunden, gebe 0 zurück');
    return Duration.zero;
  }

  @override
  Future<void> saveOvertime(String userId, Duration overtime,
      {String? profileId, bool keepLastUpdated = false}) async {
    // keepLastUpdated wird ignoriert: Dieser direkte Firestore-Write setzt
    // `lastUpdated` nie (nur saveLastOvertimeUpdate); für Overtime ist diese
    // Implementierung im Provider-Graph nicht verdrahtet (#406).
    logger.i(
        '[Firestore] Speichere Overtime für User: $userId, Wert: ${toStoredMinutes(overtime)} Minuten');
    final docRef = _getOvertimeDocRef(userId, profileId: profileId);

    await docRef.set({
      'minutes': toStoredMinutes(overtime),
    }, SetOptions(merge: true));
  }

  @override
  Future<DateTime?> getLastOvertimeUpdate(String userId,
      {String? profileId}) async {
    final docRef = _getOvertimeDocRef(userId, profileId: profileId);
    final snapshot = await docRef.get();

    if (snapshot.exists && snapshot.data() != null) {
      final data = snapshot.data()!;
      final timestamp = data['lastUpdated'] as Timestamp?;
      return timestamp?.toDate();
    }

    return null;
  }

  @override
  Future<void> saveLastOvertimeUpdate(String userId, DateTime date,
      {String? profileId}) async {
    logger.i('[Firestore] Speichere Overtime-Update-Datum für User: $userId');
    final docRef = _getOvertimeDocRef(userId, profileId: profileId);

    await docRef.set({
      'lastUpdated': Timestamp.fromDate(date),
    }, SetOptions(merge: true));
  }

  /// Direkt aus Firestore gibt es nur den alten Saldo (`overtime/balance`,
  /// Modus `legacy`): die Rechnung und die Umstellung liegen im Backend
  /// (#536). Im Provider-Graph nicht für den Saldo verdrahtet.
  @override
  Future<OvertimeBalance> getOvertimeBalance(
      String userId, DateTime date, String timeZone,
      {String? profileId}) async {
    final overtime = await getOvertime(userId, profileId: profileId);
    final lastUpdated =
        await getLastOvertimeUpdate(userId, profileId: profileId);
    return OvertimeBalance.legacy(
        date: date, balance: overtime, lastUpdated: lastUpdated);
  }

  /// Korrekturen gibt es nur im Modus ledger, und den kennt nur das
  /// Backend (#536). Im Provider-Graph nicht für den Saldo verdrahtet.
  @override
  Future<List<OvertimeCorrection>> getOvertimeCorrections(String userId,
          {String? profileId}) =>
      throw UnsupportedError('Korrekturen nur über die Backend-API');

  @override
  Future<OvertimeCorrectionResult> addOvertimeCorrection(String userId,
          {required DateTime date,
          required Duration targetBalance,
          String? note,
          String? profileId}) =>
      throw UnsupportedError('Korrekturen nur über die Backend-API');

  @override
  Future<void> deleteOvertimeCorrection(String userId, String id,
          {String? profileId}) =>
      throw UnsupportedError('Korrekturen nur über die Backend-API');

  @override
  Future<void> setUserProfile(String userId, Map<String, dynamic> data) async {
    logger.i('[Firestore] Aktualisiere User-Profil für $userId: $data');
    await _firestore
        .collection('users')
        .doc(userId)
        .set(data, SetOptions(merge: true));
  }

  @override
  Future<Map<String, dynamic>?> getSettings(String userId,
      {String? profileId}) async {
    final snap = await _profileScopedDoc(userId, 'settings', 'current',
            profileId: profileId)
        .get();
    return snap.exists ? snap.data() : null;
  }

  @override
  Future<void> saveSettings(String userId, Map<String, dynamic> settings,
      {String? profileId}) async {
    await _profileScopedDoc(userId, 'settings', 'current', profileId: profileId)
        .set(settings, SetOptions(merge: true));
  }

  @override
  Future<Map<String, dynamic>?> patchSettings(
      String userId, Map<String, dynamic> fields,
      {String? profileId, DateTime? effectiveDate}) async {
    // `set(merge)` schreibt ohnehin nur die übergebenen Felder; der Bezugstag
    // ist nur für das Backend (Soll-Historie) gedacht.
    await saveSettings(userId, fields, profileId: profileId);
    return null;
  }

  // ============================================================================
  // WEEKLY REFLECTION METHODS (siehe #137)
  // ============================================================================

  DocumentReference<Map<String, dynamic>> _getWeeklyReflectionDocRef(
      String userId, String docId) {
    return _firestore
        .collection('users')
        .doc(userId)
        .collection('weekly_reflections')
        .doc(docId);
  }

  @override
  Future<WeeklyReflectionEntity?> getWeeklyReflection(
      String userId, int year, int week) async {
    final empty = WeeklyReflectionEntity(year: year, week: week);
    final snapshot = await _getWeeklyReflectionDocRef(userId, empty.id).get();

    if (!snapshot.exists || snapshot.data() == null) return null;

    final data = snapshot.data()!;
    return WeeklyReflectionEntity(
      year: year,
      week: week,
      whatWentWell: data['whatWentWell'] as String? ?? '',
      whatWasHard: data['whatWasHard'] as String? ?? '',
      updatedAt: (data['updatedAt'] as Timestamp?)?.toDate(),
    );
  }

  @override
  Future<void> saveWeeklyReflection(
      String userId, WeeklyReflectionEntity reflection) async {
    logger.i(
        '[Firestore] Speichere Wochen-Reflexion ${reflection.id} für User: $userId');
    await _getWeeklyReflectionDocRef(userId, reflection.id).set({
      'whatWentWell': reflection.whatWentWell,
      'whatWasHard': reflection.whatWasHard,
      'updatedAt': Timestamp.fromDate(reflection.updatedAt ?? DateTime.now()),
    }, SetOptions(merge: true));
  }

  // ============================================================================
  // WORK PROFILE METHODS (siehe #138)
  // ============================================================================

  CollectionReference<Map<String, dynamic>> _profilesCollection(String userId) {
    return _firestore.collection('users').doc(userId).collection('profiles');
  }

  @override
  Future<List<Map<String, dynamic>>> getWorkProfiles(String userId) async {
    final snapshot = await _profilesCollection(userId).get();
    return snapshot.docs.map((doc) => {'id': doc.id, ...doc.data()}).toList();
  }

  @override
  Future<String> addWorkProfile(String userId, String name) async {
    logger.i(
        '[Firestore] Lege neues Arbeitszeit-Profil an für User: $userId, Name: $name');
    final docRef = await _profilesCollection(userId).add({
      'name': name,
      'createdAt': Timestamp.now(),
    });
    return docRef.id;
  }

  @override
  Future<void> deleteWorkProfile(String userId, String profileId) async {
    logger.i(
        '[Firestore] Lösche Arbeitszeit-Profil $profileId für User: $userId');
    final profileDocRef = _profilesCollection(userId).doc(profileId);
    final batch = _firestore.batch();

    // Alle Subcollections des Profils löschen (Work Entries, Overtime,
    // Settings) - analog zu deleteAccount(): Collections lassen sich
    // clientseitig per get() auflisten, eine Kenntnis aller Dokument-IDs
    // im Voraus ist dafür nicht nötig.
    for (final collection in ['work_entries', 'overtime', 'settings']) {
      final snapshot = await profileDocRef.collection(collection).get();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
    }

    batch.delete(profileDocRef);
    await batch.commit();
  }
}

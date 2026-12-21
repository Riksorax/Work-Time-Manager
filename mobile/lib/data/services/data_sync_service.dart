import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/core/utils/logger.dart';

import '../../domain/entities/overtime_balance.dart';
import '../../domain/repositories/work_repository.dart';
import '../../domain/repositories/overtime_repository.dart';
import '../repositories/local_work_repository_impl.dart';
import '../repositories/local_overtime_repository_impl.dart';
import '../repositories/firebase_overtime_repository_impl.dart';

/// Service zum Synchronisieren lokaler Daten mit Firebase
class DataSyncService {
  /// Synchronisiert alle lokalen Arbeitseinträge zu Firebase
  ///
  /// Returns: Anzahl der synchronisierten Einträge
  static Future<int> syncWorkEntries({
    required WorkRepository localRepository,
    required WorkRepository firebaseRepository,
  }) async {
    logger.i('[DataSyncService] Starte Sync der Arbeitseinträge...');

    if (localRepository is! LocalWorkRepositoryImpl) {
      logger.w(
          '[DataSyncService] Local Repository ist nicht vom Typ LocalWorkRepositoryImpl');
      return 0;
    }

    try {
      // Hole alle lokalen Einträge
      final localEntries = await localRepository.getAllLocalEntries();

      if (localEntries.isEmpty) {
        logger
            .i('[DataSyncService] Keine lokalen Einträge zum Synchronisieren');
        return 0;
      }

      logger.i(
          '[DataSyncService] Gefunden: ${localEntries.length} lokale Einträge');

      // Synchronisiere jeden Eintrag zu Firebase
      int syncedCount = 0;
      for (final entry in localEntries) {
        try {
          await firebaseRepository.saveWorkEntry(entry);
          syncedCount++;
          logger.i('[DataSyncService] Synced: ${entry.date}');
        } catch (e) {
          logger.e(
              '[DataSyncService] Fehler beim Sync von ${entry.date}: ${errorLabel(e)}');
          // Weiter mit nächstem Eintrag
        }
      }

      logger.i(
          '[DataSyncService] Erfolgreich synchronisiert: $syncedCount/${localEntries.length}');

      // Wenn alle erfolgreich, lösche lokale Daten
      if (syncedCount == localEntries.length) {
        await localRepository.clearAllLocalEntries();
        logger.i(
            '[DataSyncService] Lokale Einträge gelöscht nach erfolgreicher Sync');
      }

      return syncedCount;
    } catch (e) {
      logger.e('[DataSyncService] Fehler beim Sync: ${errorLabel(e)}');
      rethrow;
    }
  }

  /// Synchronisiert die Überstunden-Bilanz zu Firebase
  ///
  /// [localOvertime] ist der Gast-Saldo für die Übernahme (#536: mit
  /// Gast-Ledger der gerechnete Saldo von heute, siehe
  /// [LocalOvertimeRepositoryImpl.transferOvertime]); ohne Angabe der
  /// gespeicherte Wert. Ist das Konto bekanntermaßen umgestellt
  /// ([accountMode] `ledger`), wird kein Saldo übertragen (R6): die
  /// übernommenen Einträge ab dem Stichtag zählen dort von selbst, ein
  /// altes `PUT` wendet das Backend nicht an. Ein Konto unbekannten Modus
  /// bekommt den Saldo wie bisher (ein umgestelltes Profil ignoriert ihn).
  ///
  /// Returns: true wenn erfolgreich (`false` auch, wenn wegen `ledger` nichts
  /// übertragen wurde)
  static Future<bool> syncOvertime({
    required OvertimeRepository localRepository,
    required OvertimeRepository firebaseRepository,
    Duration? localOvertime,
    OvertimeMode? accountMode,
  }) async {
    logger.i('[DataSyncService] Starte Sync der Überstunden...');

    if (accountMode == OvertimeMode.ledger) {
      logger.i('[DataSyncService] Konto rechnet den Saldo im Backend, '
          'kein Saldo-Übertrag');
      await _clearLocalOvertime(localRepository);
      return false;
    }

    try {
      // Hole lokale Überstunden
      final localOvertimeValue = localOvertime ?? localRepository.getOvertime();
      final localLastUpdate = localRepository.getLastUpdateDate();

      logger.i(
          '[DataSyncService] Lokale Überstunden: ${localOvertimeValue.inMinutes} Min');

      // Hole Firebase Überstunden - WICHTIG: Async laden für korrekte Werte!
      Duration firebaseOvertime;
      DateTime? firebaseLastUpdate;

      if (firebaseRepository is FirebaseOvertimeRepositoryImpl) {
        // Explizit von Firestore laden (nicht aus leerem Cache)
        firebaseOvertime = await firebaseRepository.loadOvertimeAsync();
        firebaseLastUpdate = await firebaseRepository.loadLastUpdateAsync();
        logger.i(
            '[DataSyncService] Firebase Überstunden (async geladen): ${firebaseOvertime.inMinutes} Min');
      } else {
        firebaseOvertime = firebaseRepository.getOvertime();
        firebaseLastUpdate = firebaseRepository.getLastUpdateDate();
        logger.i(
            '[DataSyncService] Firebase Überstunden: ${firebaseOvertime.inMinutes} Min');
      }

      // Entscheide welche Daten verwendet werden sollen
      // Firebase ist die Quelle der Wahrheit, außer wenn:
      // 1. Firebase ist leer (erster Sync) ODER
      // 2. Lokale Daten sind neuer als Firebase
      bool useLocalData = false;

      if (firebaseOvertime == Duration.zero &&
          localOvertimeValue != Duration.zero) {
        // Firebase leer, lokale Daten vorhanden → lokale verwenden
        useLocalData = true;
        logger
            .i('[DataSyncService] Firebase leer, verwende lokale Überstunden');
      } else if (localLastUpdate != null && firebaseLastUpdate != null) {
        // Beide haben Daten, vergleiche Zeitstempel
        if (localLastUpdate.isAfter(firebaseLastUpdate)) {
          useLocalData = true;
          logger.i(
              '[DataSyncService] Lokale Daten sind neuer, verwende lokale Überstunden');
        }
      } else if (localOvertimeValue != Duration.zero &&
          firebaseOvertime == Duration.zero) {
        useLocalData = true;
      }

      if (useLocalData) {
        // Lokale Daten zu Firebase synchronisieren
        await firebaseRepository.saveOvertime(localOvertimeValue);
        if (localLastUpdate != null) {
          await firebaseRepository.saveLastUpdateDate(localLastUpdate);
        }
        logger.i(
            '[DataSyncService] Überstunden zu Firebase synchronisiert: ${localOvertimeValue.inMinutes} Min');
      } else {
        logger.i(
            '[DataSyncService] Firebase Überstunden werden beibehalten: ${firebaseOvertime.inMinutes} Min');
      }

      // Lösche lokale Überstunden nach erfolgreicher Sync
      await _clearLocalOvertime(localRepository);

      return true;
    } catch (e) {
      logger.e(
          '[DataSyncService] Fehler beim Sync der Überstunden: ${errorLabel(e)}');
      return false;
    }
  }

  /// Setzt den Gast-Saldo zurück und entfernt den Gast-Ledger (#536).
  static Future<void> _clearLocalOvertime(
      OvertimeRepository localRepository) async {
    if (localRepository is! LocalOvertimeRepositoryImpl) return;
    await localRepository.saveOvertime(Duration.zero);
    await localRepository
        .saveLastUpdateDate(DateTime.fromMillisecondsSinceEpoch(0));
    await localRepository.clearLedger();
    logger.i('[DataSyncService] Lokale Überstunden zurückgesetzt');
  }

  /// Führt eine komplette Synchronisation durch
  ///
  /// Returns: Map mit Statistiken
  static Future<Map<String, dynamic>> syncAll({
    required WorkRepository localWorkRepository,
    required WorkRepository firebaseWorkRepository,
    required OvertimeRepository localOvertimeRepository,
    required OvertimeRepository firebaseOvertimeRepository,
    OvertimeMode? accountMode,
    DateTime Function() clock = DateTime.now,
  }) async {
    logger.i('[DataSyncService] ═══ Starte vollständige Synchronisation ═══');

    // Gast-Saldo vor der Übernahme der Einträge lesen (#536): mit Gast-Ledger
    // wird er aus den lokalen Einträgen gerechnet, die danach gelöscht sind.
    final localOvertime = localOvertimeRepository is LocalOvertimeRepositoryImpl
        ? localOvertimeRepository.transferOvertime(clock())
        : null;

    final result = <String, dynamic>{
      'workEntriesSynced': 0,
      'overtimeSynced': false,
      'errors': <String>[],
    };

    // Sync Arbeitseinträge
    try {
      final syncedCount = await syncWorkEntries(
        localRepository: localWorkRepository,
        firebaseRepository: firebaseWorkRepository,
      );
      result['workEntriesSynced'] = syncedCount;
    } catch (e) {
      result['errors'].add('Arbeitseinträge: ${errorLabel(e)}');
    }

    // Sync Überstunden
    try {
      final overtimeSynced = await syncOvertime(
        localRepository: localOvertimeRepository,
        firebaseRepository: firebaseOvertimeRepository,
        localOvertime: localOvertime,
        accountMode: accountMode,
      );
      result['overtimeSynced'] = overtimeSynced;
    } catch (e) {
      result['errors'].add('Überstunden: ${errorLabel(e)}');
    }

    logger.i('[DataSyncService] ═══ Synchronisation abgeschlossen ═══');
    logger
        .i('[DataSyncService] Arbeitseinträge: ${result['workEntriesSynced']}');
    logger.i('[DataSyncService] Überstunden: ${result['overtimeSynced']}');
    if ((result['errors'] as List).isNotEmpty) {
      logger.w('[DataSyncService] Fehler: ${result['errors']}');
    }

    return result;
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_work_time/data/repositories/local_overtime_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/guest_overtime_ledger_store.dart';
import 'package:flutter_work_time/data/repositories/local_work_repository_impl.dart';
import 'package:flutter_work_time/data/services/data_sync_service.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';

import '../../support/fake_repositories.dart';

void main() {
  test(
      'syncOvertime schreibt den lokalen Saldo mit dem Default (keepLastUpdated: false, #406)',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final local = LocalOvertimeRepositoryImpl(prefs);
    await local.saveOvertime(const Duration(minutes: 90));
    await local.saveLastUpdateDate(DateTime(2026, 10, 2, 12));
    final firebase = FakeOvertimeRepository();

    final ok = await DataSyncService.syncOvertime(
        localRepository: local, firebaseRepository: firebase);

    expect(ok, isTrue);
    expect(firebase.savedOvertimes, [const Duration(minutes: 90)]);
    expect(firebase.savedKeepLastUpdated, [false]);
  });

  group('Saldo-Modus des Kontos (#536, R6)', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'local_overtime_minutes': 120,
        'local_overtime_date': DateTime(2026, 12, 31, 17).toIso8601String(),
      });
      prefs = await SharedPreferences.getInstance();
    });

    test('Konto im Modus ledger: kein Saldo-Push, Gast-Saldo verworfen',
        () async {
      final local =
          LocalOvertimeRepositoryImpl(prefs, clock: () => DateTime(2027, 1, 2));
      await local.loadBalance(DateTime(2027, 1, 2)); // Gast-Ledger aktiv
      final firebase = FakeOvertimeRepository();

      final ok = await DataSyncService.syncOvertime(
          localRepository: local,
          firebaseRepository: firebase,
          accountMode: OvertimeMode.ledger);

      expect(ok, isFalse);
      expect(firebase.saveOvertimeCalls, 0);
      expect(prefs.getInt('local_overtime_minutes'), 0);
      expect(prefs.getString(GuestOvertimeLedgerStore.key), isNull);
    });

    test(
        'syncAll: Gast-Ledger-Saldo wird vor dem Löschen der Einträge '
        'gerechnet und übertragen', () async {
      final now = DateTime(2027, 1, 4, 19);
      final local = LocalOvertimeRepositoryImpl(prefs, clock: () => now);
      await local.loadBalance(DateTime(2027, 1, 1)); // Start 120 min
      final localWork = LocalWorkRepositoryImpl(prefs);
      await localWork.saveWorkEntry(WorkEntryEntity(
        id: '2027-01-04',
        date: DateTime(2027, 1, 4),
        workStart: DateTime(2027, 1, 4, 8),
        workEnd: DateTime(2027, 1, 4, 18),
      )); // +2 h
      final cloudWork = FakeWorkRepository();
      final firebase = FakeOvertimeRepository();

      final result = await DataSyncService.syncAll(
        localWorkRepository: localWork,
        firebaseWorkRepository: cloudWork,
        localOvertimeRepository: local,
        firebaseOvertimeRepository: firebase,
        clock: () => now,
      );

      expect(result['workEntriesSynced'], 1);
      expect(result['overtimeSynced'], isTrue);
      expect(firebase.savedOvertimes, [const Duration(minutes: 240)]);
      expect(prefs.getString(GuestOvertimeLedgerStore.key), isNull);
      expect(localWork.readAllLocalEntries(), isEmpty);
    });

    test('syncAll im Modus ledger: Einträge ja, Saldo nein', () async {
      final now = DateTime(2027, 1, 4, 19);
      final local = LocalOvertimeRepositoryImpl(prefs, clock: () => now);
      final firebase = FakeOvertimeRepository();
      final result = await DataSyncService.syncAll(
        localWorkRepository: LocalWorkRepositoryImpl(prefs),
        firebaseWorkRepository: FakeWorkRepository(),
        localOvertimeRepository: local,
        firebaseOvertimeRepository: firebase,
        accountMode: OvertimeMode.ledger,
        clock: () => now,
      );
      expect(result['overtimeSynced'], isFalse);
      expect(firebase.saveOvertimeCalls, 0);
    });
  });
}

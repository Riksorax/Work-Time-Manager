import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/data/repositories/firebase_overtime_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/hybrid_overtime_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/local_overtime_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/overtime_balance_gate.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/overtime_freshness.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/offline_fixture.dart';
import '../../support/reported_logs.dart';

// Saldo mit Modus (#536, Teil M3): `loadBalance` über den Saldo-Endpunkt,
// Fallback 404/405, gemerkter Stand im Modus ledger (#573), Sperre R6.

OvertimeBalance Function(DateTime) ledgerOf(Duration balance,
        {Duration referenceDay = Duration.zero}) =>
    (d) => OvertimeBalance(
          mode: OvertimeMode.ledger,
          date: DateTime(d.year, d.month, d.day),
          balance: balance,
          referenceDay: referenceDay,
          startDate: DateTime(2027, 1, 1),
          startBalance: const Duration(hours: 1),
        );

void main() {
  final events = <LogEvent>[];
  captureLogs(events);
  late SharedPreferences prefs;
  late OfflineOvertimeDataSource ds;
  final day = DateTime(2027, 1, 5);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    ds = OfflineOvertimeDataSource();
  });

  group('angemeldet, ledger', () {
    test('Abruf mit Bezugstag und Zone, Stand gemerkt', () async {
      ds.ledger['u1|default'] = ledgerOf(const Duration(minutes: 90),
          referenceDay: const Duration(minutes: -30));
      final repo = signedInOvertimeRepository(ds, prefs);
      final b = await repo.loadBalance(DateTime(2027, 1, 5, 18, 20));
      expect(ds.balanceDates, [day]);
      expect(ds.balanceZones, ['Europe/Berlin']);
      expect(b.mode, OvertimeMode.ledger);
      expect(b.balance, const Duration(minutes: 90));
      expect(repo.overtimeFreshness, OvertimeFreshness.current);
      expect(repo.knownMode, OvertimeMode.ledger);
      expect(repo.getOvertime(), const Duration(minutes: 90));
      expect(
          prefs.getString(
              FirebaseOvertimeRepositoryImpl.balanceKeyFor(userId: 'u1')),
          isNotNull);
      expect(FirebaseOvertimeRepositoryImpl.rememberedMode(prefs, userId: 'u1'),
          OvertimeMode.ledger);
      expect(ds.savedOvertime, isEmpty);
    });

    test('Neustart ohne Netz: gemerkter Stand, cached, nur logger.i', () async {
      ds.ledger['u1|default'] = ledgerOf(const Duration(minutes: 90),
          referenceDay: const Duration(minutes: -30));
      await signedInOvertimeRepository(ds, prefs).loadBalance(day);

      ds.offline = true;
      final restarted = signedInOvertimeRepository(ds, prefs);
      expect(restarted.knownMode, OvertimeMode.ledger);
      expect(restarted.getOvertime(), const Duration(minutes: 90));
      final b = await restarted.loadBalance(DateTime(2027, 1, 6));
      expect(b.mode, OvertimeMode.ledger);
      expect(b.balance, const Duration(minutes: 90));
      expect(b.date, day, reason: 'Stand des letzten Abrufs');
      expect(b.fetchedAt, isNotNull);
      expect(restarted.overtimeFreshness, OvertimeFreshness.cached);
      expect(reported(events, 'Overtime'), isEmpty);
    });

    test('ohne Netz und ohne Stand: unknown, Fehler weiter, nur logger.i',
        () async {
      ds.offline = true;
      final repo = signedInOvertimeRepository(ds, prefs);
      await expectLater(repo.loadBalance(day), throwsA(anything));
      expect(repo.overtimeFreshness, OvertimeFreshness.unknown);
      expect(repo.knownMode, isNull);
      expect(reported(events, 'Overtime'), isEmpty);
    });

    test('unerwarteter Fehler: kein Ersatzwert', () async {
      ds.ledger['u1|default'] = ledgerOf(const Duration(minutes: 90));
      await signedInOvertimeRepository(ds, prefs).loadBalance(day);
      ds.failWith = StateError('kaputt');
      final repo = signedInOvertimeRepository(ds, prefs);
      await expectLater(repo.loadBalance(day), throwsStateError);
    });

    test('Wechsel ledger -> legacy entfernt den Ledger-Stand', () async {
      ds.ledger['u1|default'] = ledgerOf(const Duration(minutes: 90));
      await signedInOvertimeRepository(ds, prefs).loadBalance(day);
      ds.ledger.clear();
      ds.minutes['u1|default'] = 45;
      final b = await signedInOvertimeRepository(ds, prefs).loadBalance(day);
      expect(b.mode, OvertimeMode.legacy);
      expect(
          prefs.getString(
              FirebaseOvertimeRepositoryImpl.balanceKeyFor(userId: 'u1')),
          isNull);
      expect(
          prefs.getInt(
              FirebaseOvertimeRepositoryImpl.minutesKeyFor(userId: 'u1')),
          45);
    });
  });

  group('angemeldet, legacy', () {
    test('Saldo, lastUpdated und gemerkte Minuten', () async {
      ds.minutes['u1|default'] = 75;
      ds.lastUpdated['u1|default'] = DateTime(2027, 1, 5, 17);
      final repo = signedInOvertimeRepository(ds, prefs);
      final b = await repo.loadBalance(day);
      expect(b.mode, OvertimeMode.legacy);
      expect(b.balance, const Duration(minutes: 75));
      expect(b.lastUpdated, DateTime(2027, 1, 5, 17));
      expect(repo.knownMode, OvertimeMode.legacy);
      expect(FirebaseOvertimeRepositoryImpl.rememberedMode(prefs, userId: 'u1'),
          isNull);
    });

    for (final status in [404, 405]) {
      test('$status (älteres Backend): alter Weg, kein Fehler-Log', () async {
        ds.balanceStatus = status;
        ds.minutes['u1|default'] = 30;
        final repo = signedInOvertimeRepository(ds, prefs);
        final b = await repo.loadBalance(day);
        expect(b.mode, OvertimeMode.legacy);
        expect(b.balance, const Duration(minutes: 30));
        expect(ds.overtimeCalls, 1);
        expect(repo.overtimeFreshness, OvertimeFreshness.current);
        expect(reported(events, 'Overtime'), isEmpty);
      });
    }

    test('ohne Netz mit gemerkten Minuten: legacy, cached', () async {
      await rememberOvertime(prefs, 20);
      ds.offline = true;
      final repo = signedInOvertimeRepository(ds, prefs);
      final b = await repo.loadBalance(day);
      expect(b.mode, OvertimeMode.legacy);
      expect(b.balance, const Duration(minutes: 20));
      expect(repo.overtimeFreshness, OvertimeFreshness.cached);
    });
  });

  group('Profile und Nutzer', () {
    test('Standard- und Zusatzprofil getrennt gemerkt', () async {
      ds.ledger['u1|default'] = ledgerOf(const Duration(minutes: 10));
      ds.ledger['u1|p1'] = ledgerOf(const Duration(minutes: 99));
      await signedInOvertimeRepository(ds, prefs).loadBalance(day);
      await signedInOvertimeRepository(ds, prefs, profileId: 'p1')
          .loadBalance(day);

      ds.offline = true;
      final a = await signedInOvertimeRepository(ds, prefs).loadBalance(day);
      final b = await signedInOvertimeRepository(ds, prefs, profileId: 'p1')
          .loadBalance(day);
      expect(a.balance, const Duration(minutes: 10));
      expect(b.balance, const Duration(minutes: 99));
    });

    test('anderer Nutzer sieht keinen fremden Stand', () async {
      ds.ledger['u1|default'] = ledgerOf(const Duration(minutes: 10));
      await signedInOvertimeRepository(ds, prefs).loadBalance(day);
      ds.offline = true;
      final other = signedInOvertimeRepository(ds, prefs, uid: 'u2');
      expect(other.knownMode, isNull);
      await expectLater(other.loadBalance(day), throwsA(anything));
      expect(other.overtimeFreshness, OvertimeFreshness.unknown);
    });

    test('abgemeldet: Hybrid nutzt das lokale Repository (Gast)', () async {
      final repo = HybridOvertimeRepositoryImpl(
        firebaseRepository: FirebaseOvertimeRepositoryImpl(
            dataSource: ds, userId: 'u1', prefs: prefs),
        localRepository: LocalOvertimeRepositoryImpl(prefs,
            clock: () => DateTime(2026, 12, 17, 9)),
        userId: null,
      );
      final b = await repo.loadBalance(DateTime(2026, 12, 17));
      expect(b.mode, OvertimeMode.legacy);
      expect(ds.balanceDates, isEmpty);
    });
  });

  group('Sperre R6 (Datenübernahme)', () {
    test('Abruf wartet, bis die Sperre frei ist', () async {
      final gate = OvertimeBalanceGate();
      ds.ledger['u1|default'] = ledgerOf(const Duration(minutes: 10));
      final repo = signedInOvertimeRepository(ds, prefs, gate: gate);
      final release = gate.hold();
      var done = false;
      unawaited(repo.loadBalance(day).then((_) => done = true));
      await pumpEventQueue();
      expect(ds.balanceDates, isEmpty);
      expect(done, isFalse);
      release();
      release(); // zweiter Aufruf ohne Wirkung
      await pumpEventQueue();
      expect(ds.balanceDates, [day]);
      expect(done, isTrue);
      expect(gate.isHeld, isFalse);
    });

    test('zwei Sperren: frei erst nach beiden', () async {
      final gate = OvertimeBalanceGate();
      final r1 = gate.hold();
      final r2 = gate.hold();
      var open = false;
      unawaited(gate.whenOpen().then((_) => open = true));
      r1();
      await pumpEventQueue();
      expect(open, isFalse);
      r2();
      await pumpEventQueue();
      expect(open, isTrue);
    });
  });
}

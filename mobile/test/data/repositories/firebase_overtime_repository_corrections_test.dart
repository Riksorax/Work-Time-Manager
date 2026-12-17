import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/data/repositories/firebase_overtime_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/guest_overtime_ledger_store.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/overtime_correction_result.dart';
import 'package:flutter_work_time/domain/entities/overtime_freshness.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/offline_fixture.dart';

// Korrekturbuchungen angemeldet (#536, Teil M4): über den Hybrid-Layer an
// die API, fachliche Fehler als OvertimeCorrectionException, der Saldo der
// Antwort wird wie ein Abruf übernommen (gemerkter Stand #573).

OvertimeBalance Function(DateTime) _ledgerAt(int minutes) =>
    (d) => OvertimeBalance(
        mode: OvertimeMode.ledger,
        date: d,
        balance: Duration(minutes: minutes),
        referenceDay: const Duration(minutes: 10),
        startDate: DateTime(2027, 1, 1));

void main() {
  late SharedPreferences prefs;
  late OfflineOvertimeDataSource ds;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    ds = OfflineOvertimeDataSource();
  });

  test('Zielwert: Buchung mit Tag und Notiz, Saldo übernommen und gemerkt',
      () async {
    ds.ledger['u1|default'] = _ledgerAt(150);
    final repo = signedInOvertimeRepository(ds, prefs,
        clock: () => DateTime(2027, 1, 5, 9));
    final r = await repo.adjustBalanceTo(
        DateTime(2027, 1, 5, 23, 30), const Duration(minutes: 30),
        note: 'HR');
    expect(ds.correctionPosts, ['u1|default|2027-1-5|30|HR']);
    expect(r.correction!.amount, const Duration(minutes: -120));
    expect(r.balance.balance, const Duration(minutes: 30));
    expect(repo.knownMode, OvertimeMode.ledger);
    expect(repo.overtimeFreshness, OvertimeFreshness.current);
    expect(repo.getOvertime(), const Duration(minutes: 30));

    // Ohne Netz liefert ein neues Repository den Stand nach der Buchung.
    ds.offline = true;
    final fresh = signedInOvertimeRepository(ds, prefs);
    final cached = await fresh.loadBalance(DateTime(2027, 1, 5));
    expect(fresh.overtimeFreshness, OvertimeFreshness.cached);
    expect(cached.balance, const Duration(minutes: 30));
  });

  test('Zusatzprofil: Profil geht mit, Standard-Profil unberührt', () async {
    ds.ledger['u1|p1'] = _ledgerAt(60);
    ds.ledger['u1|default'] = _ledgerAt(0);
    final repo = signedInOvertimeRepository(ds, prefs, profileId: 'p1');
    await repo.adjustBalanceTo(DateTime(2027, 1, 5), Duration.zero);
    expect(ds.corrections['u1|p1'], hasLength(1));
    expect(ds.corrections['u1|default'], isNull);
    expect((await repo.loadCorrections()).single.amount,
        const Duration(minutes: -60));
    await repo.deleteCorrection(ds.corrections['u1|p1']!.single.id);
    expect(ds.correctionDeletes.single, startsWith('u1|p1|'));
  });

  test('Differenz 0: unverändert, nichts gebucht', () async {
    ds.ledger['u1|default'] = _ledgerAt(30);
    final repo = signedInOvertimeRepository(ds, prefs);
    final r = await repo.adjustBalanceTo(
        DateTime(2027, 1, 5), const Duration(minutes: 30));
    expect(r.unchanged, isTrue);
    expect(ds.corrections, isEmpty);
  });

  for (final (status, code, field) in [
    (409, 'ledger_inactive', null),
    (409, 'concurrent_update', null),
    (400, 'invalid_note', 'note'),
    (404, 'not_found', null),
  ]) {
    test('$status $code → OvertimeCorrectionException', () async {
      ds.ledger['u1|default'] = _ledgerAt(30);
      ds.correctionError = ApiException('x', status, code: code, field: field);
      final repo = signedInOvertimeRepository(ds, prefs);
      final matcher = throwsA(isA<OvertimeCorrectionException>()
          .having((e) => e.code, 'code', code)
          .having((e) => e.field, 'field', field));
      await expectLater(repo.loadCorrections(), matcher);
      await expectLater(
          repo.adjustBalanceTo(DateTime(2027, 1, 5), Duration.zero), matcher);
      await expectLater(repo.deleteCorrection('x'), matcher);
    });
  }

  test('nicht umgestelltes Profil: ledger_inactive aus dem Backend', () async {
    final repo = signedInOvertimeRepository(ds, prefs);
    await expectLater(
        repo.loadCorrections(),
        throwsA(isA<OvertimeCorrectionException>().having((e) => e.code, 'code',
            OvertimeCorrectionException.ledgerInactive)));
  });

  test('Netzfehler und 5xx bleiben, was sie sind; Saldo unverändert', () async {
    ds.ledger['u1|default'] = _ledgerAt(30);
    final repo = signedInOvertimeRepository(ds, prefs);
    await repo.loadBalance(DateTime(2027, 1, 5));
    ds.offline = true;
    await expectLater(repo.adjustBalanceTo(DateTime(2027, 1, 5), Duration.zero),
        throwsA(same(hostLookupError)));
    ds
      ..offline = false
      ..correctionError = const ApiException('x', 503);
    await expectLater(repo.deleteCorrection('x'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 's', 503)));
    // Ältere API ohne Endpunkt (404 ohne code): kein fachlicher Fehler.
    ds.correctionError = const ApiException('x', 404);
    await expectLater(repo.loadCorrections(), throwsA(isA<ApiException>()));
    expect(repo.getOvertime(), const Duration(minutes: 30));
    expect(
        prefs.getString(
            FirebaseOvertimeRepositoryImpl.balanceKeyFor(userId: 'u1')),
        isNotNull);
  });

  test('Gast (Hybrid abgemeldet): lokaler Ledger, keine API', () async {
    final repo = signedInOvertimeRepository(ds, prefs, uid: '');
    await expectLater(
        repo.loadCorrections(),
        throwsA(isA<OvertimeCorrectionException>().having((e) => e.code, 'code',
            OvertimeCorrectionException.ledgerInactive)));
    expect(prefs.getString(GuestOvertimeLedgerStore.key), isNull);
    expect(ds.correctionPosts, isEmpty);
  });
}

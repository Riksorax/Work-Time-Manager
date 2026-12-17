import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/data/datasources/remote/firestore_datasource.dart';
import 'package:flutter_work_time/data/repositories/guest_overtime_ledger_store.dart';
import 'package:flutter_work_time/data/repositories/local_overtime_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/local_work_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/settings_repository_impl.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Gast-Saldo (#536, Teil M3): bis 2026-12-31 wie bisher (legacy), ab dem
// 2027-01-01 rechnet die App den Saldo selbst (Ablage
// `local_overtime_ledger`, Startwert-Regel 2.4). „Heute“ kommt immer aus der
// übergebenen Uhr, nie aus dem echten Datum.

class _UnusedDs extends Fake implements FirestoreDataSource {}

WorkEntryEntity _entry(DateTime day, int startHour, int endHour) =>
    WorkEntryEntity(
      id: '${day.year}-${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}',
      date: day,
      workStart: DateTime(day.year, day.month, day.day, startHour),
      workEnd: DateTime(day.year, day.month, day.day, endHour),
    );

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late LocalWorkRepositoryImpl work;

  LocalOvertimeRepositoryImpl repo() =>
      LocalOvertimeRepositoryImpl(prefs, clock: () => now);

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'local_overtime_minutes': 120,
      'local_overtime_date': DateTime(2026, 12, 31, 17).toIso8601String(),
    });
    prefs = await SharedPreferences.getInstance();
    work = LocalWorkRepositoryImpl(prefs);
  });

  test('vor dem Stichtag: legacy, keine Ablage', () async {
    now = DateTime(2026, 12, 31, 18);
    final r = repo();
    final b = await r.loadBalance(DateTime(2026, 12, 31));
    expect(b.mode, OvertimeMode.legacy);
    expect(b.balance, const Duration(minutes: 120));
    expect(r.knownMode, isNull);
    expect(prefs.getString(GuestOvertimeLedgerStore.key), isNull);
    expect(r.getOvertime(), const Duration(minutes: 120));
  });

  test('am Stichtag: Umstellung mit altem Saldo als Startwert', () async {
    now = DateTime(2027, 1, 1, 8);
    final r = repo();
    final b = await r.loadBalance(DateTime(2027, 1, 1));
    expect(b.mode, OvertimeMode.ledger);
    expect(b.startDate, DateTime(2027, 1, 1));
    expect(b.startBalance, const Duration(minutes: 120));
    expect(b.balance, const Duration(minutes: 120));
    expect(r.knownMode, OvertimeMode.ledger);
    final doc = GuestOvertimeLedgerStore(prefs).read()!;
    expect(doc.legacyMinutes, 120);
    expect(doc.targetHistory.single.settings.weeklyTargetHours, 40);
  });

  test('Regel 2.4: heute schon im alten Saldo enthalten -> nicht doppelt',
      () async {
    // Fr 2027-01-01, 09-14 = 5 h, Soll 8 h -> -3 h; der alte Saldo
    // (lastUpdated heute) enthält den Tag schon.
    await work.saveWorkEntry(_entry(DateTime(2027, 1, 1), 9, 14));
    await prefs.setString(
        'local_overtime_date', DateTime(2027, 1, 1, 14).toIso8601String());
    now = DateTime(2027, 1, 1, 15);
    final b = await repo().loadBalance(DateTime(2027, 1, 1));
    expect(b.mode, OvertimeMode.ledger);
    expect(b.startBalance, const Duration(minutes: 300));
    expect(b.balance, const Duration(minutes: 120));
    expect(b.referenceDay, const Duration(hours: -3));
  });

  test('danach: Tagesüberstunden ab Stichtag, getOvertime = heute', () async {
    now = DateTime(2027, 1, 1, 8);
    await repo().loadBalance(DateTime(2027, 1, 1));
    // Mo 2027-01-04: 08-18 = 10 h (inkl. Auto-Pause nicht gespeichert) -> +2 h
    await work.saveWorkEntry(_entry(DateTime(2027, 1, 4), 8, 18));
    now = DateTime(2027, 1, 4, 19);
    final r = repo();
    final b = await r.loadBalance(DateTime(2027, 1, 4));
    expect(b.balance, const Duration(minutes: 240));
    expect(b.referenceDay, const Duration(hours: 2));
    expect(b.ledgerBase(DateTime(2027, 1, 4)), const Duration(minutes: 120));
    expect(r.getOvertime(), const Duration(minutes: 240));
    expect(await r.ensureOvertimeLoaded(), const Duration(minutes: 240));
    // Bezugstag vor dem Eintrag
    final before = await r.loadBalance(DateTime(2027, 1, 3));
    expect(before.balance, const Duration(minutes: 120));
  });

  test('offener Eintrag zählt 0 und steht in openEntryDates', () async {
    now = DateTime(2027, 1, 1, 8);
    await repo().loadBalance(DateTime(2027, 1, 1));
    await work.saveWorkEntry(WorkEntryEntity(
        id: '2027-01-04',
        date: DateTime(2027, 1, 4),
        workStart: DateTime(2027, 1, 4, 8)));
    now = DateTime(2027, 1, 4, 12);
    final b = await repo().loadBalance(DateTime(2027, 1, 4));
    expect(b.balance, const Duration(minutes: 120));
    expect(b.openEntryDates, [DateTime(2027, 1, 4)]);
  });

  test('Soll-Änderung über die Gast-Einstellungen gilt ab heute', () async {
    now = DateTime(2027, 1, 1, 8);
    await repo().loadBalance(DateTime(2027, 1, 1));
    await work.saveWorkEntry(_entry(DateTime(2027, 1, 4), 8, 16)); // 8 h
    await work.saveWorkEntry(_entry(DateTime(2027, 1, 5), 8, 16)); // 8 h
    now = DateTime(2027, 1, 5, 7);
    final settings = SettingsRepositoryImpl(
        prefs, _UnusedDs(), 'local', null, null, () => now);
    await settings.setTargetWeeklyHours(30); // 6 h/Tag ab Di
    final doc = GuestOvertimeLedgerStore(prefs).read()!;
    expect(doc.targetHistory.map((p) => p.from),
        [DateTime(2027, 1, 1), DateTime(2027, 1, 5)]);
    now = DateTime(2027, 1, 5, 18);
    final b = await repo().loadBalance(DateTime(2027, 1, 5));
    // Mo: 8 h - 8 h = 0, Di: 8 h - 6 h = +2 h
    expect(b.balance, const Duration(minutes: 240));
  });

  test('Soll-Änderung vor der Umstellung: keine Historie', () async {
    now = DateTime(2026, 12, 20, 9);
    final settings = SettingsRepositoryImpl(
        prefs, _UnusedDs(), 'local', null, null, () => now);
    await settings.setTargetWeeklyHours(30);
    expect(prefs.getString(GuestOvertimeLedgerStore.key), isNull);
  });

  test('transferOvertime und clearLedger (Login-Übernahme)', () async {
    now = DateTime(2027, 1, 1, 8);
    final r = repo();
    expect(
        r.transferOvertime(DateTime(2027, 1, 1)), const Duration(minutes: 120),
        reason: 'vor der Umstellung: legacy');
    await r.loadBalance(DateTime(2027, 1, 1));
    await work.saveWorkEntry(_entry(DateTime(2027, 1, 4), 8, 18));
    expect(
        r.transferOvertime(DateTime(2027, 1, 4)), const Duration(minutes: 240));
    await r.clearLedger();
    expect(r.knownMode, isNull);
    expect(prefs.getString(GuestOvertimeLedgerStore.key), isNull);
  });
}

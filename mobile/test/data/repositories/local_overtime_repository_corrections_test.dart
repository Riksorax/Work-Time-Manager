import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/data/repositories/guest_overtime_ledger_store.dart';
import 'package:flutter_work_time/data/repositories/local_overtime_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/local_work_repository_impl.dart';
import 'package:flutter_work_time/domain/entities/overtime_correction_result.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Gast-Korrekturen (#536, Teil M4): „Saldo anpassen“ im Gast-Ledger bucht die
// Differenz zum lokal gerechneten Saldo am Ende des Tages (Regel wie Backend
// `AddCorrectionAsync`), Liste und Löschen lokal. „Heute“ kommt immer aus der
// übergebenen Uhr.

WorkEntryEntity _entry(DateTime day, int startHour, int endHour) =>
    WorkEntryEntity(
      id: '${day.year}-${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}',
      date: day,
      workStart: DateTime(day.year, day.month, day.day, startHour),
      workEnd: DateTime(day.year, day.month, day.day, endHour),
    );

Matcher _code(String code, {String? field}) =>
    isA<OvertimeCorrectionException>()
        .having((e) => e.code, 'code', code)
        .having((e) => e.field, 'field', field);

void main() {
  late SharedPreferences prefs;
  late DateTime now;

  LocalOvertimeRepositoryImpl repo() =>
      LocalOvertimeRepositoryImpl(prefs, clock: () => now);

  setUp(() async {
    // Startwert 120 min, umgestellt am Fr 2027-01-01 (frei: kein Eintrag).
    SharedPreferences.setMockInitialValues({
      'local_overtime_minutes': 120,
      'local_overtime_date': DateTime(2026, 12, 31, 17).toIso8601String(),
    });
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2027, 1, 1, 9);
    await repo().loadBalance(DateTime(2027, 1, 1));
  });

  test('ohne Gast-Ledger (legacy): ledger_inactive, nichts geschrieben',
      () async {
    await prefs.remove(GuestOvertimeLedgerStore.key);
    final r = repo();
    await expectLater(r.loadCorrections(),
        throwsA(_code(OvertimeCorrectionException.ledgerInactive)));
    await expectLater(r.adjustBalanceTo(DateTime(2027, 1, 4), Duration.zero),
        throwsA(_code(OvertimeCorrectionException.ledgerInactive)));
    await expectLater(r.deleteCorrection('x'),
        throwsA(_code(OvertimeCorrectionException.ledgerInactive)));
    expect(prefs.getString(GuestOvertimeLedgerStore.key), isNull);
  });

  test('Zielwert: bucht die Differenz zum Saldo am Ende des Tages', () async {
    // Mo 2027-01-04: 9 h gearbeitet bei 8 h Soll → +60, Saldo 180.
    await LocalWorkRepositoryImpl(prefs)
        .saveWorkEntry(_entry(DateTime(2027, 1, 4), 8, 17));
    now = DateTime(2027, 1, 4, 18);
    final r = repo();
    expect((await r.loadBalance(DateTime(2027, 1, 4))).balance,
        const Duration(minutes: 180));

    final result = await r.adjustBalanceTo(
        DateTime(2027, 1, 4, 18), const Duration(minutes: 30),
        note: '  Abgleich mit HR  ');
    expect(result.unchanged, isFalse);
    expect(result.correction!.amount, const Duration(minutes: -150));
    expect(result.correction!.date, DateTime(2027, 1, 4));
    expect(result.correction!.note, 'Abgleich mit HR');
    expect(result.correction!.createdAt, now);
    expect(result.balance.balance, const Duration(minutes: 30));
    expect(result.balance.corrections, const Duration(minutes: -150));
    // Der Tag selbst bleibt der Live-Anteil (Korrekturen zählen nicht darin).
    expect(result.balance.referenceDay, const Duration(minutes: 60));

    // Neu gelesen (neue Instanz): Saldo und Liste aus der Ablage.
    expect((await repo().loadBalance(DateTime(2027, 1, 4))).balance,
        const Duration(minutes: 30));
    expect(repo().getOvertime(), const Duration(minutes: 30));
    final list = await repo().loadCorrections();
    expect(list.single.id, result.correction!.id);
    expect(list.single.id, isNot(contains('-')));
  });

  test('Differenz 0: nichts gebucht, Saldo zurück', () async {
    final r = repo();
    final result = await r.adjustBalanceTo(
        DateTime(2027, 1, 1), const Duration(minutes: 120));
    expect(result.unchanged, isTrue);
    expect(result.balance.balance, const Duration(minutes: 120));
    expect(await r.loadCorrections(), isEmpty);
  });

  test('leere Notiz = ohne Notiz', () async {
    final result = await repo()
        .adjustBalanceTo(DateTime(2027, 1, 1), Duration.zero, note: '   ');
    expect(result.correction!.note, isNull);
  });

  test('Prüfungen wie das Backend (Code und Feld)', () async {
    final r = repo();
    await expectLater(
        r.adjustBalanceTo(DateTime(2027, 1, 1), Duration.zero, note: 'x' * 201),
        throwsA(_code(OvertimeCorrectionException.invalidNote, field: 'note')));
    // 200 Zeichen nach dem Trimmen sind erlaubt.
    await r.adjustBalanceTo(DateTime(2027, 1, 1), Duration.zero,
        note: ' ${'x' * 200} ');
    await expectLater(
        r.adjustBalanceTo(
            DateTime(2027, 1, 1), const Duration(minutes: 100001)),
        throwsA(_code(OvertimeCorrectionException.invalidAmount,
            field: 'targetBalanceMs')));
    await expectLater(
        r.adjustBalanceTo(DateTime(2027, 1, 1), const Duration(seconds: 90)),
        throwsA(_code(OvertimeCorrectionException.invalidAmount,
            field: 'targetBalanceMs')));
    await expectLater(r.adjustBalanceTo(DateTime(2026, 12, 31), Duration.zero),
        throwsA(_code(OvertimeCorrectionException.beforeStart, field: 'date')));
  });

  test('Differenz über 100 000 min: invalid_amount', () async {
    final r = repo();
    // Saldo jetzt 0; Ziel −100 000 ist erlaubt, danach wäre +100 000 eine
    // Differenz von 200 000 min.
    await r.adjustBalanceTo(DateTime(2027, 1, 1), Duration.zero);
    await r.adjustBalanceTo(
        DateTime(2027, 1, 1), const Duration(minutes: -100000));
    await expectLater(
        r.adjustBalanceTo(
            DateTime(2027, 1, 1), const Duration(minutes: 100000)),
        throwsA(_code(OvertimeCorrectionException.invalidAmount,
            field: 'targetBalanceMs')));
  });

  test('höchstens 500 Korrekturen: too_many_corrections', () async {
    final store = GuestOvertimeLedgerStore(prefs);
    final doc = store.read()!;
    await store.write(doc.copyWith(corrections: [
      for (var i = 0; i < 500; i++)
        GuestLedgerCorrection(
            id: 'c$i',
            date: DateTime(2027, 1, 1),
            minutes: 0,
            createdAt: DateTime(2027, 1, 1, 9)),
    ]));
    await expectLater(
        repo().adjustBalanceTo(DateTime(2027, 1, 1), Duration.zero),
        throwsA(_code(OvertimeCorrectionException.tooManyCorrections)));
  });

  test('Korrektur nach dem Bezugstag zählt dort nicht', () async {
    now = DateTime(2027, 1, 5, 9);
    await repo().adjustBalanceTo(DateTime(2027, 1, 5), Duration.zero);
    expect((await repo().loadBalance(DateTime(2027, 1, 4))).balance,
        const Duration(minutes: 120));
    expect((await repo().loadBalance(DateTime(2027, 1, 5))).balance,
        Duration.zero);
  });

  test('Liste absteigend nach Tag, dann Anlagezeit; Löschen', () async {
    now = DateTime(2027, 1, 2, 9);
    final a = await repo()
        .adjustBalanceTo(DateTime(2027, 1, 2), const Duration(minutes: 60));
    now = DateTime(2027, 1, 3, 9);
    final b = await repo()
        .adjustBalanceTo(DateTime(2027, 1, 3), const Duration(minutes: 90));
    now = DateTime(2027, 1, 3, 10);
    final c = await repo()
        .adjustBalanceTo(DateTime(2027, 1, 3), const Duration(minutes: 0));
    final list = await repo().loadCorrections();
    expect(list.map((x) => x.id),
        [c.correction!.id, b.correction!.id, a.correction!.id]);
    expect(list.map((x) => x.amount.inMinutes), [-90, 30, -60]);

    await repo().deleteCorrection(b.correction!.id);
    expect((await repo().loadCorrections()).map((x) => x.id),
        [c.correction!.id, a.correction!.id]);
    expect((await repo().loadBalance(DateTime(2027, 1, 3))).balance,
        const Duration(minutes: -30));

    await expectLater(repo().deleteCorrection(b.correction!.id),
        throwsA(_code(OvertimeCorrectionException.notFound)));
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/domain/utils/overtime_balance_calculator.dart';
import 'package:flutter_work_time/domain/utils/overtime_ledger_rules.dart';
import 'package:flutter_work_time/domain/utils/report_calculator.dart';

// Port von Backend `OvertimeLedgerRules.ApplyTargetChange` (#536, Plan 1.5).

const _s40 = ReportSettings(weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5]);
const _s30 = ReportSettings(weeklyTargetHours: 30, workdays: [5, 1, 3]);

void main() {
  final start = DateTime(2027, 1, 1);
  final base = [TargetPeriod(from: start, settings: _s40)];

  test('neue Werte ab dem Tag, Arbeitstage sortiert', () {
    final h = applyTargetChange(base, start, DateTime(2027, 2, 1), _s30);
    expect(h.map((p) => p.from), [start, DateTime(2027, 2, 1)]);
    expect(h.last.settings.workdays, [1, 3, 5]);
    expect(h.last.settings.weeklyTargetHours, 30);
  });

  test('vor dem Stichtag gilt der Stichtag', () {
    final h = applyTargetChange(base, start, DateTime(2026, 12, 1), _s30);
    expect(h.single.from, start);
    expect(h.single.settings.weeklyTargetHours, 30);
  });

  test('spätere Einträge fallen weg', () {
    final h1 = applyTargetChange(base, start, DateTime(2027, 3, 1), _s30);
    final h2 = applyTargetChange(h1, start, DateTime(2027, 2, 1),
        const ReportSettings(weeklyTargetHours: 20, workdays: [1]));
    expect(h2.map((p) => p.from), [start, DateTime(2027, 2, 1)]);
    expect(h2.last.settings.weeklyTargetHours, 20);
  });

  test('gleiche Werte wie davor: kein neuer Eintrag', () {
    final h = applyTargetChange(base, start, DateTime(2027, 2, 1),
        const ReportSettings(weeklyTargetHours: 40, workdays: [5, 4, 3, 2, 1]));
    expect(h, hasLength(1));
  });

  test('rein: Eingabe bleibt unverändert', () {
    applyTargetChange(base, start, DateTime(2027, 2, 1), _s30);
    expect(base, hasLength(1));
  });

  group('differenceToTarget (#536, M4, Backend DifferenceToTarget)', () {
    Duration ms(int v) => Duration(milliseconds: v);
    test('ganze Minuten: Ziel minus Saldo', () {
      expect(differenceToTarget(const Duration(minutes: 90), ms(0)),
          const Duration(minutes: 90));
      expect(differenceToTarget(Duration.zero, const Duration(minutes: 150)),
          const Duration(minutes: -150));
      expect(
          differenceToTarget(
              const Duration(minutes: 30), const Duration(minutes: 30)),
          Duration.zero);
    });

    test('kaufmännisch auf Minuten, .5 von der Null weg', () {
      // Saldo mit Sekundenanteil (Live-Anteil, Startwert-Rundung)
      expect(differenceToTarget(Duration.zero, ms(-29999)), Duration.zero);
      expect(differenceToTarget(Duration.zero, ms(-30000)),
          const Duration(minutes: 1));
      expect(differenceToTarget(Duration.zero, ms(30000)),
          const Duration(minutes: -1));
      expect(differenceToTarget(Duration.zero, ms(29999)), Duration.zero);
      // 10 min − 1:30 = 8,5 min → 9
      expect(differenceToTarget(const Duration(minutes: 10), ms(90000)),
          const Duration(minutes: 9));
      expect(differenceToTarget(const Duration(minutes: 10), ms(95000)),
          const Duration(minutes: 8));
    });
  });
}

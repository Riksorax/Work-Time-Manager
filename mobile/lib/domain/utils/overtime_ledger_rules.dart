import 'overtime_balance_calculator.dart' show TargetPeriod;
import 'report_calculator.dart' show ReportSettings;

/// Soll-Historie des Saldos (#536, Plan 1.5, F3), Port von Backend
/// `OvertimeLedgerRules.ApplyTargetChange` (Web `applyTargetChange`), für den
/// Gast-Modus.
///
/// Neue Wochenstunden/Arbeitstage gelten ab [from] (vor dem Stichtag
/// [startDate]: ab dem Stichtag). Einträge ab diesem Tag fallen weg; gleiche
/// Werte wie der davor gültige Eintrag ergeben keinen neuen Eintrag.
/// Arbeitstage werden sortiert. Ergebnis aufsteigend nach `from`; rein, ohne
/// Seiteneffekt. Kalendertage sind lokale Mitternacht.
List<TargetPeriod> applyTargetChange(
  List<TargetPeriod> history,
  DateTime startDate,
  DateTime from,
  ReportSettings settings,
) {
  final start = _dayOf(startDate);
  final day = _dayOf(from);
  final effective = day.isBefore(start) ? start : day;
  final kept = history.where((p) => _dayOf(p.from).isBefore(effective)).toList()
    ..sort((a, b) => a.from.compareTo(b.from));
  final period = TargetPeriod(
    from: effective,
    settings: ReportSettings(
      weeklyTargetHours: settings.weeklyTargetHours,
      workdays: [...settings.workdays]..sort(),
    ),
  );
  if (kept.isEmpty || !_sameTarget(kept.last.settings, period.settings)) {
    kept.add(period);
  }
  return kept;
}

bool _sameTarget(ReportSettings a, ReportSettings b) {
  final x = [...a.workdays]..sort();
  final y = [...b.workdays]..sort();
  if (a.weeklyTargetHours != b.weeklyTargetHours || x.length != y.length) {
    return false;
  }
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) return false;
  }
  return true;
}

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// Differenz von [balance] zum Zielwert [target] für „Saldo anpassen“
/// (#536, M4), Port von Backend `OvertimeLedgerRules.DifferenceToTarget`:
/// kaufmännisch auf ganze Minuten (.5 von der Null weg), ganzzahlig
/// gerechnet. Nur für den Gast-Ledger; angemeldet rechnet das Backend.
Duration differenceToTarget(Duration target, Duration balance) {
  const minuteMs = Duration.millisecondsPerMinute;
  final diff = target.inMilliseconds - balance.inMilliseconds;
  var minutes = diff ~/ minuteMs;
  final rest = diff.remainder(minuteMs);
  if (rest.abs() * 2 >= minuteMs) minutes += diff.isNegative ? -1 : 1;
  return Duration(minutes: minutes);
}

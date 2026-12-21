/// Gleitzeit-Saldo für den Gast-Modus (#536, Entscheidung 7).
///
/// Port von `OvertimeBalanceCalculator` im Backend (`Calculate`, `Activate`,
/// `DayOvertimeMs`, `SettingsAt`); das Backend ist kanonisch. Abgesichert über
/// die gemeinsamen Testfälle `testdata/report-parity/cases.json` (Abschnitte
/// `cases` mit `ledger`, `balanceCases`, `activation`;
/// `test/domain/utils/overtime_balance_parity_tz_test.dart`).
///
/// `Saldo(R) = Startwert + Σ Tagesüberstunden(S ≤ d ≤ R) + Σ Korrekturen(S ≤ Datum ≤ R)`.
///
/// Tagesüberstunden je Kalendertag (Tag aus [entryDay], nie aus einer Zone):
/// - Gezählt werden Arbeitseinträge mit Start **und** Ende. Ein Arbeitseintrag
///   ohne Ende zählt nicht (auch nicht seine Pausen und manuellen
///   Überstunden); mit Start steht sein Tag in `openEntryDates`. Ohne Start
///   zählt er ebenfalls nicht und ist nicht „offen“.
/// - Abwesenheit (Urlaub/Krank/Feiertag): Der Tag zählt **einmal** mit dem
///   Tagessoll als geleistet und als Soll, auch an einem freien Tag; manuelle
///   Überstunden jedes Abwesenheitseintrags zählen.
/// - Arbeit: Summe netto (brutto − abgeschlossene Pausen) der gezählten
///   Einträge, je Tag nicht bei 0 gekappt, plus manuelle Überstunden.
/// - Soll: Tagessoll ([reportDailyTarget]), wenn der Tag eine Abwesenheit hat
///   oder gezählte Arbeit an einem Vertrags-Wochentag; sonst 0. Tage ohne
///   Eintrag erzeugen kein Soll. Es gilt der Eintrag der Soll-Historie an
///   diesem Tag ([overtimeSettingsAt]).
///
/// Reine Dart-Funktionen ohne Uhr. Kalendertage sind lokale Mitternacht
/// (wie [entryDay]); Dauern sind ganze Millisekunden wie im Backend.
/// Nur die Rechnung; Ablage und Verdrahtung im Gast-Modus folgen gesondert.
library;

import 'package:timezone/timezone.dart' as tz;

import '../entities/work_entry_entity.dart';
import 'entry_day.dart';
import 'report_calculator.dart';

/// Korrekturbuchung (Backend `OvertimeCorrection`); [amount] darf negativ sein.
/// [createdAt] nur für die Anzeige der Liste (#536, M4), nicht für die
/// Rechnung.
class OvertimeCorrection {
  final String id;
  final DateTime date;
  final Duration amount;
  final String? note;
  final DateTime? createdAt;

  const OvertimeCorrection({
    required this.id,
    required this.date,
    required this.amount,
    this.note,
    this.createdAt,
  });
}

/// Eintrag der Soll-Historie (Backend `TargetPeriod`): gilt ab [from] bis zum
/// nächsten Eintrag.
class TargetPeriod {
  final DateTime from;
  final ReportSettings settings;

  const TargetPeriod({required this.from, required this.settings});
}

/// Eingaben des Saldos (Backend `OvertimeLedger`): Stichtag, Startwert,
/// Korrekturen, Soll-Historie.
class OvertimeLedger {
  final DateTime startDate;
  final Duration startBalance;
  final List<OvertimeCorrection> corrections;
  final List<TargetPeriod> targetHistory;

  const OvertimeLedger({
    required this.startDate,
    required this.startBalance,
    this.corrections = const [],
    this.targetHistory = const [],
  });
}

/// Saldo-Verlauf eines Kalendermonats (Backend `OvertimeBalanceMonth`);
/// [month] ist der Monatserste, [endBalance] der Stand am Monatsende bzw. am
/// Bezugstag.
class OvertimeBalanceMonth {
  final DateTime month;
  final Duration overtime;
  final Duration corrections;
  final Duration endBalance;

  const OvertimeBalanceMonth({
    required this.month,
    required this.overtime,
    required this.corrections,
    required this.endBalance,
  });
}

/// Ergebnis von [calculateOvertimeBalance] (Backend `OvertimeBalanceResult`).
class OvertimeBalanceResult {
  final DateTime date;
  final Duration balance;
  final Duration referenceDay;
  final DateTime startDate;
  final Duration startBalance;
  final Duration corrections;
  final List<DateTime> openEntryDates;
  final List<OvertimeBalanceMonth> months;

  /// Spätestes `workEnd` der gezählten Arbeitseinträge, sonst `null`.
  final DateTime? lastCountedWorkEnd;

  const OvertimeBalanceResult({
    required this.date,
    required this.balance,
    required this.referenceDay,
    required this.startDate,
    required this.startBalance,
    required this.corrections,
    required this.openEntryDates,
    required this.months,
    required this.lastCountedWorkEnd,
  });
}

/// Startwert bei der Umstellung (Backend `OvertimeActivation`, Plan 2.4).
class OvertimeActivation {
  final DateTime startDate;
  final int startMinutes;

  /// `startMinutes − legacyMinutes`.
  final int startAdjustmentMinutes;

  /// Der alte Saldo enthielt den Umstellungstag schon.
  final bool referenceDayIncluded;

  const OvertimeActivation({
    required this.startDate,
    required this.startMinutes,
    required this.startAdjustmentMinutes,
    required this.referenceDayIncluded,
  });
}

const int _minuteMs = 60000;

/// Saldo am Ende von [referenceDate] (Backend `Calculate`). [entries] muss
/// mindestens den Stichtag bis [referenceDate] abdecken (weitere werden
/// ignoriert; mehrere Einträge desselben Tags sind erlaubt).
/// [currentSettings] gilt nur, wenn die Soll-Historie leer ist. Liegt der
/// Bezugstag vor dem Stichtag, ist der Saldo der Startwert (ohne Monate).
OvertimeBalanceResult calculateOvertimeBalance(
  List<WorkEntryEntity> entries,
  OvertimeLedger ledger,
  DateTime referenceDate,
  ReportSettings currentSettings,
) {
  final start = _dayOf(ledger.startDate);
  final ref = _dayOf(referenceDate);

  final byDay = <DateTime, List<WorkEntryEntity>>{};
  for (final e in entries) {
    final d = entryDay(e);
    if (d.isBefore(start) || d.isAfter(ref)) continue;
    (byDay[d] ??= []).add(e);
  }

  final dayOvertime = <DateTime, int>{
    for (final MapEntry(key: d, value: list) in byDay.entries)
      d: overtimeDayMs(list, d,
          overtimeSettingsAt(ledger.targetHistory, d, currentSettings)),
  };
  final corrections = [
    for (final c in ledger.corrections)
      if (!_dayOf(c.date).isBefore(start) && !_dayOf(c.date).isAfter(ref)) c,
  ];

  final months = <OvertimeBalanceMonth>[];
  var running = ledger.startBalance.inMilliseconds;
  if (!ref.isBefore(start)) {
    for (var m = DateTime(start.year, start.month);
        !m.isAfter(ref);
        m = DateTime(m.year, m.month + 1)) {
      var overtime = 0;
      dayOvertime.forEach((d, ms) {
        if (_sameMonth(d, m)) overtime += ms;
      });
      var corrected = 0;
      for (final c in corrections) {
        if (_sameMonth(c.date, m)) corrected += c.amount.inMilliseconds;
      }
      running += overtime + corrected;
      months.add(OvertimeBalanceMonth(
        month: m,
        overtime: Duration(milliseconds: overtime),
        corrections: Duration(milliseconds: corrected),
        endBalance: Duration(milliseconds: running),
      ));
    }
  }

  DateTime? lastEnd;
  for (final list in byDay.values) {
    for (final e in list.where(_isClosedWork)) {
      if (lastEnd == null || e.workEnd!.isAfter(lastEnd)) lastEnd = e.workEnd;
    }
  }

  final openDates = [
    for (final MapEntry(key: d, value: list) in byDay.entries)
      if (list.any(_isOpenWork)) d,
  ]..sort();

  return OvertimeBalanceResult(
    date: ref,
    balance: Duration(milliseconds: running),
    referenceDay: Duration(milliseconds: dayOvertime[ref] ?? 0),
    startDate: start,
    startBalance: ledger.startBalance,
    corrections: Duration(
        milliseconds:
            corrections.fold(0, (s, c) => s + c.amount.inMilliseconds)),
    openEntryDates: openDates,
    months: months,
    lastCountedWorkEnd: lastEnd,
  );
}

/// Startwert bei der Umstellung am Bezugstag [activationDate] (Backend
/// `Activate`, Plan 2.4). Stichtag = Bezugstag. Hat der alte Saldo den Tag
/// schon enthalten ([legacyLastUpdated] liegt in [location] auf dem Bezugstag,
/// der Tag hat abgeschlossene Arbeit und jedes ihrer Enden liegt ≤
/// [legacyLastUpdated]), wird der Tagesanteil nach der neuen Regel abgezogen,
/// sonst bleibt der alte Saldo. Ergebnis kaufmännisch auf ganze Minuten (.5
/// von der Null weg, exakt in ganzen ms wie das Backend mit `decimal`).
///
/// [legacyMinutes] `null` = kein gespeicherter Saldo (0). [location] `null` =
/// Gerätezone (`DateTime.toLocal()`), wie der Gast-Modus `lastUpdated`
/// gespeichert hat. [settings] = Einstellungen bei der Umstellung.
OvertimeActivation activateOvertimeLedger(
  List<WorkEntryEntity> entries, {
  required int? legacyMinutes,
  required DateTime? legacyLastUpdated,
  required DateTime activationDate,
  required ReportSettings settings,
  tz.Location? location,
}) {
  final legacy = legacyMinutes ?? 0;
  final day = _dayOf(activationDate);
  final dayEntries = entries.where((e) => entryDay(e) == day).toList();
  final closedWork = dayEntries.where(_isClosedWork).toList();

  var included = false;
  final l = legacyLastUpdated;
  if (l != null && closedWork.isNotEmpty) {
    final local =
        location == null ? l.toLocal() : tz.TZDateTime.from(l, location);
    included = local.year == day.year &&
        local.month == day.month &&
        local.day == day.day &&
        closedWork.every((e) => !e.workEnd!.isAfter(l));
  }

  final startMs = legacy * _minuteMs -
      (included ? overtimeDayMs(dayEntries, day, settings) : 0);
  final startMinutes = _roundMinutesAwayFromZero(startMs);
  return OvertimeActivation(
    startDate: day,
    startMinutes: startMinutes,
    startAdjustmentMinutes: startMinutes - legacy,
    referenceDayIncluded: included,
  );
}

/// Überstunden eines Kalendertags in ms nach der Saldo-Regel (Backend
/// `DayOvertimeMs`). [dayEntries] sind alle Einträge dieses Tags, [settings]
/// die an diesem Tag gültigen Einstellungen.
int overtimeDayMs(
  Iterable<WorkEntryEntity> dayEntries,
  DateTime day,
  ReportSettings settings,
) {
  final daily = reportDailyTarget(settings).inMilliseconds;
  final list = dayEntries.toList();
  final absences = list.where((e) => e.type != WorkEntryType.work).toList();
  final work = list.where(_isClosedWork).toList();

  final hasAbsence = absences.isNotEmpty;
  final target = hasAbsence ||
          (work.isNotEmpty && settings.workdays.contains(_dayOf(day).weekday))
      ? daily
      : 0;
  var net = 0;
  for (final e in work) {
    net +=
        e.workEnd!.difference(e.workStart!).inMilliseconds - _closedBreakMs(e);
  }
  var manual = 0;
  for (final e in [...absences, ...work]) {
    manual += (e.manualOvertime ?? Duration.zero).inMilliseconds;
  }

  return (hasAbsence ? daily : 0) + net - target + manual;
}

/// Einstellungen für das Soll an [day] (Backend `SettingsAt`): der jüngste
/// Eintrag der Soll-Historie mit `from ≤ day`; liegt der Tag vor dem ersten
/// Eintrag, der früheste; ohne Historie [fallback].
ReportSettings overtimeSettingsAt(
  List<TargetPeriod> history,
  DateTime day,
  ReportSettings fallback,
) {
  if (history.isEmpty) return fallback;
  final d = _dayOf(day);
  // Stabil sortieren wie `OrderBy` im Backend.
  final indexed = history.indexed.toList()
    ..sort((a, b) {
      final c = _dayOf(a.$2.from).compareTo(_dayOf(b.$2.from));
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  final ordered = [for (final (_, p) in indexed) p];
  TargetPeriod? period;
  for (final p in ordered) {
    if (!_dayOf(p.from).isAfter(d)) period = p;
  }
  return (period ?? ordered.first).settings;
}

bool _isClosedWork(WorkEntryEntity e) =>
    e.type == WorkEntryType.work && e.workStart != null && e.workEnd != null;

bool _isOpenWork(WorkEntryEntity e) =>
    e.type == WorkEntryType.work && e.workStart != null && e.workEnd == null;

/// Abgeschlossene Pausen (`BreakEntity.duration` ist ohne Ende 0).
int _closedBreakMs(WorkEntryEntity e) =>
    e.breaks.fold(0, (s, b) => s + b.duration.inMilliseconds);

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

bool _sameMonth(DateTime d, DateTime monthStart) =>
    d.year == monthStart.year && d.month == monthStart.month;

/// `Math.Round((decimal)ms / 60000, MidpointRounding.AwayFromZero)` in ganzen
/// Zahlen (kein Gleitkomma).
int _roundMinutesAwayFromZero(int ms) {
  final q = (ms.abs() + _minuteMs ~/ 2) ~/ _minuteMs;
  return ms < 0 ? -q : q;
}

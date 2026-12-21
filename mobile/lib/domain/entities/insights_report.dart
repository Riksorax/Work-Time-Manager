import 'package:equatable/equatable.dart';

/// Arbeitszeit-Insights über drei Kalendermonate (#134, #537), Abbild von
/// `InsightsReportDto`. Das Backend rechnet
/// (`GET /api/reports/insights/{y}/{m}/{d}?tz=`), die App stellt nur dar
/// (#598: keine lokale Rechnung mehr).
class InsightsReport extends Equatable {
  /// Erster und letzter Kalendertag des Fensters (lokale Mitternacht).
  final DateTime from;
  final DateTime to;

  /// Tagessoll aus Wochenstunden und Arbeitstagen.
  final Duration dailyTarget;

  final List<WeekdayAverage> weekdayAverages;
  final BurnoutStatus burnoutStatus;

  /// Schwelle der Serien-Warnung in Tagen.
  final int warningThresholdDays;
  final List<StartTimeBucket> heatmap;

  const InsightsReport({
    required this.from,
    required this.to,
    required this.dailyTarget,
    required this.weekdayAverages,
    required this.burnoutStatus,
    required this.warningThresholdDays,
    required this.heatmap,
  });

  @override
  List<Object?> get props => [
        from,
        to,
        dailyTarget,
        weekdayAverages,
        burnoutStatus,
        warningThresholdDays,
        heatmap,
      ];
}

/// Durchschnittliche effektive Arbeitszeit an einem Wochentag sowie die
/// Abweichung vom Durchschnitt aller Wochentage. Siehe #134.
class WeekdayAverage {
  /// ISO-Wochentag (1 = Montag ... 7 = Sonntag).
  final int weekday;
  final Duration averageWorkDuration;
  final Duration deviationFromOverallAverage;
  final int sampleCount;

  const WeekdayAverage({
    required this.weekday,
    required this.averageWorkDuration,
    required this.deviationFromOverallAverage,
    required this.sampleCount,
  });
}

/// Ergebnis der Burnout-Streak-Erkennung (siehe #134).
class BurnoutStatus {
  /// Anzahl aufeinanderfolgender vertraglicher Arbeitstage mit
  /// Soll-Überschreitung, endend am letzten Tag im ausgewerteten Zeitraum.
  final int currentStreak;

  /// Längste im Zeitraum aufgetretene Serie.
  final int longestStreak;

  /// `true`, wenn [currentStreak] den Warnschwellwert erreicht/überschreitet.
  final bool isWarning;

  const BurnoutStatus({
    required this.currentStreak,
    required this.longestStreak,
    required this.isWarning,
  });
}

/// Ein Zeit-Bucket der Produktivitäts-Heatmap (siehe #134).
class StartTimeBucket {
  /// Stunde des Arbeitsbeginns (0-23).
  final int startHour;

  /// Durchschnittliche Abweichung der effektiven Arbeitszeit vom Tages-Soll
  /// für Einträge, die in dieser Stunde begonnen haben.
  final Duration averageOvertime;
  final int sampleCount;

  const StartTimeBucket({
    required this.startHour,
    required this.averageOvertime,
    required this.sampleCount,
  });
}

/// Anzahl der Kalendermonate des Insights-Fensters (#134, #537).
const int insightsMonthCount = 3;

/// Fenster der Insights zum Bezugstag [today] (#537, wie das Backend): erster
/// Tag des Monats zwei Monate vor dem Bezugsmonat bis Monatsletzter des
/// Bezugsmonats (ganze Monate), jeweils lokale Mitternacht.
({DateTime from, DateTime to}) insightsWindow(DateTime today) => (
      from: DateTime(today.year, today.month - (insightsMonthCount - 1), 1),
      to: DateTime(today.year, today.month + 1, 0),
    );

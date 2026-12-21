import '../utils/overtime_balance_calculator.dart' show OvertimeBalanceMonth;

/// Saldo-Modus eines Profils (#536, Plan 1.2): `legacy` = der Client schreibt
/// den Saldo wie bisher (`PUT /api/overtime`, Heuristik mit `lastUpdated`),
/// `ledger` = das Backend rechnet den Saldo bei jedem Abruf, der Client
/// schreibt keinen Saldo und rechnet nur den laufenden Tag live dazu.
enum OvertimeMode { legacy, ledger }

/// Saldo mit Stand und Verlauf zum Bezugstag [date] (Antwort von
/// `GET /api/overtime/balance`, Backend `OvertimeBalanceDto`, #536).
///
/// Kalendertage ([date], [startDate], [openEntryDates], `months[].month`)
/// sind lokale Mitternacht. Im Modus [OvertimeMode.legacy] ist [balance] der
/// gespeicherte Saldo (`overtime/balance`), [referenceDay] 0, die
/// Ledger-Felder sind leer und [lastUpdated] trägt das Datum der letzten
/// Speicherung. Im Modus [OvertimeMode.ledger] ist [balance] der Saldo am
/// Ende von [date] (abgeschlossene Tage bis einschließlich [date] plus
/// Korrekturen), [referenceDay] der Beitrag von [date] selbst (0 bei offenem
/// oder fehlendem Eintrag) und [lastUpdated] `null`.
class OvertimeBalance {
  final OvertimeMode mode;
  final DateTime date;
  final Duration balance;
  final Duration referenceDay;
  final DateTime? startDate;
  final Duration? startBalance;
  final Duration corrections;
  final List<DateTime> openEntryDates;
  final List<OvertimeBalanceMonth> months;
  final DateTime? lastUpdated;

  /// Zeitpunkt des Abrufs; nur beim gemerkten Stand (#573) gesetzt.
  final DateTime? fetchedAt;

  const OvertimeBalance({
    required this.mode,
    required this.date,
    required this.balance,
    this.referenceDay = Duration.zero,
    this.startDate,
    this.startBalance,
    this.corrections = Duration.zero,
    this.openEntryDates = const [],
    this.months = const [],
    this.lastUpdated,
    this.fetchedAt,
  });

  /// Modus `legacy` aus gespeichertem Saldo und `lastUpdated` (wie das
  /// Backend ohne Umstellung, Web `legacyBalance`).
  factory OvertimeBalance.legacy({
    required DateTime date,
    required Duration balance,
    DateTime? lastUpdated,
  }) =>
      OvertimeBalance(
        mode: OvertimeMode.legacy,
        date: DateTime(date.year, date.month, date.day),
        balance: balance,
        lastUpdated: lastUpdated,
      );

  bool get isLedger => mode == OvertimeMode.ledger;

  /// Basis für die Live-Rechnung im Dashboard (Plan 2.3, R2): Saldo ohne den
  /// Beitrag des angezeigten Tags [shownDay]; der Tag selbst kommt live dazu.
  Duration ledgerBase(DateTime shownDay) {
    final d = DateTime(shownDay.year, shownDay.month, shownDay.day);
    return d == date ? balance - referenceDay : balance;
  }

  OvertimeBalance withFetchedAt(DateTime at) => OvertimeBalance(
        mode: mode,
        date: date,
        balance: balance,
        referenceDay: referenceDay,
        startDate: startDate,
        startBalance: startBalance,
        corrections: corrections,
        openEntryDates: openEntryDates,
        months: months,
        lastUpdated: lastUpdated,
        fetchedAt: at,
      );
}

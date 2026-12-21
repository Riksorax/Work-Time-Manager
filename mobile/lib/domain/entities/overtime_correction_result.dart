import '../utils/overtime_balance_calculator.dart' show OvertimeCorrection;
import 'overtime_balance.dart';

export '../utils/overtime_balance_calculator.dart' show OvertimeCorrection;

/// Ergebnis von „Saldo anpassen“ im Modus ledger (#536, M4; Backend
/// `OvertimeCorrectionResultDto`): die gebuchte Korrektur (`null`, wenn die
/// Differenz zum Zielwert 0 war und nichts gebucht wurde) und der Saldo zum
/// Buchungstag nach der Buchung.
class OvertimeCorrectionResult {
  final OvertimeCorrection? correction;
  final OvertimeBalance balance;

  const OvertimeCorrectionResult({this.correction, required this.balance});

  /// Differenz 0: der Saldo hatte schon den Zielwert.
  bool get unchanged => correction == null;
}

/// Fachlicher Fehler einer Korrekturbuchung (#536, M4) mit dem `code` der
/// Problem-Details des Backends (bzw. derselben Prüfung im Gast-Ledger) und
/// dem betroffenen Feld (`targetBalanceMs`, `note`, … oder `null`).
class OvertimeCorrectionException implements Exception {
  const OvertimeCorrectionException(this.code, {this.field});

  final String code;
  final String? field;

  static const invalidDate = 'invalid_date';
  static const invalidAmount = 'invalid_amount';
  static const invalidNote = 'invalid_note';
  static const beforeStart = 'before_start';
  static const tooManyCorrections = 'too_many_corrections';
  static const concurrentUpdate = 'concurrent_update';
  static const ledgerInactive = 'ledger_inactive';
  static const notFound = 'not_found';

  @override
  String toString() => 'OvertimeCorrectionException($code)';
}

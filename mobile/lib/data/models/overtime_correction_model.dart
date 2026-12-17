import '../../domain/entities/overtime_correction_result.dart';
import '../../domain/utils/entry_day.dart';
import 'overtime_balance_model.dart';

/// Lesegrenze für `OvertimeCorrectionDto` (#536, M4): `date` als
/// `yyyy-MM-dd` wird lokale Mitternacht (nie über `toLocal()`, #418),
/// `createdAt` ein lokaler Zeitpunkt. Ungültige Einträge (ohne `id` oder
/// Tag) liefern `null` und werden übersprungen.
OvertimeCorrection? overtimeCorrectionFromJson(Object? json) {
  if (json is! Map) return null;
  final id = json['id'];
  final rawDate = json['date'];
  final date = rawDate is String ? localDateFromEntryId(rawDate) : null;
  if (id is! String || id.isEmpty || date == null) return null;
  final amount = json['amountMs'];
  final note = json['note'];
  final createdAt = json['createdAt'];
  return OvertimeCorrection(
    id: id,
    date: date,
    amount: Duration(milliseconds: amount is num ? amount.round() : 0),
    note: note is String && note.isNotEmpty ? note : null,
    createdAt:
        createdAt is String ? DateTime.tryParse(createdAt)?.toLocal() : null,
  );
}

/// Liste aus `GET /api/overtime/corrections` (Reihenfolge des Backends).
List<OvertimeCorrection> overtimeCorrectionsFromJson(Object? json) => [
      if (json is List)
        for (final item in json)
          if (overtimeCorrectionFromJson(item) case final c?) c,
    ];

/// Antwort von `POST /api/overtime/corrections` (`{ correction, balance }`);
/// [requestedDate] ist der gesendete Buchungstag.
OvertimeCorrectionResult overtimeCorrectionResultFromJson(
    Map<String, dynamic> json,
    {required DateTime requestedDate}) {
  final balance = json['balance'];
  return OvertimeCorrectionResult(
    correction: overtimeCorrectionFromJson(json['correction']),
    balance: overtimeBalanceFromJson(
        balance is Map<String, dynamic> ? balance : const {},
        requestedDate: requestedDate),
  );
}

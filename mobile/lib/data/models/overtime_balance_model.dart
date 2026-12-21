import '../../domain/entities/overtime_balance.dart';
import '../../domain/utils/entry_day.dart';
import '../../domain/utils/overtime_balance_calculator.dart'
    show OvertimeBalanceMonth;

/// Lesegrenze für `GET /api/overtime/balance` (#536, Backend
/// `OvertimeBalanceDto`) und für den gemerkten Stand (#573, gleiche Form plus
/// `fetchedAt`).
///
/// Kalendertage kommen als `yyyy-MM-dd` und werden zu lokaler Mitternacht
/// (nie über `DateTime.parse(...).toLocal()`, sonst landet der Tag westlich
/// von UTC am Vortag, #418). Unbekannter Modus = `legacy`, fehlende Listen =
/// leer, fehlende Beträge = 0. [requestedDate] gilt, wenn `date` fehlt oder
/// ungültig ist.
OvertimeBalance overtimeBalanceFromJson(Map<String, dynamic> json,
    {required DateTime requestedDate}) {
  final mode =
      json['mode'] == 'ledger' ? OvertimeMode.ledger : OvertimeMode.legacy;
  final date = _day(json['date']) ??
      DateTime(requestedDate.year, requestedDate.month, requestedDate.day);
  final months = <OvertimeBalanceMonth>[];
  final rawMonths = json['months'];
  if (rawMonths is List) {
    for (final m in rawMonths) {
      if (m is! Map) continue;
      final month = _month(m['month']);
      if (month == null) continue;
      months.add(OvertimeBalanceMonth(
        month: month,
        overtime: _ms(m['overtimeMs']),
        corrections: _ms(m['correctionsMs']),
        endBalance: _ms(m['endBalanceMs']),
      ));
    }
  }
  final openDates = <DateTime>[];
  final rawOpen = json['openEntryDates'];
  if (rawOpen is List) {
    for (final d in rawOpen) {
      final day = _day(d);
      if (day != null) openDates.add(day);
    }
  }
  final rawLastUpdated = json['lastUpdated'];
  final rawFetchedAt = json['fetchedAt'];
  return OvertimeBalance(
    mode: mode,
    date: date,
    balance: _ms(json['balanceMs']),
    referenceDay: _ms(json['referenceDayMs']),
    startDate: _day(json['startDate']),
    startBalance:
        json['startBalanceMs'] == null ? null : _ms(json['startBalanceMs']),
    corrections: _ms(json['correctionsMs']),
    openEntryDates: openDates,
    months: months,
    lastUpdated: rawLastUpdated is String
        ? DateTime.tryParse(rawLastUpdated)?.toLocal()
        : null,
    fetchedAt: rawFetchedAt is String
        ? DateTime.tryParse(rawFetchedAt)?.toLocal()
        : null,
  );
}

/// Gegenstück zu [overtimeBalanceFromJson] für den gemerkten Stand (#573).
Map<String, dynamic> overtimeBalanceToJson(OvertimeBalance b) => {
      'mode': b.mode.name,
      'date': localDayKey(b.date),
      'balanceMs': b.balance.inMilliseconds,
      'referenceDayMs': b.referenceDay.inMilliseconds,
      'startDate': b.startDate == null ? null : localDayKey(b.startDate!),
      'startBalanceMs': b.startBalance?.inMilliseconds,
      'correctionsMs': b.corrections.inMilliseconds,
      'openEntryDates': [for (final d in b.openEntryDates) localDayKey(d)],
      'months': [
        for (final m in b.months)
          {
            'month': '${m.month.year.toString().padLeft(4, '0')}-'
                '${m.month.month.toString().padLeft(2, '0')}',
            'overtimeMs': m.overtime.inMilliseconds,
            'correctionsMs': m.corrections.inMilliseconds,
            'endBalanceMs': m.endBalance.inMilliseconds,
          }
      ],
      'lastUpdated': b.lastUpdated?.toUtc().toIso8601String(),
      'fetchedAt': b.fetchedAt?.toUtc().toIso8601String(),
    };

Duration _ms(Object? v) => Duration(milliseconds: v is num ? v.round() : 0);

final _dayPattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final _monthPattern = RegExp(r'^(\d{4})-(\d{2})$');

DateTime? _day(Object? v) {
  if (v is! String) return null;
  final m = _dayPattern.firstMatch(v);
  if (m == null) return null;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final date = DateTime(y, mo, d);
  // Ungültige Tage (2027-02-30) nicht still verschieben.
  if (date.year != y || date.month != mo || date.day != d) return null;
  return date;
}

DateTime? _month(Object? v) {
  if (v is! String) return null;
  final m = _monthPattern.firstMatch(v);
  if (m == null) return null;
  final mo = int.parse(m[2]!);
  if (mo < 1 || mo > 12) return null;
  return DateTime(int.parse(m[1]!), mo);
}

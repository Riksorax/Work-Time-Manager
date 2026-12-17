import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/logger.dart';
import '../../domain/utils/entry_day.dart';
import '../../domain/utils/overtime_balance_calculator.dart';
import '../../domain/utils/overtime_ledger_rules.dart';
import '../../domain/utils/report_calculator.dart';

/// Fester Umstellungstag des Gast-Modus (#536, F10): ab diesem lokalen
/// Kalendertag rechnet der Gast mit dem Ledger (Web
/// `GUEST_LEDGER_START_DATE`).
final DateTime guestLedgerStartDate = DateTime(2027, 1, 1);

/// Korrekturbuchung im Gast-Ledger (Minuten statt ms, wie Web).
class GuestLedgerCorrection {
  final String id;
  final DateTime date;
  final int minutes;
  final String? note;
  final DateTime createdAt;

  const GuestLedgerCorrection({
    required this.id,
    required this.date,
    required this.minutes,
    this.note,
    required this.createdAt,
  });
}

/// Gast-Ledger (#536, Plan 2.6): Format angelehnt an `overtime/ledger` des
/// Backends und an Web `localStorage['overtime_ledger']`. Existiert er, ist
/// der Gast umgestellt.
class GuestLedgerDoc {
  final DateTime startDate;
  final int startMinutes;
  final DateTime? activatedAt;

  /// Alter lokaler Saldo bei der Umstellung (`null` = keiner gespeichert).
  final int? legacyMinutes;
  final DateTime? legacyLastUpdated;
  final int startAdjustmentMinutes;
  final List<GuestLedgerCorrection> corrections;
  final List<TargetPeriod> targetHistory;

  const GuestLedgerDoc({
    required this.startDate,
    required this.startMinutes,
    this.activatedAt,
    this.legacyMinutes,
    this.legacyLastUpdated,
    this.startAdjustmentMinutes = 0,
    this.corrections = const [],
    this.targetHistory = const [],
  });

  GuestLedgerDoc copyWith(
          {List<TargetPeriod>? targetHistory,
          List<GuestLedgerCorrection>? corrections}) =>
      GuestLedgerDoc(
        startDate: startDate,
        startMinutes: startMinutes,
        activatedAt: activatedAt,
        legacyMinutes: legacyMinutes,
        legacyLastUpdated: legacyLastUpdated,
        startAdjustmentMinutes: startAdjustmentMinutes,
        corrections: corrections ?? this.corrections,
        targetHistory: targetHistory ?? this.targetHistory,
      );

  /// Eingabe für [calculateOvertimeBalance] (Beträge in ms).
  OvertimeLedger toLedger() => OvertimeLedger(
        startDate: startDate,
        startBalance: Duration(minutes: startMinutes),
        corrections: [
          for (final c in corrections)
            OvertimeCorrection(
                id: c.id,
                date: c.date,
                amount: Duration(minutes: c.minutes),
                note: c.note),
        ],
        targetHistory: targetHistory,
      );
}

/// Ablage des Gast-Ledgers unter `local_overtime_ledger` (Gast-Schlüssel,
/// bleibt bei Kontolöschung stehen wie die anderen `local_*`-Schlüssel;
/// `DataSyncService` entfernt ihn nach der Übernahme). Nur Standard-Profil.
class GuestOvertimeLedgerStore {
  GuestOvertimeLedgerStore(this._prefs);

  static const key = 'local_overtime_ledger';

  final SharedPreferences _prefs;

  GuestLedgerDoc? read() {
    final raw = _prefs.getString(key);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final start = _day(json['startDate']);
      final startMinutes = json['startMinutes'];
      if (start == null || startMinutes is! num) return null;
      final rawCorrections = json['corrections'];
      final rawHistory = json['targetHistory'];
      return GuestLedgerDoc(
        startDate: start,
        startMinutes: startMinutes.round(),
        activatedAt: _instant(json['activatedAt']),
        legacyMinutes: (json['legacyMinutes'] as num?)?.round(),
        legacyLastUpdated: _instant(json['legacyLastUpdated']),
        startAdjustmentMinutes:
            (json['startAdjustmentMinutes'] as num?)?.round() ?? 0,
        corrections: [
          if (rawCorrections is List)
            for (final c in rawCorrections)
              if (c is Map && _day(c['date']) != null && c['minutes'] is num)
                GuestLedgerCorrection(
                  id: '${c['id']}',
                  date: _day(c['date'])!,
                  minutes: (c['minutes'] as num).round(),
                  note: c['note'] as String?,
                  createdAt: _instant(c['createdAt']) ?? start,
                ),
        ],
        targetHistory: [
          if (rawHistory is List)
            for (final p in rawHistory)
              if (p is Map &&
                  _day(p['from']) != null &&
                  p['weeklyTargetHours'] is num &&
                  p['workdays'] is List)
                TargetPeriod(
                  from: _day(p['from'])!,
                  settings: ReportSettings(
                    weeklyTargetHours:
                        (p['weeklyTargetHours'] as num).toDouble(),
                    workdays: [
                      for (final d in p['workdays'] as List)
                        if (d is num) d.toInt()
                    ],
                  ),
                ),
        ],
      );
    } catch (e) {
      logger.w('[GuestOvertimeLedger] Ablage unlesbar (${e.runtimeType})');
      return null;
    }
  }

  Future<void> write(GuestLedgerDoc doc) => _prefs.setString(
        key,
        jsonEncode({
          'version': 1,
          'startDate': localDayKey(doc.startDate),
          'startMinutes': doc.startMinutes,
          'activatedAt': doc.activatedAt?.toUtc().toIso8601String(),
          'legacyMinutes': doc.legacyMinutes,
          'legacyLastUpdated': doc.legacyLastUpdated?.toUtc().toIso8601String(),
          'startAdjustmentMinutes': doc.startAdjustmentMinutes,
          'corrections': [
            for (final c in doc.corrections)
              {
                'id': c.id,
                'date': localDayKey(c.date),
                'minutes': c.minutes,
                if (c.note != null) 'note': c.note,
                'createdAt': c.createdAt.toUtc().toIso8601String(),
              }
          ],
          'targetHistory': [
            for (final p in doc.targetHistory)
              {
                'from': localDayKey(p.from),
                'weeklyTargetHours': p.settings.weeklyTargetHours,
                'workdays': p.settings.workdays,
              }
          ],
        }),
      );

  Future<void> clear() => _prefs.remove(key);

  /// Soll-Historie des Gasts (Plan 1.5): ändert der Gast Wochenstunden oder
  /// Arbeitstage, gelten sie ab [from] (heutiger lokaler Kalendertag). Ohne
  /// Gast-Ledger (noch nicht umgestellt) ein No-op (Web
  /// `recordGuestTargetChange`).
  Future<void> recordTargetChange(
      ReportSettings settings, DateTime from) async {
    final doc = read();
    if (doc == null) return;
    await write(doc.copyWith(
        targetHistory: applyTargetChange(
            doc.targetHistory, doc.startDate, from, settings)));
  }
}

final _dayPattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

DateTime? _day(Object? v) {
  if (v is! String) return null;
  final m = _dayPattern.firstMatch(v);
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

DateTime? _instant(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

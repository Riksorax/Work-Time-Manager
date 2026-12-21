import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/logger.dart';
import '../../core/utils/network_error.dart';
import '../../domain/entities/overtime_freshness.dart';
import '../../domain/entities/work_entry_entity.dart';
import '../../domain/repositories/work_repository.dart';
import '../../domain/utils/entry_day.dart';
import '../datasources/remote/api_client.dart';
import '../models/work_entry_model.dart';

/// Offline-Speicher für die Arbeitseinträge eines angemeldeten Nutzers (#580,
/// Plan `server/thoughts/536-plan.md` Abschnitt 4).
///
/// Dekorator um das API-gestützte Repository im angemeldeten Zweig von
/// `HybridWorkRepositoryImpl`. **Online wird immer der Server gelesen**; das
/// Ergebnis landet zusätzlich im Speicher. Nur bei einem vorübergehenden
/// Netzwerkfehler ([isTransientNetworkError]) liefert ein Lesezugriff den
/// gemerkten Stand ([entriesFreshness] `cached`, [entriesFetchedAt]); ohne
/// gemerkten Stand wirft er den Fehler weiter (Fehlerzustand wie #573).
/// `NotSignedInException` und Serverfehler gehen immer weiter.
///
/// Gespeichert wird je Nutzer und Profil unter [keyFor] (SharedPreferences),
/// ein JSON-Objekt je Monat `yyyy-MM`:
///
/// ```json
/// { "2026-12": { "fetchedAt": "<ISO|null>", "readAt": "<ISO>",
///                "days": { "5": "<ISO>" }, "entries": [ <API-JSON> ] } }
/// ```
///
/// - `entries`: die Einträge im JSON der API (`ApiClient.entryToJson`),
///   gelesen über dieselbe Lesegrenze `ApiClient.entryFromJson` (#418).
/// - `fetchedAt`: Zeitpunkt, zu dem der **ganze** Monat geladen wurde;
///   `null`, solange nur einzelne Tage bekannt sind (dann liefert das
///   Monatslesen ohne Netz nichts).
/// - `days`: einzeln geladene oder geschriebene Tage mit Zeitpunkt; ein Tag
///   ohne Eintrag in `entries` ist bekannt leer.
/// - `readAt`: letzter Lesezugriff, bestimmt, welche Monate bleiben.
///
/// Höchstens [maxMonths] Monate: der aktuelle und der Vormonat (nach [clock])
/// bleiben immer, die übrigen Plätze bekommen die zuletzt gelesenen.
/// Nach erfolgreichem Speichern/Löschen zieht der Speicher den Tag nach
/// (Write-through). Kein Ablaufdatum: gelesen wird er nur ohne Netz.
class CachingWorkRepository implements WorkRepository {
  CachingWorkRepository({
    required WorkRepository inner,
    required SharedPreferences prefs,
    required String userId,
    String? profileId,
    DateTime Function()? clock,
  })  : _inner = inner,
        _prefs = prefs,
        _key = keyFor(userId: userId, profileId: profileId),
        _clock = clock ?? DateTime.now;

  /// Präfix der Schlüssel; steht in
  /// `LocalUserDataRepositoryImpl.userScopedKeyPrefixes` (#581) und wird
  /// beim Abmelden entfernt (F6).
  static const keyPrefix = 'work_entries_cache_';

  /// Höchstzahl gemerkter Monate je Nutzer und Profil.
  static const maxMonths = 3;

  /// `work_entries_cache_<uid>` (Standard-Profil) bzw.
  /// `work_entries_cache_<uid>_<profil>`.
  static String keyFor({required String userId, String? profileId}) {
    final profile =
        (profileId == null || profileId == 'default') ? '' : '_$profileId';
    return '$keyPrefix$userId$profile';
  }

  final WorkRepository _inner;
  final SharedPreferences _prefs;
  final String _key;
  final DateTime Function() _clock;

  OvertimeFreshness _freshness = OvertimeFreshness.current;
  DateTime? _fetchedAt;

  @override
  OvertimeFreshness get entriesFreshness => _freshness;

  @override
  DateTime? get entriesFetchedAt => _fetchedAt;

  void _markCurrent() {
    _freshness = OvertimeFreshness.current;
    _fetchedAt = null;
  }

  void _markCached(DateTime fetchedAt) {
    _freshness = OvertimeFreshness.cached;
    _fetchedAt = fetchedAt;
  }

  // ── Lesen ────────────────────────────────────────────────────────────────

  @override
  Future<WorkEntryEntity> getWorkEntry(DateTime date) async {
    final WorkEntryEntity entry;
    try {
      entry = await _inner.getWorkEntry(date);
    } catch (e) {
      if (!isTransientNetworkError(e)) rethrow;
      final cached = _cachedDay(date);
      if (cached == null) rethrow;
      logger
          .i('[CachingWorkRepository] Ohne Netz: Tag aus dem Offline-Speicher');
      _markCached(cached.fetchedAt);
      return cached.entry ?? WorkEntryModel.empty(date);
    }
    _markCurrent();
    _update((months, now) {
      final month = _month(months, _monthKey(date), now);
      _putDay(month, date.day, _isBlank(entry) ? null : entry, now);
    });
    return entry;
  }

  @override
  Future<List<WorkEntryEntity>> getWorkEntriesForMonth(
      int year, int month) async {
    final List<WorkEntryEntity> entries;
    final key = _monthKey(DateTime(year, month));
    try {
      entries = await _inner.getWorkEntriesForMonth(year, month);
    } catch (e) {
      if (!isTransientNetworkError(e)) rethrow;
      final cached = _cachedMonth(key);
      if (cached == null) rethrow;
      logger.i('[CachingWorkRepository] Ohne Netz: Monat aus dem '
          'Offline-Speicher');
      _markCached(cached.fetchedAt);
      return cached.entries;
    }
    _markCurrent();
    _update((months, now) {
      months[key] = {
        'fetchedAt': now.toUtc().toIso8601String(),
        'readAt': now.toUtc().toIso8601String(),
        'days': <String, dynamic>{},
        'entries': [for (final e in entries) ApiClient.entryToJson(e)],
      };
    });
    return entries;
  }

  // ── Schreiben (Write-through) ────────────────────────────────────────────

  @override
  Future<void> saveWorkEntry(WorkEntryEntity entry) async {
    await _inner.saveWorkEntry(entry);
    final day = entryDay(entry);
    _update((months, now) {
      final month = _month(months, _monthKey(day), now, read: false);
      // `workLocations: null` lässt die gespeicherten Orte unangetastet
      // (#526, wie das Backend): dann die gemerkten behalten.
      var stored = entry;
      if (entry.workLocations == null) {
        final previous = _entryOfDay(month, day.day);
        if (previous != null) {
          stored = entry.copyWith(workLocations: previous.workLocations);
        }
      }
      _putDay(month, day.day, stored, now);
    });
  }

  @override
  Future<void> deleteWorkEntry(String entryId) async {
    await _inner.deleteWorkEntry(entryId);
    final day = localDateFromEntryId(entryId);
    if (day == null) return;
    _update((months, now) {
      final month = _month(months, _monthKey(day), now, read: false);
      _putDay(month, day.day, null, now);
    });
  }

  // ── Speicher ─────────────────────────────────────────────────────────────

  static String _monthKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

  /// Ein Eintrag ohne Inhalt ist der Platzhalter für „kein Eintrag“ (das
  /// API-Repository liefert dann `WorkEntryModel.empty`).
  static bool _isBlank(WorkEntryEntity e) =>
      e.workStart == null &&
      e.workEnd == null &&
      e.breaks.isEmpty &&
      e.type == WorkEntryType.work &&
      e.manualOvertime == null &&
      (e.description == null || e.description!.isEmpty) &&
      !e.isHomeOffice &&
      (e.workLocations == null || e.workLocations!.isEmpty);

  Map<String, dynamic> _read() {
    final raw = _prefs.getString(_key);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (e) {
      logger.w('[CachingWorkRepository] Offline-Speicher unlesbar '
          '(${e.runtimeType}), wird neu angelegt');
    }
    return {};
  }

  /// Liest, ändert und schreibt den Speicher ohne `await` dazwischen (kein
  /// Wettlauf zweier Aufrufe). Fehler beim Speichern ändern das Ergebnis der
  /// eigentlichen Operation nicht.
  void _update(
      void Function(Map<String, dynamic> months, DateTime now) change) {
    try {
      final now = _clock();
      final months = _read();
      change(months, now);
      _evict(months, now);
      // SharedPreferences übernimmt den Wert sofort in den Speicher; das
      // Schreiben auf die Platte läuft im Hintergrund.
      _prefs.setString(_key, jsonEncode(months)).catchError((Object e) {
        logger.w('[CachingWorkRepository] Offline-Speicher nicht geschrieben '
            '(${e.runtimeType})');
        return false;
      });
    } catch (e) {
      logger.w('[CachingWorkRepository] Offline-Speicher nicht aktualisiert '
          '(${e.runtimeType})');
    }
  }

  Map<String, dynamic> _month(
      Map<String, dynamic> months, String key, DateTime now,
      {bool read = true}) {
    final existing = months[key];
    final month = existing is Map<String, dynamic>
        ? existing
        : <String, dynamic>{
            'fetchedAt': null,
            'readAt': now.toUtc().toIso8601String(),
            'days': <String, dynamic>{},
            'entries': <dynamic>[],
          };
    if (read) month['readAt'] = now.toUtc().toIso8601String();
    months[key] = month;
    return month;
  }

  static List<Map<String, dynamic>> _entriesJson(Map<String, dynamic> month) =>
      [
        for (final e in (month['entries'] as List<dynamic>? ?? const []))
          if (e is Map<String, dynamic>) e,
      ];

  static WorkEntryEntity? _entryOfDay(Map<String, dynamic> month, int day) {
    for (final json in _entriesJson(month)) {
      final entry = ApiClient.entryFromJson(json);
      if (entryDay(entry).day == day) return entry;
    }
    return null;
  }

  /// Setzt den Tag [day] im Monat auf [entry] (`null` = kein Eintrag) und
  /// merkt den Zeitpunkt.
  static void _putDay(Map<String, dynamic> month, int day,
      WorkEntryEntity? entry, DateTime now) {
    final entries = _entriesJson(month)
        .where((json) => entryDay(ApiClient.entryFromJson(json)).day != day)
        .toList();
    if (entry != null) entries.add(ApiClient.entryToJson(entry));
    month['entries'] = entries;
    final days = (month['days'] as Map<String, dynamic>?) ?? {};
    days['$day'] = now.toUtc().toIso8601String();
    month['days'] = days;
  }

  static DateTime? _parse(Object? iso) =>
      iso is String ? DateTime.tryParse(iso)?.toLocal() : null;

  _CachedDay? _cachedDay(DateTime date) {
    final month = _read()[_monthKey(date)];
    if (month is! Map<String, dynamic>) return null;
    final monthFetched = _parse(month['fetchedAt']);
    final dayFetched =
        _parse((month['days'] as Map<String, dynamic>?)?['${date.day}']);
    final DateTime fetchedAt;
    if (monthFetched == null && dayFetched == null) return null;
    if (monthFetched == null) {
      fetchedAt = dayFetched!;
    } else if (dayFetched == null) {
      fetchedAt = monthFetched;
    } else {
      fetchedAt = dayFetched.isAfter(monthFetched) ? dayFetched : monthFetched;
    }
    try {
      return _CachedDay(_entryOfDay(month, date.day), fetchedAt);
    } catch (e) {
      logger.w('[CachingWorkRepository] Gemerkter Tag unlesbar '
          '(${e.runtimeType})');
      return null;
    }
  }

  _CachedMonth? _cachedMonth(String key) {
    final month = _read()[key];
    if (month is! Map<String, dynamic>) return null;
    final fetchedAt = _parse(month['fetchedAt']);
    if (fetchedAt == null) return null;
    try {
      return _CachedMonth(
        [for (final json in _entriesJson(month)) ApiClient.entryFromJson(json)],
        fetchedAt,
      );
    } catch (e) {
      logger.w('[CachingWorkRepository] Gemerkter Monat unlesbar '
          '(${e.runtimeType})');
      return null;
    }
  }

  /// Behält höchstens [maxMonths] Monate: aktueller und Vormonat immer, dann
  /// die zuletzt gelesenen.
  void _evict(Map<String, dynamic> months, DateTime now) {
    if (months.length <= maxMonths) return;
    final protected = {
      _monthKey(now),
      _monthKey(DateTime(now.year, now.month - 1)),
    };
    final others = months.keys.where((k) => !protected.contains(k)).toList()
      ..sort((a, b) {
        final ra = _parse((months[a] as Map?)?['readAt']);
        final rb = _parse((months[b] as Map?)?['readAt']);
        if (ra == null && rb == null) return b.compareTo(a);
        if (ra == null) return 1;
        if (rb == null) return -1;
        return rb.compareTo(ra);
      });
    final keptProtected = months.keys.where(protected.contains).length;
    final free = maxMonths - keptProtected;
    for (final key in others.skip(free < 0 ? 0 : free)) {
      months.remove(key);
    }
  }
}

class _CachedDay {
  const _CachedDay(this.entry, this.fetchedAt);
  final WorkEntryEntity? entry;
  final DateTime fetchedAt;
}

class _CachedMonth {
  const _CachedMonth(this.entries, this.fetchedAt);
  final List<WorkEntryEntity> entries;
  final DateTime fetchedAt;
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/data/repositories/caching_work_repository.dart';
import 'package:flutter_work_time/domain/entities/overtime_freshness.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:flutter_work_time/domain/repositories/work_repository.dart';
import 'package:flutter_work_time/domain/utils/entry_day.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/api_backed_work_repository.dart';
import '../../support/timezone_guard.dart';

// #580/#418: Gemerkte Einträge gehen durch dieselbe Lesegrenze wie frische
// (`ApiClient.entryFromJson`). Unter Berlin, Los Angeles und Auckland bleibt
// der Kalendertag gleich, `date` ist die lokale Mitternacht und die Zeiten
// sind dieselben Zeitpunkte. Tage an Sommerzeit-Wechseln der drei Zonen.

/// Schaltet das API-Repository auf „ohne Netz“.
class _Switch implements WorkRepository {
  _Switch(this.inner);
  final WorkRepository inner;
  bool offline = false;

  void _check() {
    if (offline) throw const SocketException('offline');
  }

  @override
  Future<WorkEntryEntity> getWorkEntry(DateTime date) async {
    _check();
    return inner.getWorkEntry(date);
  }

  @override
  Future<List<WorkEntryEntity>> getWorkEntriesForMonth(
      int year, int month) async {
    _check();
    return inner.getWorkEntriesForMonth(year, month);
  }

  @override
  Future<void> saveWorkEntry(WorkEntryEntity entry) async {
    _check();
    return inner.saveWorkEntry(entry);
  }

  @override
  Future<void> deleteWorkEntry(String entryId) async {
    _check();
    return inner.deleteWorkEntry(entryId);
  }

  @override
  OvertimeFreshness get entriesFreshness => OvertimeFreshness.current;

  @override
  DateTime? get entriesFetchedAt => null;
}

void main() {
  registerTimezoneCanary();

  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  CachingWorkRepository cache(_Switch api) => CachingWorkRepository(
        inner: api,
        prefs: prefs,
        userId: 'u',
        clock: () => DateTime(2026, 4, 6, 12),
      );

  void expectSameEntry(WorkEntryEntity a, WorkEntryEntity b) {
    expect(a.id, b.id);
    expect(a.date, b.date);
    expect(entryDay(a), entryDay(b));
    expect(a.workStart, b.workStart);
    expect(a.workEnd, b.workEnd);
    expect(a.breaks.map((x) => (x.start, x.end)),
        b.breaks.map((x) => (x.start, x.end)));
  }

  // Berlin 29.03. (Sommerzeit), Auckland 05.04. (Ende der Sommerzeit), dazu
  // ein Monatserster (westlich von UTC sonst der Vortag).
  for (final (id, start, end) in [
    ('2026-03-29', '2026-03-29T06:30:00.000Z', '2026-03-29T15:00:00.000Z'),
    ('2026-03-01', '2026-03-01T07:00:00.000Z', '2026-03-01T16:00:00.000Z'),
  ]) {
    test('Monat offline: $id bleibt am Kalendertag, Zeiten unverändert',
        () async {
      final backend = ApiBackedWork();
      backend.backend.seed(id, workStart: start, workEnd: end, breaks: [
        {
          'id': 'b1',
          'name': 'Pause',
          'start': '${id}T10:00:00.000Z',
          'end': '${id}T10:30:00.000Z',
          'isAutomatic': false,
        },
      ]);
      final api = _Switch(backend.repository);
      final online = await cache(api).getWorkEntriesForMonth(2026, 3);
      api.offline = true;
      final r = cache(api);
      final offline = await r.getWorkEntriesForMonth(2026, 3);
      expect(r.entriesFreshness, OvertimeFreshness.cached);
      expect(offline, hasLength(1));
      expectSameEntry(offline.single, online.single);
      final day = localDateFromEntryId(id)!;
      expect(offline.single.date, day, reason: 'lokale Mitternacht');
      expect(entryDay(offline.single), day);
      expectSameEntry(await r.getWorkEntry(day), online.single);
    });
  }

  test('Write-through: lokal gebauter Eintrag am 05.04. bleibt am Tag',
      () async {
    final backend = ApiBackedWork();
    final api = _Switch(backend.repository);
    final saved = WorkEntryEntity(
      id: '2026-04-05',
      date: DateTime(2026, 4, 5),
      workStart: DateTime(2026, 4, 5, 8),
      workEnd: DateTime(2026, 4, 5, 17),
    );
    await cache(api).saveWorkEntry(saved);
    api.offline = true;
    final r = cache(api);
    final e = await r.getWorkEntry(DateTime(2026, 4, 5));
    expect(entryDay(e), DateTime(2026, 4, 5));
    expect(e.date, DateTime(2026, 4, 5));
    expect(e.workStart, DateTime(2026, 4, 5, 8));
    expect(e.workEnd, DateTime(2026, 4, 5, 17));
  });
}

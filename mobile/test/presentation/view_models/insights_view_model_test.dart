import 'package:logger/logger.dart';
import '../../support/reported_logs.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/providers/clock_provider.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/providers/today_provider.dart';
import 'package:flutter_work_time/domain/entities/user_entity.dart';
import 'package:flutter_work_time/presentation/view_models/insights_view_model.dart';

import '../../support/analytics_fixture.dart';
import '../../support/fake_clock.dart';

/// Bezugstag und Logging des `InsightsViewModel` (#379, #506). Das Fenster
/// rechnet seit #598 nur das Backend; hier zählt der Bezugstag der Anfrage.
void main() {
  // todayProvider (#379) registriert einen WidgetsBindingObserver.
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  late FakeAnalyticsApi api;

  setUp(() => api = FakeAnalyticsApi());

  ProviderContainer make(FakeClock clock) => ProviderContainer(overrides: [
        authStateProvider.overrideWithValue(
            const AsyncValue.data(UserEntity(id: 'u', email: 'a@b.c'))),
        apiClientProvider.overrideWithValue(api),
        activeWorkProfileIdProvider.overrideWith(TestProfile.new),
        deviceTimeZoneProvider.overrideWithValue(const FixedTimeZone()),
        clockProvider.overrideWithValue(clock.call),
      ]);

  test('Bezugstag ab Uhr 2026-11-01', () {
    fakeAsync((async) {
      final c = make(FakeClock(DateTime(2026, 11, 1, 8))..bind(async));
      c.read(insightsViewModelProvider.notifier).loadInsights();
      async.flushMicrotasks();
      expect(api.insightsCalls.map((e) => e.date), [DateTime(2026, 11, 1)]);
      expect(c.read(insightsViewModelProvider).isLoading, false);
      c.dispose();
    });
  });

  test('Bezugstag ueber den Jahreswechsel (Uhr 2027-01-01)', () {
    fakeAsync((async) {
      final c = make(FakeClock(DateTime(2027, 1, 1, 8))..bind(async));
      c.read(insightsViewModelProvider.notifier).loadInsights();
      async.flushMicrotasks();
      expect(api.insightsCalls.map((e) => e.date), [DateTime(2027, 1, 1)]);
      c.dispose();
    });
  });

  test('keine Anfrage beim Lesen und kein Auto-Reload (Schutz)', () {
    fakeAsync((async) {
      final clock = FakeClock(DateTime(2026, 10, 31, 23, 59, 30))..bind(async);
      final c = make(clock);
      c.read(insightsViewModelProvider);
      async.elapse(const Duration(seconds: 30));
      async.flushMicrotasks();
      expect(c.read(todayProvider), DateTime(2026, 11, 1));
      expect(api.insightsCalls, isEmpty);
      c.dispose();
      expect(async.pendingTimers, isEmpty);
    });
  });

  group('Logging beim Fehler (#506) - Insights', () {
    final events = <LogEvent>[];
    captureLogs(events);

    for (final entry in transientNetworkErrors.entries) {
      test('${entry.key} wird nicht an Crashlytics gemeldet', () async {
        api.onInsights = (_) async => throw entry.value;
        final c = make(FakeClock(DateTime(2026, 11, 1, 8)));
        addTearDown(c.dispose);
        await c.read(insightsViewModelProvider.notifier).loadInsights();
        expect(reported(events, 'InsightsViewModel'), isEmpty);
      });
    }

    test('anderer Fehler wird weiter auf Level error geloggt', () async {
      api.onInsights = (_) async => throw StateError('kaputt');
      final c = make(FakeClock(DateTime(2026, 11, 1, 8)));
      addTearDown(c.dispose);
      await c.read(insightsViewModelProvider.notifier).loadInsights();
      expect(reported(events, 'InsightsViewModel').map((e) => e.level),
          [Level.error]);
    });
  });
}

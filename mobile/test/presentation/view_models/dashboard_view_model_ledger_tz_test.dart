import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/providers/clock_provider.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/providers/today_provider.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/presentation/state/dashboard_state.dart';
import 'package:flutter_work_time/presentation/view_models/dashboard_view_model.dart';

import '../../support/api_backed_work_repository.dart';
import '../../support/fake_clock.dart';
import '../../support/fake_repositories.dart';
import '../../support/timezone_guard.dart';

/// Zonen-Regressionstest #536 (M3) mit #418: Der Bezugstag des Saldo-Abrufs
/// und der abgezogene Tagesbeitrag hängen am Kalendertag des Eintrags, der als
/// UTC-Mitternacht durch den echten `ApiClient`-Mapper kommt. Westlich von
/// UTC ergäbe ein falsch gelesener Tag den Vortag: falscher Bezugstag und die
/// Basis enthielte den heutigen Tag doppelt.
///
/// Uhr: Mo 2026-10-05 (fest). Lokal: `TZ=America/Los_Angeles flutter test`
/// mit dieser Datei (ebenso `Pacific/Auckland`).
final _mo = DateTime(2026, 10, 5);

class _Run {
  _Run(this.async, this.world, DateTime start) {
    clock = FakeClock(start)..bind(async);
    // Backend: Startwert 2 h; ein abgeschlossener Montag 09-14 zählt -3 h.
    overtime.ledgerBalance = (d) {
      final closed = world.backend.entries['2026-10-05']?['workEnd'] != null;
      final day =
          d == _mo && closed ? const Duration(hours: -3) : Duration.zero;
      return OvertimeBalance(
          mode: OvertimeMode.ledger,
          date: d,
          balance: const Duration(hours: 2) + day,
          referenceDay: day);
    };
    container = ProviderContainer(overrides: [
      workRepositoryProvider.overrideWithValue(world.repository),
      overtimeRepositoryProvider.overrideWithValue(overtime),
      settingsRepositoryProvider.overrideWithValue(settings),
      clockProvider.overrideWithValue(clock.call),
    ]);
    container.listen(dashboardViewModelProvider, (_, __) {});
    container.read(todayProvider);
    container.read(dashboardViewModelProvider.notifier);
    async.flushMicrotasks();
  }

  final FakeAsync async;
  final ApiBackedWork world;
  late final FakeClock clock;
  late final ProviderContainer container;
  final overtime = FakeOvertimeRepository();
  final settings = FakeSettingsRepository();

  DashboardState get state => container.read(dashboardViewModelProvider);
  DashboardViewModel get vm =>
      container.read(dashboardViewModelProvider.notifier);

  void act(Future<void> Function() action) {
    unawaited(action());
    async.flushMicrotasks();
  }
}

void _scenario(String name, DateTime start,
    void Function(ApiBackedWork world) seed, void Function(_Run r) body) {
  test(name, () {
    fakeAsync((async) {
      TestWidgetsFlutterBinding.ensureInitialized();
      final world = ApiBackedWork();
      seed(world);
      final r = _Run(async, world, start);
      body(r);
      r.container.dispose();
      expect(async.periodicTimerCount, 0, reason: 'Timer-Leak');
      expect(async.nonPeriodicTimerCount, 0, reason: 'Timer-Leak');
    });
  });
}

void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);
  registerTimezoneCanary();

  _scenario(
      'abgeschlossener Montag: Bezugstag Montag, Basis ohne den Tag',
      DateTime(2026, 10, 5, 18),
      (w) => w.backend.seed('2026-10-05',
          workStart: DateTime(2026, 10, 5, 9).toUtc().toIso8601String(),
          workEnd: DateTime(2026, 10, 5, 14).toUtc().toIso8601String()), (r) {
    expect(r.state.balanceMode, OvertimeMode.ledger);
    expect(r.overtime.balanceDates, [_mo]);
    expect(r.state.initialOvertime, const Duration(hours: 2));
    expect(r.state.dailyOvertime, const Duration(hours: -3));
    expect(r.state.totalOvertime, const Duration(hours: -1));
  });

  _scenario(
      'laufender Montag: Stop speichert nur den Eintrag, Bezugstag Montag',
      DateTime(2026, 10, 5, 12),
      (w) => w.backend.seed('2026-10-05',
          workStart: DateTime(2026, 10, 5, 9).toUtc().toIso8601String()), (r) {
    expect(r.overtime.balanceDates, [_mo]);
    expect(r.state.initialOvertime, const Duration(hours: 2));
    r.clock.jumpTo(DateTime(2026, 10, 5, 14));
    r.act(r.vm.startOrStopTimer);
    expect(r.overtime.saveOvertimeCalls, 0);
    expect(r.world.backend.puts, isNotEmpty);
    expect(r.overtime.balanceDates, [_mo, _mo]);
    expect(r.state.initialOvertime, const Duration(hours: 2));
    expect(r.state.totalOvertime, const Duration(hours: -1));
  });
}

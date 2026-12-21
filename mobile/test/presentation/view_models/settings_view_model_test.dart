import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:flutter_work_time/core/providers/clock_provider.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/providers/settings_sync_provider.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/domain/entities/bundesland.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/overtime_freshness.dart';
import 'package:flutter_work_time/domain/repositories/overtime_repository.dart';
import 'package:flutter_work_time/domain/repositories/settings_repository.dart';
import 'package:flutter_work_time/presentation/state/leave_balance_state.dart';
import 'package:flutter_work_time/presentation/view_models/leave_balance_view_model.dart';
import 'package:flutter_work_time/presentation/view_models/settings_view_model.dart';

import 'settings_view_model_test.mocks.dart';

class _CountingLeaveViewModel extends LeaveBalanceViewModel {
  static int builds = 0;
  @override
  LeaveBalanceState build() {
    builds++;
    return const LeaveBalanceState();
  }
}

@GenerateMocks([SettingsRepository, OvertimeRepository])
void main() {
  late MockSettingsRepository settings;
  late MockOvertimeRepository overtime;
  late ProviderContainer container;

  setUp(() {
    _CountingLeaveViewModel.builds = 0;
    settings = MockSettingsRepository();
    overtime = MockOvertimeRepository();
    when(overtime.ensureOvertimeLoaded())
        .thenAnswer((_) async => Duration.zero);
    when(overtime.ensureLastUpdateLoaded()).thenAnswer((_) async => null);
    when(overtime.loadBalance(any)).thenAnswer((inv) async =>
        OvertimeBalance.legacy(
            date: inv.positionalArguments.first as DateTime,
            balance: Duration.zero));
    when(overtime.knownMode).thenReturn(null);
    when(overtime.overtimeFreshness).thenReturn(OvertimeFreshness.current);
    when(settings.getTargetWeeklyHours()).thenReturn(40);
    when(settings.getWorkdays()).thenReturn([1, 2, 3, 4, 5]);
    when(settings.getNotificationsEnabled()).thenReturn(false);
    when(settings.getNotificationTime()).thenReturn('18:00');
    when(settings.getNotificationDays()).thenReturn([1, 2, 3, 4, 5]);
    when(settings.getNotifyWorkStart()).thenReturn(true);
    when(settings.getNotifyWorkEnd()).thenReturn(true);
    when(settings.getNotifyBreaks()).thenReturn(true);
    when(settings.getBundesland()).thenReturn(null);
    when(settings.getWarnOnOvertimeThreshold()).thenReturn(false);
    when(settings.getOvertimeThresholdHours()).thenReturn(10);
    when(settings.getWarnOnUndertimeThreshold()).thenReturn(false);
    when(settings.getUndertimeThresholdHours()).thenReturn(10);
    when(settings.getUse24HourFormat()).thenReturn(true);
    when(settings.getTimezoneOverride()).thenReturn(null);
    when(settings.getLocale()).thenReturn('de');
    when(settings.getVacationDaysPerYear()).thenReturn(28);
    when(settings.getShowWorkLocationOnDashboard()).thenReturn(false);
    when(settings.getShowHomeOfficeOnDashboard()).thenReturn(true);
    when(settings.setVacationDaysPerYear(any)).thenAnswer((_) async {});
    when(settings.setBundesland(any)).thenAnswer((_) async {});

    container = ProviderContainer(overrides: [
      settingsRepositoryProvider.overrideWithValue(settings),
      overtimeRepositoryProvider.overrideWithValue(overtime),
      leaveBalanceViewModelProvider.overrideWith(_CountingLeaveViewModel.new),
    ]);
  });

  tearDown(() => container.dispose());

  Future<void> init() async {
    container.read(settingsViewModelProvider);
    await Future<void>.delayed(Duration.zero);
  }

  test(
      'Laden ohne angemeldeten Nutzer (beim Abmelden): kein Fehlerzustand, '
      'lokale Einstellungen mit unbekanntem Saldo (#573)', () async {
    when(overtime.loadBalance(any))
        .thenThrow(const NotSignedInException('getOvertimeBalance'));

    await init();

    final state = container.read(settingsViewModelProvider);
    expect(state.hasError, isFalse);
    expect(state.requireValue.overtimeBalance, isNull);
    expect(state.requireValue.overtimeFreshness, OvertimeFreshness.unknown);
    expect(state.requireValue.settings.vacationDaysPerYear, 28);
  });

  test('anderer Ladefehler bleibt ein Fehlerzustand', () async {
    when(overtime.loadBalance(any))
        .thenThrow(const ApiException('getOvertimeBalance', 503));

    await init();

    expect(container.read(settingsViewModelProvider).hasError, isTrue);
  });

  group('Dashboard-Anzeige (#526)', () {
    test('Standardwerte kommen aus dem Repository', () async {
      await init();
      final settings =
          container.read(settingsViewModelProvider).value!.settings;
      expect(settings.showWorkLocationOnDashboard, isFalse);
      expect(settings.showHomeOfficeOnDashboard, isTrue);
    });

    test('Umschalten speichert über das Repository und ändert den State',
        () async {
      when(settings.setShowWorkLocationOnDashboard(any))
          .thenAnswer((_) async {});
      when(settings.setShowHomeOfficeOnDashboard(any)).thenAnswer((_) async {});
      await init();
      final vm = container.read(settingsViewModelProvider.notifier);

      await vm.updateShowWorkLocationOnDashboard(true);
      await vm.updateShowHomeOfficeOnDashboard(false);

      verify(settings.setShowWorkLocationOnDashboard(true)).called(1);
      verify(settings.setShowHomeOfficeOnDashboard(false)).called(1);
      final s = container.read(settingsViewModelProvider).value!.settings;
      expect(s.showWorkLocationOnDashboard, isTrue);
      expect(s.showHomeOfficeOnDashboard, isFalse);
      expect(s.vacationDaysPerYear, 28, reason: 'andere Werte bleiben');
    });
  });

  test('_init liest den Anspruch in die SettingsEntity', () async {
    await init();
    expect(
        container
            .read(settingsViewModelProvider)
            .value!
            .settings
            .vacationDaysPerYear,
        28);
  });

  test('updateVacationDaysPerYear speichert, aktualisiert State, invalidiert',
      () async {
    await init();
    container.listen(leaveBalanceViewModelProvider, (_, __) {});
    final before = _CountingLeaveViewModel.builds;

    await container
        .read(settingsViewModelProvider.notifier)
        .updateVacationDaysPerYear(25);

    verify(settings.setVacationDaysPerYear(25)).called(1);
    expect(
        container
            .read(settingsViewModelProvider)
            .value!
            .settings
            .vacationDaysPerYear,
        25);
    container.read(leaveBalanceViewModelProvider);
    expect(_CountingLeaveViewModel.builds, before + 1);
  });

  test('Bundesland-Wechsel behält Anspruch', () async {
    await init();
    final notifier = container.read(settingsViewModelProvider.notifier);
    await notifier.updateVacationDaysPerYear(25);
    await notifier.updateBundesland(Bundesland.values.first);
    expect(
        container
            .read(settingsViewModelProvider)
            .value!
            .settings
            .vacationDaysPerYear,
        25);
  });

  test('Wert ausserhalb 0-366 wird nicht gespeichert', () async {
    await init();
    final notifier = container.read(settingsViewModelProvider.notifier);
    await notifier.updateVacationDaysPerYear(367);
    await notifier.updateVacationDaysPerYear(-1);
    verifyNever(settings.setVacationDaysPerYear(any));
    expect(
        container
            .read(settingsViewModelProvider)
            .value!
            .settings
            .vacationDaysPerYear,
        28);
  });

  test('Sync-Tick laedt das Bundesland neu, ohne das Repo neu zu bauen',
      () async {
    var repoBuilds = 0;
    when(settings.getBundesland()).thenReturn(Bundesland.bayern);
    final c = ProviderContainer(overrides: [
      settingsRepositoryProvider.overrideWith((ref) {
        repoBuilds++;
        return settings;
      }),
      overtimeRepositoryProvider.overrideWithValue(overtime),
    ]);
    addTearDown(c.dispose);
    c.listen(settingsViewModelProvider, (_, __) {});
    await Future<void>.delayed(Duration.zero);
    expect(c.read(settingsViewModelProvider).value!.settings.bundesland,
        Bundesland.bayern);

    when(settings.getBundesland()).thenReturn(Bundesland.sachsen);
    c.read(settingsSyncTickProvider.notifier).bump();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(c.read(settingsViewModelProvider).value!.settings.bundesland,
        Bundesland.sachsen);
    expect(repoBuilds, 1);
  });

  test('Sync-Tick laedt still nach: State wird nie wieder loading', () async {
    when(settings.getBundesland()).thenReturn(Bundesland.bayern);
    final c = ProviderContainer(overrides: [
      settingsRepositoryProvider.overrideWithValue(settings),
      overtimeRepositoryProvider.overrideWithValue(overtime),
    ]);
    addTearDown(c.dispose);
    final states = <bool>[];
    c.listen(settingsViewModelProvider, (_, next) => states.add(next.isLoading),
        fireImmediately: true);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    states.clear();

    when(settings.getBundesland()).thenReturn(Bundesland.sachsen);
    c.read(settingsSyncTickProvider.notifier).bump();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    // Kein Spinner-Zwischenzustand: sonst verwirft der Settings-Screen
    // fluechtigen UI-State.
    expect(states, isNotEmpty);
    expect(states.every((loading) => !loading), isTrue);
    expect(c.read(settingsViewModelProvider).value!.settings.bundesland,
        Bundesland.sachsen);
  });

  test('clockProvider: Default liefert DateTime, Override greift', () {
    final now = container.read(clockProvider)();
    expect(now, isA<DateTime>());
    final c = ProviderContainer(overrides: [
      clockProvider.overrideWithValue(() => DateTime(2026, 10, 3, 12)),
    ]);
    addTearDown(c.dispose);
    expect(c.read(clockProvider)(), DateTime(2026, 10, 3, 12));
  });
}

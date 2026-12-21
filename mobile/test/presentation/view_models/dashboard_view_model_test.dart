import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/overtime_freshness.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:flutter_work_time/domain/repositories/overtime_repository.dart';
import 'package:flutter_work_time/domain/repositories/settings_repository.dart';
import 'package:flutter_work_time/domain/usecases/get_today_work_entry.dart';
import 'package:flutter_work_time/domain/usecases/overtime_usecases.dart';
import 'package:flutter_work_time/domain/usecases/save_work_entry.dart';
import 'package:flutter_work_time/presentation/view_models/dashboard_view_model.dart';

import 'dashboard_view_model_test.mocks.dart';

@GenerateMocks([
  GetTodayWorkEntry,
  GetOvertime,
  SettingsRepository,
  SaveWorkEntry,
  OvertimeRepository,
])
void main() {
  late MockGetTodayWorkEntry mockGetTodayWorkEntry;
  late MockGetOvertime mockGetOvertime;
  late MockSettingsRepository mockSettingsRepository;
  late MockSaveWorkEntry mockSaveWorkEntry;
  late MockOvertimeRepository mockOvertimeRepository;
  late ProviderContainer container;

  // todayProvider (#379) registriert einen WidgetsBindingObserver.
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  setUp(() {
    mockGetTodayWorkEntry = MockGetTodayWorkEntry();
    mockGetOvertime = MockGetOvertime();
    mockSettingsRepository = MockSettingsRepository();
    mockSaveWorkEntry = MockSaveWorkEntry();
    mockOvertimeRepository = MockOvertimeRepository();

    container = ProviderContainer(
      overrides: [
        getTodayWorkEntryUseCaseProvider
            .overrideWithValue(mockGetTodayWorkEntry),
        getOvertimeUseCaseProvider.overrideWithValue(mockGetOvertime),
        settingsRepositoryProvider.overrideWithValue(mockSettingsRepository),
        saveWorkEntryUseCaseProvider.overrideWithValue(mockSaveWorkEntry),
        overtimeRepositoryProvider.overrideWithValue(mockOvertimeRepository),
      ],
    );

    // Default Stubs
    when(mockSettingsRepository.getWorkdays()).thenReturn([1, 2, 3, 4, 5]);
    when(mockSettingsRepository.getTargetWeeklyHours()).thenReturn(40.0);
    when(mockOvertimeRepository.getOvertime()).thenReturn(Duration.zero);
    when(mockOvertimeRepository.getLastUpdateDate()).thenReturn(null);
    when(mockOvertimeRepository.ensureOvertimeLoaded())
        .thenAnswer((_) async => Duration.zero);
    when(mockOvertimeRepository.ensureLastUpdateLoaded())
        .thenAnswer((_) async => null);
    when(mockOvertimeRepository.overtimeFreshness)
        .thenReturn(OvertimeFreshness.current);
    // Saldo mit Modus (#536): legacy aus den Stubs oben (je Test änderbar).
    when(mockOvertimeRepository.loadBalance(any)).thenAnswer((inv) async =>
        OvertimeBalance.legacy(
            date: inv.positionalArguments.first as DateTime,
            balance: await mockOvertimeRepository.ensureOvertimeLoaded(),
            lastUpdated:
                await mockOvertimeRepository.ensureLastUpdateLoaded()));
    when(mockOvertimeRepository.knownMode).thenReturn(OvertimeMode.legacy);
    when(mockGetOvertime()).thenReturn(Duration.zero);
  });

  tearDown(() {
    container.dispose();
  });

  /// Fünf Arbeitstage, die den heutigen Wochentag immer enthalten. Ohne das
  /// hängen die expectedEndTime-Tests vom Wochentag ab: an einem Samstag oder
  /// Sonntag wäre das Tagesziel bei Mo-Fr 0 und die Tests schlügen fehl.
  List<int> workdaysIncludingToday() {
    final today = DateTime.now().weekday;
    return List.generate(5, (i) => (today - 1 + i) % 7 + 1);
  }

  group('DashboardViewModel', () {
    test('expectedEndTime should be calculated correctly (8h work + 30m break)',
        () async {
      // Arrange
      when(mockSettingsRepository.getWorkdays())
          .thenReturn(workdaysIncludingToday());
      // Start time: 8:00 AM today
      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day, 8, 0);

      final entry = WorkEntryEntity(
        id: '1',
        date: now,
        workStart: todayStart,
        workEnd: null, // Running
      );

      when(mockGetTodayWorkEntry()).thenAnswer((_) async => entry);

      // Act
      container.read(dashboardViewModelProvider.notifier);
      // Wait for init
      await Future.delayed(Duration.zero);

      // Wait for 1 tick of timer? Recalculation happens in _init too.
      // _startTimerIfNeeded -> _recalculateOvertime

      final state = container.read(dashboardViewModelProvider);

      // Assert
      // Target = 8h.
      // 8:00 + 8h = 16:00.
      // Gross duration 8h >= 6h -> +30m break.
      // Expected End = 16:30.

      expect(state.expectedEndTime, isNotNull);

      final expected = DateTime(now.year, now.month, now.day, 16, 30);
      // Allow slight difference if DateTime.now affects things?
      // The calculation relies on 'start' and 'target', and 'currentBreaks'.
      // If 'currentBreaks' is 0 (no breaks in entry), result should be stable.

      expect(state.expectedEndTime!.hour, expected.hour);
      expect(state.expectedEndTime!.minute, expected.minute);
    });

    test('expectedEndTime should account for long day (9h work + 45m break)',
        () async {
      // Arrange
      // Set target hours to 9.5h per day?
      // Or just check if logic handles it.
      // Let's change target weekly hours to 47.5 (9.5 * 5)
      when(mockSettingsRepository.getTargetWeeklyHours()).thenReturn(47.5);
      when(mockSettingsRepository.getWorkdays())
          .thenReturn(workdaysIncludingToday());

      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day, 8, 0);

      final entry = WorkEntryEntity(
        id: '1',
        date: now,
        workStart: todayStart,
        workEnd: null,
      );

      when(mockGetTodayWorkEntry()).thenAnswer((_) async => entry);

      container.read(dashboardViewModelProvider.notifier);
      await Future.delayed(Duration.zero);

      final state = container.read(dashboardViewModelProvider);

      // Target = 9.5h.
      // 8:00 + 9.5h = 17:30.
      // Gross 9.5h > 9h -> +45m break.
      // Expected End = 17:30 + 45m = 18:15.

      expect(state.expectedEndTime!.hour, 18);
      expect(state.expectedEndTime!.minute, 15);
    });

    test(
        'expectedEndTotalZero should be clamped to start time if initial overtime exceeds daily target',
        () async {
      // Arrange
      // Target: 8h. Initial Overtime: +10h.
      // Remaining needed: 8 - 10 = -2h -> Clamped to 0.
      // Expected End = Start + 0 = Start.

      when(mockSettingsRepository.getTargetWeeklyHours()).thenReturn(40.0);

      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day, 8, 0);

      final entry = WorkEntryEntity(
        id: '1',
        date: now,
        workStart: todayStart,
        workEnd: null,
      );

      when(mockGetTodayWorkEntry()).thenAnswer((_) async => entry);
      // Mock Overtime Repository to return +10h
      when(mockOvertimeRepository.getOvertime())
          .thenReturn(const Duration(hours: 10));
      when(mockOvertimeRepository.ensureOvertimeLoaded())
          .thenAnswer((_) async => const Duration(hours: 10));
      // Last update was yesterday (so it's fully initial)
      when(mockOvertimeRepository.getLastUpdateDate())
          .thenReturn(now.subtract(const Duration(days: 1)));
      when(mockOvertimeRepository.ensureLastUpdateLoaded())
          .thenAnswer((_) async => now.subtract(const Duration(days: 1)));

      container.read(dashboardViewModelProvider.notifier);
      await Future.delayed(Duration.zero);

      final state = container.read(dashboardViewModelProvider);

      expect(state.expectedEndTotalZero, isNotNull);
      expect(state.expectedEndTotalZero!.hour, 8);
      expect(state.expectedEndTotalZero!.minute, 0);
    });

    test(
        'elapsedTime and grossWorkDuration track live seconds when work timer is running',
        () async {
      final now = DateTime.now();
      final startTime =
          now.subtract(const Duration(hours: 1, minutes: 23, seconds: 45));

      final entry = WorkEntryEntity(
        id: '1',
        date: now,
        workStart: startTime,
        workEnd: null,
      );

      when(mockGetTodayWorkEntry()).thenAnswer((_) async => entry);

      container.read(dashboardViewModelProvider.notifier);
      await Future.delayed(Duration.zero);

      final state = container.read(dashboardViewModelProvider);

      expect(state.elapsedTime.inSeconds,
          greaterThanOrEqualTo(1 * 3600 + 23 * 60 + 44));
      expect(state.grossWorkDuration, isNotNull);
      expect(state.grossWorkDuration!.inSeconds,
          greaterThanOrEqualTo(1 * 3600 + 23 * 60 + 44));
    });

    test('startOrStopTimer wirft nicht, wenn das Speichern fehlschlägt (#336)',
        () async {
      final now = DateTime.now();
      final entry = WorkEntryEntity(id: '1', date: now);
      when(mockGetTodayWorkEntry()).thenAnswer((_) async => entry);
      when(mockSaveWorkEntry.call(any))
          .thenThrow(Exception('unexpected end of stream'));

      final notifier = container.read(dashboardViewModelProvider.notifier);
      await Future.delayed(Duration.zero);

      await notifier.startOrStopTimer();

      expect(container.read(dashboardViewModelProvider).workEntry.workStart,
          isNotNull);
      verify(mockSaveWorkEntry.call(any)).called(1);
    });
  });
}

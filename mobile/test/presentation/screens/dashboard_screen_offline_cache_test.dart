import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_work_time/core/providers/clock_provider.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/services/api_reachability.dart';
import 'package:flutter_work_time/core/theme/app_theme.dart';
import 'package:flutter_work_time/data/models/overtime_balance_model.dart';
import 'package:flutter_work_time/data/repositories/caching_work_repository.dart';
import 'package:flutter_work_time/data/repositories/firebase_overtime_repository_impl.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/settings_entity.dart';
import 'package:flutter_work_time/domain/entities/user_entity.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:flutter_work_time/domain/entities/work_profile_entity.dart';
import 'package:flutter_work_time/l10n/app_localizations.dart';
import 'package:flutter_work_time/presentation/screens/dashboard_screen.dart';
import 'package:flutter_work_time/presentation/state/leave_balance_state.dart';
import 'package:flutter_work_time/presentation/state/settings_state.dart';
import 'package:flutter_work_time/presentation/view_models/leave_balance_view_model.dart';
import 'package:flutter_work_time/presentation/view_models/open_entry_view_model.dart';
import 'package:flutter_work_time/presentation/view_models/settings_view_model.dart';

import '../../support/fake_repositories.dart';
import '../../support/offline_fixture.dart';
import '../../support/reported_logs.dart';

/// #580: Dashboard angemeldet ohne Netz **mit** Offline-Speicher. Der heutige
/// Eintrag kommt aus dem echten `CachingWorkRepository` (Stand 09:15), Werte
/// sind sichtbar, Eingaben bleiben gesperrt (#573). Die Seite lädt von selbst
/// neu: Backoff 15 s/30 s und das Erreichbarkeits-Signal der API. Feste Uhr
/// Mo 05.10.2026, 10:00.
class _OpenEntry extends OpenEntryViewModel {
  @override
  OpenEntryState build() => const OpenEntryState();
}

class _Settings extends SettingsViewModel {
  @override
  AsyncValue<SettingsState> build() => const AsyncValue.data(
      SettingsState(settings: SettingsEntity(), overtimeBalance: null));
}

class _Leave extends LeaveBalanceViewModel {
  @override
  LeaveBalanceState build() => const LeaveBalanceState();
}

class _NoProfile extends ActiveWorkProfileIdNotifier {
  @override
  String? build() => null;
}

const _user = UserEntity(id: 'u1', email: 'a@b.c');
final _fetchedAt = DateTime(2026, 10, 5, 9, 15);

void main() {
  final logs = <LogEvent>[];
  captureLogs(logs);

  setUpAll(loadMaterialFonts);

  late OfflineOvertimeDataSource ds;
  late FakeWorkRepository api;
  late CachingWorkRepository cache;
  late SharedPreferences prefs;
  late ApiReachability reachability;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    ds = OfflineOvertimeDataSource()..offline = true;
    reachability = ApiReachability();
    api = FakeWorkRepository();
    api.store['2026-10-05'] = WorkEntryEntity(
      id: '2026-10-05',
      date: DateTime(2026, 10, 5),
      workStart: DateTime(2026, 10, 5, 7, 30),
      workEnd: DateTime(2026, 10, 5, 9),
    );
    // Früherer erfolgreicher Abruf um 09:15 füllt den Speicher.
    await CachingWorkRepository(
      inner: api,
      prefs: prefs,
      userId: 'u1',
      clock: () => _fetchedAt,
    ).getWorkEntry(DateTime(2026, 10, 5));
    cache = CachingWorkRepository(
      inner: api,
      prefs: prefs,
      userId: 'u1',
      clock: () => DateTime(2026, 10, 5, 10),
    );
    api
      ..failReads = true
      ..readError = hostLookupError;
  });

  /// Gemerkter Saldo im Modus ledger mit Abrufzeit (#536 M3, Plan 4.6).
  Future<void> rememberLedger(int minutes) => prefs.setString(
      FirebaseOvertimeRepositoryImpl.balanceKeyFor(userId: 'u1'),
      jsonEncode(overtimeBalanceToJson(OvertimeBalance(
        mode: OvertimeMode.ledger,
        date: DateTime(2026, 10, 5),
        balance: Duration(minutes: minutes),
      ).withFetchedAt(_fetchedAt))));

  Future<void> pump(WidgetTester tester,
      {String locale = 'de',
      double width = 412,
      double textScale = 1.0,
      ThemeData? theme}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        workRepositoryProvider.overrideWithValue(cache),
        overtimeRepositoryProvider
            .overrideWith((ref) => signedInOvertimeRepository(ds, prefs)),
        settingsRepositoryProvider.overrideWithValue(FakeSettingsRepository()),
        openEntryViewModelProvider.overrideWith(_OpenEntry.new),
        settingsViewModelProvider.overrideWith(_Settings.new),
        leaveBalanceViewModelProvider.overrideWith(_Leave.new),
        activeWorkProfileIdProvider.overrideWith(_NoProfile.new),
        workProfilesProvider
            .overrideWith((ref) async => [WorkProfileEntity.defaultProfile()]),
        authStateProvider.overrideWithValue(const AsyncValue.data(_user)),
        clockProvider.overrideWithValue(() => DateTime(2026, 10, 5, 10)),
        apiReachabilityProvider.overrideWithValue(reachability),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        locale: Locale(locale),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const DashboardScreen(),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  bool enabled(WidgetTester tester, String label) => tester
      .widget<ButtonStyleButton>(find.ancestor(
          of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()))
      .enabled;

  // en: `DateFormat.jm` trennt „AM“ mit einem schmalen geschützten
  // Leerzeichen (U+202F).
  for (final (locale, offline, cachedText, staleAt, retry, start) in [
    (
      'de',
      'Keine Verbindung',
      'Angezeigt wird der Stand vom 5.10.2026 09:15. Ändern geht erst wieder '
          'mit Verbindung.',
      'Offline – Stand vom 5.10.2026 09:15',
      'Erneut versuchen',
      'Zeiterfassung starten',
    ),
    (
      'en',
      'No connection',
      "Showing data as of 10/5/2026 9:15\u202fAM. You can make changes once you're "
          'back online.',
      'Offline – as of 10/5/2026 9:15\u202fAM',
      'Retry',
      'Start time tracking',
    ),
  ]) {
    group('Sprache $locale', () {
      testWidgets('mit Speicher: Zeiten sichtbar, Stand genannt, gesperrt',
          (tester) async {
        await rememberLedger(750);
        await pump(tester, locale: locale);
        expect(tester.takeException(), isNull);
        expect(find.text(offline), findsOneWidget);
        expect(find.text(cachedText), findsOneWidget);
        // 07:30-09:00 ohne Pause: 1:30 netto, keine „—“-Zeit.
        expect(find.text('01:30:00'), findsOneWidget);
        // Gemerkter Saldo 12:30 plus Tagesanteil 1:30 - 8:00 = +06:00.
        expect(find.text('+06:00'), findsOneWidget);
        expect(find.text(staleAt), findsOneWidget);
        expect(enabled(tester, retry), isTrue);
        expect(enabled(tester, start), isFalse);
        await tester.tap(find.text(start), warnIfMissed: false);
        await tester.pump();
        expect(api.saved, isEmpty);
        expect(reported(logs, ''), isEmpty);
        await unmount(tester);
      });

      for (final width in [320.0, 360.0]) {
        testWidgets(
            'mit Speicher bei $width px, Text 1.3, dunkel: kein Abschneiden',
            (tester) async {
          await rememberLedger(-95);
          await pump(tester,
              locale: locale,
              width: width,
              textScale: 1.3,
              theme: AppTheme.darkTheme);
          expect(tester.takeException(), isNull);
          expect(find.text(cachedText), findsOneWidget);
          expect(find.text(staleAt), findsOneWidget);
          await unmount(tester);
        });
      }
    });
  }

  testWidgets('ohne Speicher: Hinweis wie #573 (keine Zeiten)', (tester) async {
    await prefs.remove(CachingWorkRepository.keyFor(userId: 'u1'));
    await pump(tester);
    expect(find.text('Die heutigen Zeiten können gerade nicht geladen werden.'),
        findsOneWidget);
    expect(find.text('01:30:00'), findsNothing);
    await unmount(tester);
  });

  testWidgets('Backoff: neu laden nach 15 s, dann nach 30 s', (tester) async {
    await pump(tester);
    final reads = api.getWorkEntryCalls;
    await tester.pump(const Duration(seconds: 14));
    expect(api.getWorkEntryCalls, reads);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(api.getWorkEntryCalls, reads + 1);
    // Zweiter Versuch erst nach 30 s.
    await tester.pump(const Duration(seconds: 29));
    expect(api.getWorkEntryCalls, reads + 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(api.getWorkEntryCalls, reads + 2);
    // Netz zurück: der nächste Versuch lädt frisch, Hinweis weg, bedienbar.
    api.failReads = false;
    ds.offline = false;
    await tester.pump(const Duration(seconds: 60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Keine Verbindung'), findsNothing);
    expect(enabled(tester, 'Zeiterfassung starten'), isTrue);
    final after = api.getWorkEntryCalls;
    // Online kein Timer mehr.
    await tester.pump(const Duration(minutes: 10));
    expect(api.getWorkEntryCalls, after);
    await unmount(tester);
  });

  testWidgets('API wieder erreichbar: lädt sofort neu', (tester) async {
    await pump(tester);
    expect(find.text('Keine Verbindung'), findsOneWidget);
    api.failReads = false;
    ds.offline = false;
    // Ein anderer Aufruf kommt nach einem Netzwerkfehler wieder durch.
    reachability
      ..reportError(hostLookupError)
      ..reportResponse();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Keine Verbindung'), findsNothing);
    expect(enabled(tester, 'Zeiterfassung starten'), isTrue);
    await unmount(tester);
  });

  testWidgets('Rückkehr in die App lädt neu', (tester) async {
    await pump(tester);
    final reads = api.getWorkEntryCalls;
    // Gültige Übergänge wie auf dem Gerät (AppLifecycleListener prüft sie).
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    // Im Hintergrund kein Backoff.
    await tester.pump(const Duration(minutes: 6));
    expect(api.getWorkEntryCalls, reads);
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(api.getWorkEntryCalls, greaterThan(reads));
    await unmount(tester);
  });
}

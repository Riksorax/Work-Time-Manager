import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_work_time/core/providers/clock_provider.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/providers/subscription_provider.dart';
import 'package:flutter_work_time/core/services/api_reachability.dart';
import 'package:flutter_work_time/core/theme/app_theme.dart';
import 'package:flutter_work_time/data/datasources/remote/api_client.dart';
import 'package:flutter_work_time/data/repositories/caching_work_repository.dart';
import 'package:flutter_work_time/domain/entities/user_entity.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:flutter_work_time/domain/entities/work_profile_entity.dart';
import 'package:flutter_work_time/l10n/app_localizations.dart';
import 'package:flutter_work_time/presentation/screens/reports_page.dart';
import 'package:flutter_work_time/presentation/view_models/settings_view_model.dart';

import '../../support/fake_repositories.dart';
import '../../support/offline_fixture.dart';

/// #580: Berichte angemeldet ohne Netz **mit** Offline-Speicher. Der Monat
/// kommt aus dem echten `CachingWorkRepository` (Stand Fr 09.10.2026, 09:15),
/// der Tages-Tab zeigt die Einträge nur lesend, Kennzahlen als „—“ (die
/// rechnet angemeldet nur das Backend). Feste Uhr Fr 09.10.2026, 18:00.
class _NoProfile extends ActiveWorkProfileIdNotifier {
  @override
  String? build() => null;
}

class _Api extends Fake implements ApiClient {
  int reportCalls = 0;

  @override
  Future<Map<String, dynamic>> getDailyReport(int y, int m, int d,
      {String? profileId}) {
    reportCalls++;
    return Future.error(hostLookupError);
  }

  @override
  Future<Map<String, dynamic>> getWeeklyReport(int y, int m, int d,
      {String? profileId}) {
    reportCalls++;
    return Future.error(hostLookupError);
  }

  @override
  Future<Map<String, dynamic>> getMonthlyReport(int y, int m,
      {String? profileId, DateTime? date}) {
    reportCalls++;
    return Future.error(hostLookupError);
  }
}

const _user = UserEntity(id: 'u1', email: 'a@b.c');
final _fetchedAt = DateTime(2026, 10, 9, 9, 15);

void main() {
  setUpAll(() async {
    await loadMaterialFonts();
    await initializeDateFormatting('de', null);
    await initializeDateFormatting('en', null);
  });

  late ProviderContainer container;
  late FakeWorkRepository inner;
  late CachingWorkRepository cache;
  late SharedPreferences prefs;
  late _Api api;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    api = _Api();
    inner = FakeWorkRepository();
    inner.store['2026-10-09'] = WorkEntryEntity(
      id: '2026-10-09',
      date: DateTime(2026, 10, 9),
      workStart: DateTime(2026, 10, 9, 8),
      workEnd: DateTime(2026, 10, 9, 9),
    );
    // Früherer erfolgreicher Abruf des Monats um 09:15.
    await CachingWorkRepository(
      inner: inner,
      prefs: prefs,
      userId: 'u1',
      clock: () => _fetchedAt,
    ).getWorkEntriesForMonth(2026, 10);
    cache = CachingWorkRepository(
      inner: inner,
      prefs: prefs,
      userId: 'u1',
      clock: () => DateTime(2026, 10, 9, 18),
    );
    inner
      ..failReads = true
      ..readError = hostLookupError;
  });

  Future<void> pump(WidgetTester tester,
      {String locale = 'de', double width = 412, ThemeData? theme}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    container = ProviderContainer(overrides: [
      clockProvider.overrideWithValue(() => DateTime(2026, 10, 9, 18)),
      sharedPreferencesProvider.overrideWithValue(prefs),
      workRepositoryProvider.overrideWithValue(cache),
      overtimeRepositoryProvider.overrideWith((ref) =>
          signedInOvertimeRepository(
              OfflineOvertimeDataSource()..offline = true, prefs)),
      settingsRepositoryProvider.overrideWithValue(NoOpSettingsRepository()),
      activeWorkProfileIdProvider.overrideWith(_NoProfile.new),
      workProfilesProvider
          .overrideWith((ref) async => [WorkProfileEntity.defaultProfile()]),
      authStateProvider.overrideWithValue(const AsyncValue.data(_user)),
      isPremiumProvider.overrideWithValue(true),
      activeEntitlementProvider.overrideWithValue(null),
      apiClientProvider.overrideWithValue(api),
      apiReachabilityProvider.overrideWithValue(ApiReachability()),
    ]);
    container.read(pendingReportTabIndexProvider.notifier).state = 0;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        locale: Locale(locale),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ReportsPage(),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(seconds: 6));
  }

  for (final (locale, offline, text) in [
    (
      'de',
      'Keine Verbindung',
      'Einträge vom Stand 9.10.2026 09:15. Auswertungen und Änderungen gibt '
          'es wieder mit Verbindung.',
    ),
    (
      'en',
      'No connection',
      'Entries as of 10/9/2026 9:15\u202fAM. Totals and changes are available '
          "once you're back online.",
    ),
  ]) {
    group('Täglich ($locale)', () {
      testWidgets('gemerkte Einträge nur lesend, Stand genannt',
          (tester) async {
        await pump(tester, locale: locale);
        expect(tester.takeException(), isNull);
        expect(
            find.byKey(const ValueKey('reportsCachedNotice')), findsOneWidget);
        expect(find.text(offline), findsOneWidget);
        expect(find.text(text), findsOneWidget);
        // Eintragskarte sichtbar, ohne Bearbeiten/Löschen.
        expect(find.byIcon(Icons.edit), findsNothing);
        expect(find.byIcon(Icons.delete), findsNothing);
        // Soll, Ist und Saldo des Tages als „—“.
        expect(find.text('—'), findsNWidgets(3));
        // Kein Report-Abruf zusätzlich zum gescheiterten Monat.
        expect(api.reportCalls, 0);
        await finish(tester);
      });

      for (final width in [320.0, 360.0]) {
        testWidgets('bei $width px dunkel: kein Überlauf', (tester) async {
          await pump(tester,
              locale: locale, width: width, theme: AppTheme.darkTheme);
          expect(tester.takeException(), isNull);
          expect(find.text(text), findsOneWidget);
          await finish(tester);
        });
      }
    });
  }

  testWidgets('wieder online: Hinweis weg, Bearbeiten wieder möglich',
      (tester) async {
    await pump(tester);
    inner.failReads = false;
    await tester.tap(find.text('Erneut versuchen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('reportsCachedNotice')), findsNothing);
    expect(find.byIcon(Icons.edit), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Backoff lädt nach 15 s von selbst neu', (tester) async {
    await pump(tester);
    final before = inner.getMonthCalls;
    await tester.pump(const Duration(seconds: 16));
    expect(inner.getMonthCalls, greaterThan(before));
    await finish(tester);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import 'package:flutter_work_time/core/providers/clock_provider.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/providers/subscription_provider.dart';
import 'package:flutter_work_time/core/theme/app_theme.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/data/repositories/hybrid_overtime_repository_impl.dart';
import 'package:flutter_work_time/data/repositories/local_overtime_repository_impl.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/overtime_correction_result.dart';
import 'package:flutter_work_time/domain/entities/user_entity.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:flutter_work_time/domain/entities/work_profile_entity.dart';
import 'package:flutter_work_time/l10n/app_localizations.dart';
import 'package:flutter_work_time/presentation/screens/settings_page.dart';
import 'package:flutter_work_time/presentation/state/dashboard_state.dart';
import 'package:flutter_work_time/presentation/state/leave_balance_state.dart';
import 'package:flutter_work_time/presentation/view_models/dashboard_view_model.dart';
import 'package:flutter_work_time/presentation/view_models/leave_balance_view_model.dart';
import 'package:flutter_work_time/presentation/view_models/settings_view_model.dart';
import 'package:flutter_work_time/presentation/widgets/add_adjustment_modal.dart';
import 'package:flutter_work_time/presentation/widgets/overtime_correction_dialog.dart';

import '../../support/offline_fixture.dart';

// Korrektur-Oberfläche (#536, Teil M4, F8): „Saldo anpassen“ bucht im Modus
// ledger einen Zielwert als Korrektur, die Einstellungen zeigen die Liste mit
// Löschen; legacy bleibt beim alten Dialog. Echtes SettingsViewModel und
// OvertimeCorrectionsViewModel, echte Hybrid-/Firebase-Repositories über ein
// gefälschtes Backend; „heute“ ist fest Di 2027-01-05.

class _Leave extends LeaveBalanceViewModel {
  @override
  LeaveBalanceState build() => const LeaveBalanceState();
}

class _NoProfile extends ActiveWorkProfileIdNotifier {
  @override
  String? build() => null;
}

/// Zeichnet auf, was die Korrekturen ans Dashboard melden.
class _Dashboard extends DashboardViewModel {
  static final List<OvertimeBalance> applied = [];
  static int reloads = 0;

  @override
  DashboardState build() => DashboardState(
        workEntry:
            WorkEntryEntity(id: '2027-01-05', date: DateTime(2027, 1, 5)),
        elapsedTime: Duration.zero,
      );

  @override
  void applyLedgerBalance(OvertimeBalance balance) => applied.add(balance);

  @override
  Future<void> reloadLedgerBalance() async => reloads++;
}

const _user = UserEntity(id: 'u1', email: 'a@b.c', displayName: 'Lea');
final _today = DateTime(2027, 1, 5, 10);

class _T {
  const _T({
    required this.button,
    required this.title,
    required this.empty,
    required this.description,
    required this.legacyDescription,
    required this.note,
    required this.minutes,
    required this.negative,
    required this.save,
    required this.booked,
    required this.unchanged,
    required this.noteError,
    required this.amountError,
    required this.concurrent,
    required this.ledgerInactive,
    required this.offline,
    required this.saveFailed,
    required this.deleteTooltip,
    required this.deleteTitle,
    required this.deleteMessage,
    required this.deleteConfirm,
    required this.deleted,
    required this.notFound,
    required this.loadFailed,
    required this.retry,
    required this.date,
  });

  final String button, title, empty, description, legacyDescription, note;
  final String minutes, negative, save, booked, unchanged, noteError;
  final String amountError, concurrent, ledgerInactive, offline, saveFailed;
  final String deleteTooltip, deleteTitle, deleteMessage, deleteConfirm;
  final String deleted, notFound, loadFailed, retry, date;
}

const _de = _T(
  button: 'Überstunden / Minusstunden anpassen',
  title: 'Korrekturen',
  empty: 'Noch keine Korrekturen. Über „Überstunden / Minusstunden anpassen“ '
      'buchst du eine.',
  description: 'Gib den Saldo ein, den du heute haben möchtest. Die Differenz '
      'wird als Korrektur mit dem heutigen Datum gebucht.',
  legacyDescription:
      'Gib einen neuen Wert ein oder setze die Bilanz auf 0 zurück.',
  note: 'Notiz (optional)',
  minutes: 'Minuten (0-59)',
  negative: 'Minusstunden (-)',
  save: 'Speichern',
  booked: 'Saldo angepasst',
  unchanged: 'Saldo unverändert',
  noteError: 'Die Notiz darf höchstens 200 Zeichen haben.',
  amountError:
      'Der Wert ist zu groß. Erlaubt sind höchstens 1666 Stunden 40 Minuten.',
  concurrent: 'Der Saldo wurde gerade an anderer Stelle geändert. Bitte '
      'erneut versuchen.',
  ledgerInactive: 'Der Saldo dieses Profils wird noch auf dem bisherigen Weg '
      'geführt. Bitte passe ihn erneut an.',
  offline:
      'Keine Verbindung. Prüfe deine Internetverbindung und versuche es erneut.',
  saveFailed: 'Die Korrektur konnte nicht gebucht werden.',
  deleteTooltip: 'Korrektur löschen',
  deleteTitle: 'Korrektur löschen?',
  deleteMessage: 'Die Korrektur -02:00 vom 5.1.2027 wird entfernt. Der Saldo '
      'ändert sich um diesen Betrag.',
  deleteConfirm: 'Löschen',
  deleted: 'Korrektur gelöscht',
  notFound: 'Die Korrektur gibt es nicht mehr.',
  loadFailed: 'Die Korrekturen konnten nicht geladen werden.',
  retry: 'Erneut versuchen',
  date: '5.1.2027',
);

const _en = _T(
  button: 'Adjust overtime / deficit hours',
  title: 'Corrections',
  empty: 'No corrections yet. Use “Adjust overtime / deficit hours” to book '
      'one.',
  description: 'Enter the balance you want to have today. The difference is '
      'booked as a correction dated today.',
  legacyDescription: 'Enter a new value or reset the balance to 0.',
  note: 'Note (optional)',
  minutes: 'Minutes (0-59)',
  negative: 'Deficit hours (-)',
  save: 'Save',
  booked: 'Balance adjusted',
  unchanged: 'Balance unchanged',
  noteError: 'The note can have at most 200 characters.',
  amountError: 'The value is too large. The maximum is 1666 hours 40 minutes.',
  concurrent: 'The balance was just changed elsewhere. Please try again.',
  ledgerInactive: "This profile's balance is still kept the previous way. "
      'Please adjust it again.',
  offline: 'No connection. Check your internet connection and try again.',
  saveFailed: 'The correction could not be booked.',
  deleteTooltip: 'Delete correction',
  deleteTitle: 'Delete correction?',
  deleteMessage: 'The correction -02:00 from 1/5/2027 will be removed. The '
      'balance changes by this amount.',
  deleteConfirm: 'Delete',
  deleted: 'Correction deleted',
  notFound: 'This correction no longer exists.',
  loadFailed: 'The corrections could not be loaded.',
  retry: 'Retry',
  date: '1/5/2027',
);

OvertimeBalance Function(DateTime) _ledgerAt(int minutes) =>
    (d) => OvertimeBalance(
        mode: OvertimeMode.ledger,
        date: d,
        balance: Duration(minutes: minutes),
        startDate: DateTime(2027, 1, 1));

void main() {
  setUpAll(() async {
    tz_data.initializeTimeZones();
    await loadMaterialFonts();
  });

  late OfflineOvertimeDataSource ds;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    ds = OfflineOvertimeDataSource();
    _Dashboard.applied.clear();
    _Dashboard.reloads = 0;
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pump(WidgetTester tester,
      {String locale = 'de',
      ThemeData? theme,
      bool guest = false,
      DateTime? today}) async {
    final now = today ?? _today;
    tester.view.physicalSize = const Size(412, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsRepositoryProvider.overrideWithValue(NoOpSettingsRepository()),
        overtimeRepositoryProvider.overrideWith((ref) => guest
            ? HybridOvertimeRepositoryImpl(
                firebaseRepository: signedInOvertimeRepository(ds, prefs),
                localRepository:
                    LocalOvertimeRepositoryImpl(prefs, clock: () => now),
                userId: null)
            : signedInOvertimeRepository(ds, prefs, clock: () => now)),
        clockProvider.overrideWithValue(() => now),
        dashboardViewModelProvider.overrideWith(_Dashboard.new),
        leaveBalanceViewModelProvider.overrideWith(_Leave.new),
        authStateProvider
            .overrideWithValue(AsyncValue.data(guest ? null : _user)),
        activeWorkProfileIdProvider.overrideWith(_NoProfile.new),
        workProfilesProvider
            .overrideWith((ref) async => [WorkProfileEntity.defaultProfile()]),
        isPremiumProvider.overrideWithValue(false),
        activeEntitlementProvider.overrideWithValue(null),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        locale: Locale(locale),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SettingsPage(),
      ),
    ));
    await settle(tester);
  }

  Future<void> openDialog(WidgetTester tester, _T t) async {
    await tester.ensureVisible(find.text(t.button));
    await tester.tap(find.text(t.button));
    await settle(tester);
  }

  /// Zielwert eingeben (Stunden/Minuten wie im alten Dialog, optional
  /// negativ und mit Notiz) und speichern.
  Future<void> book(WidgetTester tester, _T t,
      {int hours = 0,
      int minutes = 0,
      bool negative = false,
      String? note}) async {
    if (negative) await tester.tap(find.text(t.negative));
    if (hours != 0) {
      await tester.enterText(
          find.byKey(const Key('correctionHours')), '$hours');
    }
    if (minutes != 0) {
      await tester.enterText(
          find.byKey(const Key('correctionMinutes')), '$minutes');
    }
    if (note != null) {
      await tester.enterText(find.byKey(const Key('correctionNote')), note);
    }
    await tester.tap(find.text(t.save));
    await settle(tester);
  }

  void expectErrorSnackBar(WidgetTester tester, String text) {
    expect(find.text(text), findsOneWidget);
    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    final scheme =
        Theme.of(tester.element(find.byType(SettingsPage))).colorScheme;
    expect(bar.backgroundColor, scheme.error);
  }

  for (final (locale, t) in [('de', _de), ('en', _en)]) {
    group('Sprache $locale', () {
      testWidgets('legacy: alter Dialog, keine Liste', (tester) async {
        ds.minutes['u1|default'] = 150;
        await pump(tester, locale: locale);
        expect(find.text(t.title), findsNothing);
        await openDialog(tester, t);
        expect(find.byType(AddAdjustmentModal), findsOneWidget);
        expect(find.byType(OvertimeCorrectionDialog), findsNothing);
        expect(find.text(t.legacyDescription), findsOneWidget);
        expect(find.text(t.note), findsNothing);
      });

      testWidgets('ledger: Knopf aktiv, leere Liste mit Text', (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        final button = tester.widget<ElevatedButton>(find.ancestor(
            of: find.text(t.button), matching: find.byType(ElevatedButton)));
        expect(button.onPressed, isNotNull);
        expect(find.text(t.title), findsOneWidget);
        expect(find.text(t.empty), findsOneWidget);
        await openDialog(tester, t);
        expect(find.byType(OvertimeCorrectionDialog), findsOneWidget);
        expect(find.text(t.description), findsOneWidget);
        expect(find.text(t.note), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('ledger: gefüllte Liste mit Datum, Betrag, Notiz',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        ds.corrections['u1|default'] = [
          OvertimeCorrection(
              id: 'a',
              date: DateTime(2027, 1, 5),
              amount: const Duration(minutes: -120),
              note: 'Abgleich'),
          OvertimeCorrection(
              id: 'b',
              date: DateTime(2027, 1, 5),
              amount: const Duration(minutes: 45)),
        ];
        await pump(tester, locale: locale);
        expect(find.text(t.empty), findsNothing);
        expect(find.text('-02:00'), findsOneWidget);
        expect(find.text('${t.date} · Abgleich'), findsOneWidget);
        expect(find.text('+00:45'), findsOneWidget);
        expect(find.text(t.date), findsOneWidget);
        expect(find.byTooltip(t.deleteTooltip), findsNWidgets(2));
      });

      testWidgets('Buchen: Zielwert heute, Saldo, Liste und Dashboard neu',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        await book(tester, t, minutes: 30, note: ' Abgleich ');
        expect(ds.correctionPosts, ['u1|default|2027-1-5|30| Abgleich ']);
        expect(find.byType(OvertimeCorrectionDialog), findsNothing);
        expect(find.text(t.booked), findsOneWidget);
        expect(find.text('+00:30'), findsOneWidget);
        expect(find.text('-02:00'), findsOneWidget);
        expect(find.text('${t.date} · Abgleich'), findsOneWidget);
        expect(_Dashboard.applied.single.balance, const Duration(minutes: 30));
        expect(_Dashboard.applied.single.date, DateTime(2027, 1, 5));
      });

      testWidgets('Buchen negativ', (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(0);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        await book(tester, t, hours: 1, minutes: 15, negative: true);
        expect(ds.correctionPosts.single, 'u1|default|2027-1-5|-75|');
        expect(find.text('-01:15'), findsNWidgets(2));
      });

      testWidgets('Differenz 0: Hinweis „unverändert“, nichts gebucht',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        await book(tester, t, hours: 2, minutes: 30);
        expect(find.text(t.unchanged), findsOneWidget);
        expect(find.byType(OvertimeCorrectionDialog), findsNothing);
        expect(ds.corrections, isEmpty);
        expect(find.text(t.empty), findsOneWidget);
      });

      testWidgets('invalid_note: Fehler am Feld, Dialog bleibt offen',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        ds.correctionError = const ApiException('addOvertimeCorrection', 400,
            code: 'invalid_note', field: 'note');
        await book(tester, t, note: 'x');
        expect(find.byType(OvertimeCorrectionDialog), findsOneWidget);
        expect(find.text(t.noteError), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
      });

      testWidgets('invalid_amount: Fehler am Stundenfeld', (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        ds.correctionError = const ApiException('addOvertimeCorrection', 400,
            code: 'invalid_amount', field: 'targetBalanceMs');
        await book(tester, t, hours: 99999);
        expect(find.byType(OvertimeCorrectionDialog), findsOneWidget);
        expect(find.text(t.amountError), findsOneWidget);
      });

      testWidgets('concurrent_update: „Bitte erneut versuchen“ im Dialog',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        ds.correctionError = const ApiException('addOvertimeCorrection', 409,
            code: 'concurrent_update');
        await book(tester, t, minutes: 30);
        expect(find.byType(OvertimeCorrectionDialog), findsOneWidget);
        expect(find.text(t.concurrent), findsOneWidget);

        // Wiederholen klappt mit derselben Eingabe.
        ds.correctionError = null;
        await tester.tap(find.text(t.save));
        await settle(tester);
        expect(find.byType(OvertimeCorrectionDialog), findsNothing);
        expect(find.text(t.booked), findsOneWidget);
      });

      testWidgets(
          'ledger_inactive: Dialog zu, Fehler-Snackbar, Saldo neu, '
          'danach alter Dialog', (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        // Das Backend hat das Profil zurückgestellt (Ledger gelöscht).
        ds.ledger.remove('u1|default');
        ds.minutes['u1|default'] = 20;
        await book(tester, t, minutes: 30);
        expect(find.byType(OvertimeCorrectionDialog), findsNothing);
        expectErrorSnackBar(tester, t.ledgerInactive);
        expect(find.text('+00:20'), findsOneWidget);
        expect(find.text(t.title), findsNothing);
        await tester.pump(const Duration(seconds: 5));
        await openDialog(tester, t);
        expect(find.byType(AddAdjustmentModal), findsOneWidget);
      });

      testWidgets('ohne Netz: Dialog zu, „Keine Verbindung“ als Fehler',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        ds.offline = true;
        await book(tester, t, minutes: 30);
        expect(find.byType(OvertimeCorrectionDialog), findsNothing);
        expectErrorSnackBar(tester, t.offline);
        expect(find.text('+02:30'), findsOneWidget);
        expect(find.textContaining('Exception'), findsNothing);
      });

      testWidgets('Serverfehler: allgemeine Meldung ohne Fehlertext',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        ds.correctionError = const ApiException('addOvertimeCorrection', 500);
        await book(tester, t, minutes: 30);
        expectErrorSnackBar(tester, t.saveFailed);
        expect(find.textContaining('500'), findsNothing);
      });

      testWidgets('Löschen mit Bestätigung: Liste und Saldo neu',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        await pump(tester, locale: locale);
        await openDialog(tester, t);
        await book(tester, t, minutes: 30);
        await tester.pump(const Duration(seconds: 5));
        expect(find.text('-02:00'), findsOneWidget);

        await tester.tap(find.byTooltip(t.deleteTooltip));
        await settle(tester);
        expect(find.text(t.deleteTitle), findsOneWidget);
        expect(find.text(t.deleteMessage), findsOneWidget);
        await tester.tap(find.text(t.deleteConfirm));
        await settle(tester);
        expect(ds.correctionDeletes, ['u1|default|k1']);
        expect(find.text(t.deleted), findsOneWidget);
        expect(find.text(t.empty), findsOneWidget);
        expect(find.text('+02:30'), findsOneWidget);
        expect(_Dashboard.reloads, 1);
      });

      testWidgets('Löschen abbrechen: nichts passiert', (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        ds.corrections['u1|default'] = [
          OvertimeCorrection(
              id: 'a',
              date: DateTime(2027, 1, 5),
              amount: const Duration(minutes: -120)),
        ];
        await pump(tester, locale: locale);
        await tester.tap(find.byTooltip(t.deleteTooltip));
        await settle(tester);
        await tester.tap(find.text(locale == 'de' ? 'Abbrechen' : 'Cancel'));
        await settle(tester);
        expect(ds.correctionDeletes, isEmpty);
        expect(find.text('-02:00'), findsOneWidget);
      });

      testWidgets('Löschen: schon gelöscht (not_found) → Meldung, Liste neu',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        ds.corrections['u1|default'] = [
          OvertimeCorrection(
              id: 'a',
              date: DateTime(2027, 1, 5),
              amount: const Duration(minutes: -120)),
        ];
        await pump(tester, locale: locale);
        // Auf einem anderen Gerät gelöscht.
        ds.corrections['u1|default'] = [];
        await tester.tap(find.byTooltip(t.deleteTooltip));
        await settle(tester);
        await tester.tap(find.text(t.deleteConfirm));
        await settle(tester);
        expectErrorSnackBar(tester, t.notFound);
        expect(find.text(t.empty), findsOneWidget);
      });

      testWidgets('Liste nicht ladbar: Meldung mit „Erneut versuchen“',
          (tester) async {
        ds.ledger['u1|default'] = _ledgerAt(150);
        ds.correctionError = const ApiException('getOvertimeCorrections', 500);
        await pump(tester, locale: locale);
        expect(find.text(t.loadFailed), findsOneWidget);
        ds.correctionError = null;
        await tester.tap(find.text(t.retry));
        await settle(tester);
        expect(find.text(t.loadFailed), findsNothing);
        expect(find.text(t.empty), findsOneWidget);
      });
    });
  }

  testWidgets('Gast ab 2027: Korrektur im lokalen Ledger, Löschen',
      (tester) async {
    await prefs.setInt('local_overtime_minutes', 90);
    await pump(tester, guest: true);
    expect(find.text('+01:30'), findsOneWidget);
    expect(find.text(_de.empty), findsOneWidget);
    await openDialog(tester, _de);
    await book(tester, _de, minutes: 30, note: 'Gast');
    expect(find.text(_de.booked), findsOneWidget);
    expect(find.text('+00:30'), findsOneWidget);
    expect(find.text('-01:00'), findsOneWidget);
    expect(find.text('${_de.date} · Gast'), findsOneWidget);
    expect(ds.correctionPosts, isEmpty);
    await tester.pump(const Duration(seconds: 5));

    await tester.tap(find.byTooltip(_de.deleteTooltip));
    await settle(tester);
    await tester.tap(find.text(_de.deleteConfirm));
    await settle(tester);
    expect(find.text(_de.empty), findsOneWidget);
    expect(find.text('+01:30'), findsOneWidget);
  });

  testWidgets('Gast vor 2027 (legacy): alter Dialog, keine Liste',
      (tester) async {
    await prefs.setInt('local_overtime_minutes', 90);
    // Gast-Ledger erst ab 2027-01-01: mit Uhr im Dezember bleibt legacy.
    await pump(tester, guest: true, today: DateTime(2026, 12, 31, 10));
    expect(find.text('+01:30'), findsOneWidget);
    expect(find.text(_de.title), findsNothing);
    await openDialog(tester, _de);
    expect(find.byType(AddAdjustmentModal), findsOneWidget);
  });

  testWidgets('dunkles Design: Dialog und Liste ohne Überlauf', (tester) async {
    ds.ledger['u1|default'] = _ledgerAt(150);
    ds.corrections['u1|default'] = [
      OvertimeCorrection(
          id: 'a',
          date: DateTime(2027, 1, 5),
          amount: const Duration(minutes: -120),
          note: 'x' * 200),
    ];
    await pump(tester, theme: AppTheme.darkTheme);
    expect(tester.takeException(), isNull);
    await openDialog(tester, _de);
    expect(tester.takeException(), isNull);
  });
}

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/services/home_widget_gateway.dart';
import '../../core/services/shortcut_service.dart';
import '../../core/services/pdf_report_service.dart';
import '../../core/services/assistant_query_inbox.dart';
import '../../core/services/timer_action_inbox.dart';
import '../../core/services/version_service.dart';
import '../../core/services/firestore_cache_reset.dart';
import 'settings_sync_provider.dart';
import 'clock_provider.dart';
import '../services/api_reachability.dart';
import '../../core/services/notification_service.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/startup_timer.dart';
import '../../core/utils/timezone_utils.dart';
import '../../data/datasources/remote/api_client.dart';
import '../../data/datasources/remote/api_data_source.dart';
import '../../data/datasources/remote/firestore_datasource.dart';
import '../../data/repositories/auth_repository_impl.dart';
import '../../data/repositories/caching_work_repository.dart';
import '../../data/repositories/analytics_repository.dart';
import '../../data/repositories/hybrid_overtime_repository_impl.dart';
import '../../data/repositories/hybrid_work_repository_impl.dart';
import '../../data/repositories/local_overtime_repository_impl.dart';
import '../../data/repositories/local_user_data_repository_impl.dart';
import '../../data/repositories/local_work_repository_impl.dart';
import '../../data/repositories/overtime_balance_gate.dart';
import '../../data/repositories/firebase_overtime_repository_impl.dart';
import '../../data/repositories/settings_repository_impl.dart';
import '../../data/repositories/settings_sync_queue.dart';
import '../../data/repositories/weekly_reflection_repository_impl.dart';
import '../../data/repositories/work_profile_repository_impl.dart';
import '../../data/repositories/work_location_history.dart';
import '../../data/repositories/work_repository_impl.dart';
import '../../domain/entities/user_entity.dart';
import '../../domain/entities/work_profile_entity.dart';
import '../../domain/repositories/auth_repository.dart';
import '../../domain/repositories/local_user_data_repository.dart';
import '../../domain/repositories/overtime_repository.dart';
import '../../domain/repositories/settings_repository.dart';
import '../../domain/repositories/weekly_reflection_repository.dart';
import '../../domain/repositories/work_profile_repository.dart';
import '../../domain/repositories/work_repository.dart';
import '../../domain/usecases/close_open_work_entry.dart';
import '../../domain/usecases/delete_account.dart';
import '../../domain/usecases/reauthenticate.dart';
import '../../domain/usecases/get_auth_state_changes.dart';
import '../../domain/usecases/get_open_past_work_entries.dart';
import '../../domain/usecases/get_theme_mode.dart';
import '../../domain/usecases/get_today_work_entry.dart';
import '../../domain/usecases/get_work_entries_for_month.dart';
import '../../domain/usecases/overtime_usecases.dart';
import '../../domain/usecases/save_work_entry.dart';
import '../../domain/usecases/set_theme_mode.dart';
import '../../domain/usecases/sign_in_with_google.dart';
import '../../domain/usecases/sign_out.dart';
import '../../domain/usecases/start_or_stop_timer.dart';
import '../../domain/usecases/toggle_break.dart';

part 'providers.g.dart';

//==============================================================================
// DATA SOURCES & 3RD PARTY
//==============================================================================

@Riverpod(keepAlive: true)
FirebaseAuth firebaseAuth(Ref ref) => FirebaseAuth.instance;

@Riverpod(keepAlive: true)
FirebaseFirestore firestore(Ref ref) => FirebaseFirestore.instance;

@Riverpod(keepAlive: true)
GoogleSignIn googleSignIn(Ref ref) {
  // GoogleSignIn.instance ist ein vorkonfiguriertes Singleton
  // Für Web wird die clientId aus der index.html meta-tag gelesen
  // Für Android/iOS wird die Konfiguration aus den nativen Config-Dateien gelesen
  return GoogleSignIn.instance;
}

@Riverpod(keepAlive: true)
SharedPreferences sharedPreferences(Ref ref) {
  throw UnimplementedError(
      'SharedPreferencesProvider muss in main.dart überschrieben werden!');
}

@riverpod
FirestoreDataSource firestoreDataSource(Ref ref) {
  return FirestoreDataSourceImpl(
    ref.watch(firebaseAuthProvider),
    ref.watch(firestoreProvider),
    ref.watch(googleSignInProvider),
  );
}

/// Erreichbarkeit der Backend-API (#580, Plan 4.4), eine Instanz je Prozess.
@Riverpod(keepAlive: true)
ApiReachability apiReachability(Ref ref) {
  final reachability = ApiReachability();
  ref.onDispose(reachability.dispose);
  return reachability;
}

@Riverpod(keepAlive: true)
http.Client httpClient(Ref ref) {
  // Misst in der Startphase die Dauer je API-Anfrage (#596) und meldet
  // Antworten/Netzwerkfehler an die Erreichbarkeit (#580), sonst nur
  // Durchreichen.
  final client = StartupTimingClient(
      ReachabilityClient(http.Client(), ref.watch(apiReachabilityProvider)));
  ref.onDispose(client.close);
  return client;
}

@riverpod
ApiClient apiClient(Ref ref) =>
    ApiClient(ref.watch(firebaseAuthProvider), ref.watch(httpClientProvider));

/// Datenzugriff (Work/Overtime/Settings) über die Backend-API; Auth/Profil
/// delegiert an die Firestore-DataSource. Ersetzt die Firestore-DataSource im
/// "remote"-Slot der Hybrid-Repositories.
@riverpod
ApiDataSource apiDataSource(Ref ref) => ApiDataSource(
    ref.watch(firestoreDataSourceProvider), ref.watch(apiClientProvider));

//==============================================================================
// SERVICES
//==============================================================================

@riverpod
VersionService versionService(Ref ref) {
  return VersionService(ref.watch(firestoreProvider));
}

@riverpod
NotificationService notificationService(Ref ref) {
  return NotificationService();
}

/// Briefkasten für Timer-Aktionen von außen (Notification-Button, Shortcut,
/// #274). Prozessweites Singleton, weil die Plugin-Callbacks vor dem
/// Widget-Baum feuern; im Test überschreibbar.
@Riverpod(keepAlive: true)
TimerActionInbox timerActionInbox(Ref ref) => TimerActionInbox.instance;

/// Briefkasten für Sprachabfragen des Assistant (#287). Prozessweites
/// Singleton wie [timerActionInbox]; im Test überschreibbar.
@Riverpod(keepAlive: true)
AssistantQueryInbox assistantQueryInbox(Ref ref) =>
    AssistantQueryInbox.instance;

/// App-Icon-Shortcuts „Einstempeln“/„Ausstempeln“ (#274, nur Android).
@Riverpod(keepAlive: true)
ShortcutService shortcutService(Ref ref) => ShortcutService();

/// PDF-Export der Berichte; im Test überschreibbar, damit Widget-Tests die
/// übergebenen Werte prüfen können (#535).
@Riverpod(keepAlive: true)
PdfReportService pdfReportService(Ref ref) => PdfReportService();

//==============================================================================
// REPOSITORIES
//==============================================================================

@riverpod
AuthRepository authRepository(Ref ref) {
  return AuthRepositoryImpl(ref.watch(firestoreDataSourceProvider));
}

/// Warteschlange der noch nicht gespeicherten Einstellungs-Änderungen (#597),
/// eine Instanz je Prozess: das Senden bleibt über Neuaufbauten von
/// [settingsRepository] (Profil-/Nutzerwechsel) hinweg serialisiert.
@Riverpod(keepAlive: true)
SettingsSyncQueue settingsSyncQueue(Ref ref) => SettingsSyncQueue(
      ref.watch(sharedPreferencesProvider),
      onSynced: () => ref.read(settingsRevisionProvider.notifier).bump(),
      onServerStateApplied: () {
        ref.read(settingsSyncTickProvider.notifier).bump();
        ref.read(settingsRevisionProvider.notifier).bump();
      },
    );

@riverpod
SettingsRepository settingsRepository(Ref ref) {
  final userId = ref.watch(firebaseAuthProvider).currentUser?.uid;
  final profileId = ref.watch(activeWorkProfileIdProvider);
  final repo = SettingsRepositoryImpl(
    ref.watch(sharedPreferencesProvider),
    ref.watch(apiDataSourceProvider),
    userId ?? 'local',
    profileId,
    ref.watch(settingsSyncQueueProvider),
    ref.watch(clockProvider),
  );
  // Beim Start/Login Server-Einstellungen in SharedPrefs übernehmen (Felder
  // mit ausstehender lokaler Änderung ausgenommen) und danach die
  // Warteschlange senden (#597).
  if (userId != null) {
    var disposed = false;
    ref.onDispose(() => disposed = true);
    // API wieder erreichbar (#580, Plan 4.4): ausstehende Änderungen senden
    // (bei leerer Warteschlange ohne Aufruf).
    final restored = ref.watch(apiReachabilityProvider).restored.listen((_) {
      if (!disposed) unawaited(repo.flush());
    });
    ref.onDispose(restored.cancel);
    repo.syncFromFirestore().then((changed) {
      // Nur das SettingsViewModel neu laden lassen (nicht dieses Repo).
      if (changed && !disposed) {
        ref.read(settingsSyncTickProvider.notifier).bump();
      }
    });
  }
  return repo;
}

@riverpod
WorkRepository workRepository(Ref ref) {
  final authState = ref.watch(authStateProvider);
  final userId = authState.asData?.value?.id;
  final profileId = ref.watch(activeWorkProfileIdProvider);
  final prefs = ref.watch(sharedPreferencesProvider);

  logger.i(
      '[workRepositoryProvider] Auth State geändert - userId: $userId, Profil: $profileId');

  final localRepository = LocalWorkRepositoryImpl(prefs);

  // Angemeldet: API-Repository mit Offline-Speicher je Nutzer und Profil
  // (#580); online liest es immer den Server.
  final firebaseRepository = userId != null
      ? CachingWorkRepository(
          inner: WorkRepositoryImpl(
            dataSource: ref.watch(apiDataSourceProvider),
            userId: userId,
            profileId: profileId,
          ),
          prefs: prefs,
          userId: userId,
          profileId: profileId,
          clock: ref.watch(clockProvider),
        )
      : localRepository;

  final history = ref.watch(workLocationHistoryProvider);

  return HybridWorkRepositoryImpl(
    firebaseRepository: firebaseRepository,
    localRepository: localRepository,
    userId: userId,
    onEntriesSeen: history.record,
  );
}

/// Zeitzone des Geräts für Backend-Anfragen (#537), im Test überschreibbar.
@Riverpod(keepAlive: true)
DeviceTimeZone deviceTimeZone(Ref ref) => const DeviceTimeZone();

/// Home-Office und Insights (#537) vom Backend. Ohne Anmeldung ohne
/// `ApiClient` (#598): die Tabs sind dann gesperrt, Aufrufe werfen
/// `NotSignedInException`. Login- und Profilwechsel bauen eine neue, gebundene
/// Instanz.
@riverpod
AnalyticsRepository analyticsRepository(Ref ref) {
  final signedIn = ref.watch(authStateProvider).asData?.value?.id != null;
  return AnalyticsRepository(
    // ApiClient nur angemeldet bauen (braucht FirebaseAuth).
    api: signedIn ? ref.watch(apiClientProvider) : null,
    profileId: signedIn ? ref.watch(activeWorkProfileIdProvider) : null,
    timeZone: ref.watch(deviceTimeZoneProvider),
  );
}

/// Verlauf der Arbeitsorte je Nutzer und Profil (#526) für die Vorschläge.
/// Wird aus den Einträgen gespeist, die [workRepository] ohnehin liest oder
/// speichert (kein zusätzlicher Lesezugriff).
@riverpod
WorkLocationHistory workLocationHistory(Ref ref) {
  final authState = ref.watch(authStateProvider);
  final userId = authState.asData?.value?.id;
  final profileId = ref.watch(activeWorkProfileIdProvider);
  return WorkLocationHistory(
    ref.watch(sharedPreferencesProvider),
    userId: userId ?? 'local',
    profileId: profileId,
  );
}

/// Sperre für den Saldo-Abruf während der Datenübernahme nach der Anmeldung
/// (#536, R6); eine Instanz je Prozess.
@Riverpod(keepAlive: true)
OvertimeBalanceGate overtimeBalanceGate(Ref ref) => OvertimeBalanceGate();

@riverpod
OvertimeRepository overtimeRepository(Ref ref) {
  final authState = ref.watch(authStateProvider);
  final userId = authState.asData?.value?.id;
  final profileId = ref.watch(activeWorkProfileIdProvider);
  final prefs = ref.watch(sharedPreferencesProvider);

  logger.i(
      '[overtimeRepositoryProvider] Auth State geändert - userId: $userId, Profil: $profileId');

  final clock = ref.watch(clockProvider);
  // Gast-Saldo (#536): „heute“ und Umstellungszeitpunkt aus der Uhr.
  final localRepository = LocalOvertimeRepositoryImpl(prefs, clock: clock);

  final firebaseRepository = userId != null
      ? FirebaseOvertimeRepositoryImpl(
          dataSource: ref.watch(apiDataSourceProvider),
          userId: userId,
          profileId: profileId,
          // Zuletzt bekannter Saldo je Nutzer und Profil für Offline (#573).
          prefs: prefs,
          // Saldo erst nach der Datenübernahme abrufen (#536, R6).
          gate: ref.watch(overtimeBalanceGateProvider),
          timeZone: ref.watch(deviceTimeZoneProvider).ianaName,
          clock: clock,
        )
      : localRepository;

  return HybridOvertimeRepositoryImpl(
    firebaseRepository: firebaseRepository,
    localRepository: localRepository,
    userId: userId,
  );
}

/// `null`, wenn kein Nutzer eingeloggt ist - anders als [WorkRepository]/
/// [OvertimeRepository] ohne Local-Fallback, da Wochen-Reflexionen ein
/// Premium-Feature sind und die UI ohnehin ein Login voraussetzt (#137).
@riverpod
WeeklyReflectionRepository? weeklyReflectionRepository(Ref ref) {
  final authState = ref.watch(authStateProvider);
  final userId = authState.asData?.value?.id;
  if (userId == null) return null;

  return WeeklyReflectionRepositoryImpl(
    dataSource: ref.watch(apiDataSourceProvider),
    userId: userId,
  );
}

/// `null`, wenn kein Nutzer eingeloggt ist - wie [WeeklyReflectionRepository]
/// ein Premium-Feature, das ein Login voraussetzt (#138).
@riverpod
WorkProfileRepository? workProfileRepository(Ref ref) {
  final authState = ref.watch(authStateProvider);
  final userId = authState.asData?.value?.id;
  if (userId == null) return null;

  return WorkProfileRepositoryImpl(
    dataSource: ref.watch(apiDataSourceProvider),
    userId: userId,
  );
}

//==============================================================================
// ARBEITSZEIT-PROFILE (siehe #138)
//==============================================================================

/// Alle Profile des Nutzers inkl. des stets vorhandenen Standard-Profils,
/// für den Profil-Wechsler in der UI.
@riverpod
Future<List<WorkProfileEntity>> workProfiles(Ref ref) async {
  final repository = ref.watch(workProfileRepositoryProvider);
  final profiles = [WorkProfileEntity.defaultProfile()];
  if (repository == null) return profiles;

  final additional = await repository.getAdditionalProfiles();
  return [...profiles, ...additional];
}

/// Das aktuell aktive Arbeitszeit-Profil (`null` = Standard-Profil). Wird
/// pro Nutzer in SharedPreferences gemerkt, damit ein App-Neustart nicht
/// unbemerkt auf das Standard-Profil zurückfällt (Gefahr fehlgeleiteter
/// Einträge, falls der Nutzer denkt, er sei noch im Zweitprofil).
final activeWorkProfileIdProvider =
    NotifierProvider<ActiveWorkProfileIdNotifier, String?>(
        ActiveWorkProfileIdNotifier.new);

class ActiveWorkProfileIdNotifier extends Notifier<String?> {
  static const _prefsKeyPrefix = 'active_work_profile_';

  @override
  String? build() {
    final userId = ref.watch(authStateProvider).asData?.value?.id;
    if (userId == null) return null;

    final prefs = ref.watch(sharedPreferencesProvider);
    final stored = prefs.getString('$_prefsKeyPrefix$userId');
    return (stored == null || stored == WorkProfileEntity.defaultProfileId)
        ? null
        : stored;
  }

  Future<void> setActiveProfile(String? profileId) async {
    final userId = ref.read(authStateProvider).asData?.value?.id;
    state = profileId;
    if (userId == null) return;

    final prefs = ref.read(sharedPreferencesProvider);
    if (profileId == null) {
      await prefs.remove('$_prefsKeyPrefix$userId');
    } else {
      await prefs.setString('$_prefsKeyPrefix$userId', profileId);
    }
  }
}

//==============================================================================
// USE CASES
//==============================================================================

// --- Auth ---
@riverpod
GetAuthStateChanges getAuthStateChangesUseCase(Ref ref) {
  return GetAuthStateChanges(ref.watch(authRepositoryProvider));
}

@riverpod
Stream<UserEntity?> authState(Ref ref) {
  final useCase = ref.watch(getAuthStateChangesUseCaseProvider);
  return useCase();
}

@riverpod
SignInWithGoogle signInWithGoogleUseCase(Ref ref) {
  return SignInWithGoogle(ref.watch(authRepositoryProvider));
}

@riverpod
SignOut signOutUseCase(Ref ref) {
  // Offline-Speicher der Einträge beim Abmelden entfernen (#580, F6); der
  // gemerkte Saldo bleibt (#573).
  return SignOut(
    ref.watch(authRepositoryProvider),
    localUserData: ref.watch(localUserDataRepositoryProvider),
    currentUserId: () => ref.read(firebaseAuthProvider).currentUser?.uid,
  );
}

/// Lokale Daten eines Nutzers (#581), aufgeräumt nach dem Löschen des Kontos.
@riverpod
LocalUserDataRepository localUserDataRepository(Ref ref) {
  return LocalUserDataRepositoryImpl(ref.watch(sharedPreferencesProvider));
}

/// Leert den lokalen Firestore-Cache beim nächsten Start nach dem Löschen
/// des Kontos (#589). Der Start selbst nutzt die Klasse direkt in `main.dart`.
@riverpod
FirestoreCacheReset firestoreCacheReset(Ref ref) {
  return FirestoreCacheReset(ref.watch(sharedPreferencesProvider));
}

@riverpod
DeleteAccount deleteAccountUseCase(Ref ref) {
  // Der angemeldete Nutzer wird erst beim Aufruf gelesen: vor dem Löschen
  // (wessen Daten) und danach (wirklich gelöscht?), siehe #581.
  return DeleteAccount(
    ref.watch(authRepositoryProvider),
    localUserData: ref.watch(localUserDataRepositoryProvider),
    currentUserId: () => ref.read(firebaseAuthProvider).currentUser?.uid,
    markFirestoreCacheForClearing:
        ref.watch(firestoreCacheResetProvider).markPending,
  );
}

@riverpod
Reauthenticate reauthenticateUseCase(Ref ref) {
  return Reauthenticate(ref.watch(authRepositoryProvider));
}

// --- Settings ---
@riverpod
GetThemeMode getThemeModeUseCase(Ref ref) {
  return GetThemeMode(ref.watch(settingsRepositoryProvider));
}

@riverpod
SetThemeMode setThemeModeUseCase(Ref ref) {
  return SetThemeMode(ref.watch(settingsRepositoryProvider));
}

// --- Work Entries ---
@riverpod
GetTodayWorkEntry getTodayWorkEntryUseCase(Ref ref) {
  return GetTodayWorkEntry(ref.watch(workRepositoryProvider),
      clock: ref.watch(clockProvider));
}

@riverpod
GetOpenPastWorkEntries getOpenPastWorkEntriesUseCase(Ref ref) {
  return GetOpenPastWorkEntries(ref.watch(workRepositoryProvider),
      clock: ref.watch(clockProvider));
}

@riverpod
CloseOpenWorkEntry closeOpenWorkEntryUseCase(Ref ref) {
  return CloseOpenWorkEntry(
      ref.watch(workRepositoryProvider), ref.watch(overtimeRepositoryProvider),
      clock: ref.watch(clockProvider));
}

@riverpod
SaveWorkEntry saveWorkEntryUseCase(Ref ref) {
  return SaveWorkEntry(ref.watch(workRepositoryProvider));
}

@riverpod
ToggleBreak toggleBreakUseCase(Ref ref) {
  return ToggleBreak(clock: ref.watch(clockProvider));
}

@riverpod
GetWorkEntriesForMonth getWorkEntriesForMonthUseCase(Ref ref) {
  return GetWorkEntriesForMonth(ref.watch(workRepositoryProvider));
}

@riverpod
StartOrStopTimer startOrStopTimerUseCase(Ref ref) {
  return StartOrStopTimer(ref.watch(workRepositoryProvider),
      clock: ref.watch(clockProvider));
}

// --- Overtime ---
@riverpod
GetOvertime getOvertimeUseCase(Ref ref) {
  return GetOvertime(ref.watch(overtimeRepositoryProvider));
}

@riverpod
UpdateOvertime updateOvertimeUseCase(Ref ref) {
  return UpdateOvertime(ref.watch(overtimeRepositoryProvider));
}

@riverpod
SetOvertime setOvertimeUseCase(Ref ref) {
  return SetOvertime(ref.watch(overtimeRepositoryProvider));
}

@riverpod
GetLastOvertimeUpdate getLastOvertimeUpdateUseCase(Ref ref) {
  return GetLastOvertimeUpdate(ref.watch(overtimeRepositoryProvider));
}

/// Schnittstelle zum Home-Screen-Widget (#276). Nur Android hat ein Widget;
/// sonst (Web, iOS, Desktop) ein No-op. Im Test überschreibbar.
@riverpod
HomeWidgetGateway homeWidgetGateway(Ref ref) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return PluginHomeWidgetGateway();
  }
  return const NoopHomeWidgetGateway();
}

// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(firebaseAuth)
const firebaseAuthProvider = FirebaseAuthProvider._();

final class FirebaseAuthProvider
    extends $FunctionalProvider<FirebaseAuth, FirebaseAuth, FirebaseAuth>
    with $Provider<FirebaseAuth> {
  const FirebaseAuthProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'firebaseAuthProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$firebaseAuthHash();

  @$internal
  @override
  $ProviderElement<FirebaseAuth> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  FirebaseAuth create(Ref ref) {
    return firebaseAuth(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FirebaseAuth value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FirebaseAuth>(value),
    );
  }
}

String _$firebaseAuthHash() => r'8c3e9d11b27110ca96130356b5ef4d5d34a5ffc2';

@ProviderFor(firestore)
const firestoreProvider = FirestoreProvider._();

final class FirestoreProvider extends $FunctionalProvider<FirebaseFirestore,
    FirebaseFirestore, FirebaseFirestore> with $Provider<FirebaseFirestore> {
  const FirestoreProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'firestoreProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$firestoreHash();

  @$internal
  @override
  $ProviderElement<FirebaseFirestore> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  FirebaseFirestore create(Ref ref) {
    return firestore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FirebaseFirestore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FirebaseFirestore>(value),
    );
  }
}

String _$firestoreHash() => r'864285def6284159b44f9598dcde96347e0c1dce';

@ProviderFor(googleSignIn)
const googleSignInProvider = GoogleSignInProvider._();

final class GoogleSignInProvider
    extends $FunctionalProvider<GoogleSignIn, GoogleSignIn, GoogleSignIn>
    with $Provider<GoogleSignIn> {
  const GoogleSignInProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'googleSignInProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$googleSignInHash();

  @$internal
  @override
  $ProviderElement<GoogleSignIn> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GoogleSignIn create(Ref ref) {
    return googleSignIn(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GoogleSignIn value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GoogleSignIn>(value),
    );
  }
}

String _$googleSignInHash() => r'6b68e7785a816a60cd0c722d8a0ef9c87c7cdc7d';

@ProviderFor(sharedPreferences)
const sharedPreferencesProvider = SharedPreferencesProvider._();

final class SharedPreferencesProvider extends $FunctionalProvider<
    SharedPreferences,
    SharedPreferences,
    SharedPreferences> with $Provider<SharedPreferences> {
  const SharedPreferencesProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'sharedPreferencesProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$sharedPreferencesHash();

  @$internal
  @override
  $ProviderElement<SharedPreferences> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SharedPreferences create(Ref ref) {
    return sharedPreferences(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SharedPreferences value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SharedPreferences>(value),
    );
  }
}

String _$sharedPreferencesHash() => r'f8324c100569e6c9e54b9728411ba0785251c75f';

@ProviderFor(firestoreDataSource)
const firestoreDataSourceProvider = FirestoreDataSourceProvider._();

final class FirestoreDataSourceProvider extends $FunctionalProvider<
    FirestoreDataSource,
    FirestoreDataSource,
    FirestoreDataSource> with $Provider<FirestoreDataSource> {
  const FirestoreDataSourceProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'firestoreDataSourceProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$firestoreDataSourceHash();

  @$internal
  @override
  $ProviderElement<FirestoreDataSource> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  FirestoreDataSource create(Ref ref) {
    return firestoreDataSource(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FirestoreDataSource value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FirestoreDataSource>(value),
    );
  }
}

String _$firestoreDataSourceHash() =>
    r'8c794a60f391c62f58c6da49f2a8d5576a9b093f';

/// Erreichbarkeit der Backend-API (#580, Plan 4.4), eine Instanz je Prozess.

@ProviderFor(apiReachability)
const apiReachabilityProvider = ApiReachabilityProvider._();

/// Erreichbarkeit der Backend-API (#580, Plan 4.4), eine Instanz je Prozess.

final class ApiReachabilityProvider extends $FunctionalProvider<ApiReachability,
    ApiReachability, ApiReachability> with $Provider<ApiReachability> {
  /// Erreichbarkeit der Backend-API (#580, Plan 4.4), eine Instanz je Prozess.
  const ApiReachabilityProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'apiReachabilityProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$apiReachabilityHash();

  @$internal
  @override
  $ProviderElement<ApiReachability> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ApiReachability create(Ref ref) {
    return apiReachability(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ApiReachability value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ApiReachability>(value),
    );
  }
}

String _$apiReachabilityHash() => r'49bd2aeec2fb4ec79ade9e188324c29057ad9dfc';

@ProviderFor(httpClient)
const httpClientProvider = HttpClientProvider._();

final class HttpClientProvider
    extends $FunctionalProvider<http.Client, http.Client, http.Client>
    with $Provider<http.Client> {
  const HttpClientProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'httpClientProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$httpClientHash();

  @$internal
  @override
  $ProviderElement<http.Client> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  http.Client create(Ref ref) {
    return httpClient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(http.Client value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<http.Client>(value),
    );
  }
}

String _$httpClientHash() => r'4eceacd661a5da9cad21e6f034af6db5b23f4b99';

@ProviderFor(apiClient)
const apiClientProvider = ApiClientProvider._();

final class ApiClientProvider
    extends $FunctionalProvider<ApiClient, ApiClient, ApiClient>
    with $Provider<ApiClient> {
  const ApiClientProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'apiClientProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$apiClientHash();

  @$internal
  @override
  $ProviderElement<ApiClient> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ApiClient create(Ref ref) {
    return apiClient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ApiClient value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ApiClient>(value),
    );
  }
}

String _$apiClientHash() => r'd0af502dd95074270d914aa97a95d3aa6cb91072';

/// Datenzugriff (Work/Overtime/Settings) über die Backend-API; Auth/Profil
/// delegiert an die Firestore-DataSource. Ersetzt die Firestore-DataSource im
/// "remote"-Slot der Hybrid-Repositories.

@ProviderFor(apiDataSource)
const apiDataSourceProvider = ApiDataSourceProvider._();

/// Datenzugriff (Work/Overtime/Settings) über die Backend-API; Auth/Profil
/// delegiert an die Firestore-DataSource. Ersetzt die Firestore-DataSource im
/// "remote"-Slot der Hybrid-Repositories.

final class ApiDataSourceProvider
    extends $FunctionalProvider<ApiDataSource, ApiDataSource, ApiDataSource>
    with $Provider<ApiDataSource> {
  /// Datenzugriff (Work/Overtime/Settings) über die Backend-API; Auth/Profil
  /// delegiert an die Firestore-DataSource. Ersetzt die Firestore-DataSource im
  /// "remote"-Slot der Hybrid-Repositories.
  const ApiDataSourceProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'apiDataSourceProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$apiDataSourceHash();

  @$internal
  @override
  $ProviderElement<ApiDataSource> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ApiDataSource create(Ref ref) {
    return apiDataSource(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ApiDataSource value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ApiDataSource>(value),
    );
  }
}

String _$apiDataSourceHash() => r'8c1a22ac204febbbdc3dcf10f5c6413ed8d406e9';

@ProviderFor(versionService)
const versionServiceProvider = VersionServiceProvider._();

final class VersionServiceProvider
    extends $FunctionalProvider<VersionService, VersionService, VersionService>
    with $Provider<VersionService> {
  const VersionServiceProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'versionServiceProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$versionServiceHash();

  @$internal
  @override
  $ProviderElement<VersionService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  VersionService create(Ref ref) {
    return versionService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(VersionService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<VersionService>(value),
    );
  }
}

String _$versionServiceHash() => r'756a954b4b8b851fa66cfb727ae6be25e8d3ebff';

@ProviderFor(notificationService)
const notificationServiceProvider = NotificationServiceProvider._();

final class NotificationServiceProvider extends $FunctionalProvider<
    NotificationService,
    NotificationService,
    NotificationService> with $Provider<NotificationService> {
  const NotificationServiceProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'notificationServiceProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$notificationServiceHash();

  @$internal
  @override
  $ProviderElement<NotificationService> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  NotificationService create(Ref ref) {
    return notificationService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NotificationService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NotificationService>(value),
    );
  }
}

String _$notificationServiceHash() =>
    r'cda5ea9d196dce85bee56839a4a0f035021752e3';

/// Briefkasten für Timer-Aktionen von außen (Notification-Button, Shortcut,
/// #274). Prozessweites Singleton, weil die Plugin-Callbacks vor dem
/// Widget-Baum feuern; im Test überschreibbar.

@ProviderFor(timerActionInbox)
const timerActionInboxProvider = TimerActionInboxProvider._();

/// Briefkasten für Timer-Aktionen von außen (Notification-Button, Shortcut,
/// #274). Prozessweites Singleton, weil die Plugin-Callbacks vor dem
/// Widget-Baum feuern; im Test überschreibbar.

final class TimerActionInboxProvider extends $FunctionalProvider<
    TimerActionInbox,
    TimerActionInbox,
    TimerActionInbox> with $Provider<TimerActionInbox> {
  /// Briefkasten für Timer-Aktionen von außen (Notification-Button, Shortcut,
  /// #274). Prozessweites Singleton, weil die Plugin-Callbacks vor dem
  /// Widget-Baum feuern; im Test überschreibbar.
  const TimerActionInboxProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'timerActionInboxProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$timerActionInboxHash();

  @$internal
  @override
  $ProviderElement<TimerActionInbox> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TimerActionInbox create(Ref ref) {
    return timerActionInbox(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TimerActionInbox value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TimerActionInbox>(value),
    );
  }
}

String _$timerActionInboxHash() => r'362a5e83cc486bf5ccffd0d6c82c76494285bfc4';

/// Briefkasten für Sprachabfragen des Assistant (#287). Prozessweites
/// Singleton wie [timerActionInbox]; im Test überschreibbar.

@ProviderFor(assistantQueryInbox)
const assistantQueryInboxProvider = AssistantQueryInboxProvider._();

/// Briefkasten für Sprachabfragen des Assistant (#287). Prozessweites
/// Singleton wie [timerActionInbox]; im Test überschreibbar.

final class AssistantQueryInboxProvider extends $FunctionalProvider<
    AssistantQueryInbox,
    AssistantQueryInbox,
    AssistantQueryInbox> with $Provider<AssistantQueryInbox> {
  /// Briefkasten für Sprachabfragen des Assistant (#287). Prozessweites
  /// Singleton wie [timerActionInbox]; im Test überschreibbar.
  const AssistantQueryInboxProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'assistantQueryInboxProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$assistantQueryInboxHash();

  @$internal
  @override
  $ProviderElement<AssistantQueryInbox> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AssistantQueryInbox create(Ref ref) {
    return assistantQueryInbox(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AssistantQueryInbox value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AssistantQueryInbox>(value),
    );
  }
}

String _$assistantQueryInboxHash() =>
    r'd0ff67499a8d42f8ce4afdcded1a21cec559c593';

/// App-Icon-Shortcuts „Einstempeln“/„Ausstempeln“ (#274, nur Android).

@ProviderFor(shortcutService)
const shortcutServiceProvider = ShortcutServiceProvider._();

/// App-Icon-Shortcuts „Einstempeln“/„Ausstempeln“ (#274, nur Android).

final class ShortcutServiceProvider extends $FunctionalProvider<ShortcutService,
    ShortcutService, ShortcutService> with $Provider<ShortcutService> {
  /// App-Icon-Shortcuts „Einstempeln“/„Ausstempeln“ (#274, nur Android).
  const ShortcutServiceProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'shortcutServiceProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$shortcutServiceHash();

  @$internal
  @override
  $ProviderElement<ShortcutService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ShortcutService create(Ref ref) {
    return shortcutService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ShortcutService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ShortcutService>(value),
    );
  }
}

String _$shortcutServiceHash() => r'6d96e1bd51bc4ec3b55e6a463315b28199275232';

/// PDF-Export der Berichte; im Test überschreibbar, damit Widget-Tests die
/// übergebenen Werte prüfen können (#535).

@ProviderFor(pdfReportService)
const pdfReportServiceProvider = PdfReportServiceProvider._();

/// PDF-Export der Berichte; im Test überschreibbar, damit Widget-Tests die
/// übergebenen Werte prüfen können (#535).

final class PdfReportServiceProvider extends $FunctionalProvider<
    PdfReportService,
    PdfReportService,
    PdfReportService> with $Provider<PdfReportService> {
  /// PDF-Export der Berichte; im Test überschreibbar, damit Widget-Tests die
  /// übergebenen Werte prüfen können (#535).
  const PdfReportServiceProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'pdfReportServiceProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$pdfReportServiceHash();

  @$internal
  @override
  $ProviderElement<PdfReportService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PdfReportService create(Ref ref) {
    return pdfReportService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PdfReportService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PdfReportService>(value),
    );
  }
}

String _$pdfReportServiceHash() => r'88c0a03f7d8f8b52daef3a5f0c7509d6346b31d2';

@ProviderFor(authRepository)
const authRepositoryProvider = AuthRepositoryProvider._();

final class AuthRepositoryProvider
    extends $FunctionalProvider<AuthRepository, AuthRepository, AuthRepository>
    with $Provider<AuthRepository> {
  const AuthRepositoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'authRepositoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$authRepositoryHash();

  @$internal
  @override
  $ProviderElement<AuthRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AuthRepository create(Ref ref) {
    return authRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AuthRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AuthRepository>(value),
    );
  }
}

String _$authRepositoryHash() => r'c70898d31a286230167c40d06d08c12c7429da5d';

/// Warteschlange der noch nicht gespeicherten Einstellungs-Änderungen (#597),
/// eine Instanz je Prozess: das Senden bleibt über Neuaufbauten von
/// [settingsRepository] (Profil-/Nutzerwechsel) hinweg serialisiert.

@ProviderFor(settingsSyncQueue)
const settingsSyncQueueProvider = SettingsSyncQueueProvider._();

/// Warteschlange der noch nicht gespeicherten Einstellungs-Änderungen (#597),
/// eine Instanz je Prozess: das Senden bleibt über Neuaufbauten von
/// [settingsRepository] (Profil-/Nutzerwechsel) hinweg serialisiert.

final class SettingsSyncQueueProvider extends $FunctionalProvider<
    SettingsSyncQueue,
    SettingsSyncQueue,
    SettingsSyncQueue> with $Provider<SettingsSyncQueue> {
  /// Warteschlange der noch nicht gespeicherten Einstellungs-Änderungen (#597),
  /// eine Instanz je Prozess: das Senden bleibt über Neuaufbauten von
  /// [settingsRepository] (Profil-/Nutzerwechsel) hinweg serialisiert.
  const SettingsSyncQueueProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'settingsSyncQueueProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$settingsSyncQueueHash();

  @$internal
  @override
  $ProviderElement<SettingsSyncQueue> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SettingsSyncQueue create(Ref ref) {
    return settingsSyncQueue(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SettingsSyncQueue value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SettingsSyncQueue>(value),
    );
  }
}

String _$settingsSyncQueueHash() => r'f898fd8d8f7a6875c5b1346cd2e6757de5b61ba8';

@ProviderFor(settingsRepository)
const settingsRepositoryProvider = SettingsRepositoryProvider._();

final class SettingsRepositoryProvider extends $FunctionalProvider<
    SettingsRepository,
    SettingsRepository,
    SettingsRepository> with $Provider<SettingsRepository> {
  const SettingsRepositoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'settingsRepositoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$settingsRepositoryHash();

  @$internal
  @override
  $ProviderElement<SettingsRepository> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SettingsRepository create(Ref ref) {
    return settingsRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SettingsRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SettingsRepository>(value),
    );
  }
}

String _$settingsRepositoryHash() =>
    r'c8b20561f3958d9ebd4fae6828fb2c8525e1a3ba';

@ProviderFor(workRepository)
const workRepositoryProvider = WorkRepositoryProvider._();

final class WorkRepositoryProvider
    extends $FunctionalProvider<WorkRepository, WorkRepository, WorkRepository>
    with $Provider<WorkRepository> {
  const WorkRepositoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'workRepositoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$workRepositoryHash();

  @$internal
  @override
  $ProviderElement<WorkRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  WorkRepository create(Ref ref) {
    return workRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WorkRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WorkRepository>(value),
    );
  }
}

String _$workRepositoryHash() => r'7d038c01e122c12a5391701e095a12723e2900a4';

/// Zeitzone des Geräts für Backend-Anfragen (#537), im Test überschreibbar.

@ProviderFor(deviceTimeZone)
const deviceTimeZoneProvider = DeviceTimeZoneProvider._();

/// Zeitzone des Geräts für Backend-Anfragen (#537), im Test überschreibbar.

final class DeviceTimeZoneProvider
    extends $FunctionalProvider<DeviceTimeZone, DeviceTimeZone, DeviceTimeZone>
    with $Provider<DeviceTimeZone> {
  /// Zeitzone des Geräts für Backend-Anfragen (#537), im Test überschreibbar.
  const DeviceTimeZoneProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'deviceTimeZoneProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$deviceTimeZoneHash();

  @$internal
  @override
  $ProviderElement<DeviceTimeZone> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DeviceTimeZone create(Ref ref) {
    return deviceTimeZone(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DeviceTimeZone value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DeviceTimeZone>(value),
    );
  }
}

String _$deviceTimeZoneHash() => r'fb1375a42d157b63b7f763bafe42e312035bfe3d';

/// Home-Office und Insights (#537) vom Backend. Ohne Anmeldung ohne
/// `ApiClient` (#598): die Tabs sind dann gesperrt, Aufrufe werfen
/// `NotSignedInException`. Login- und Profilwechsel bauen eine neue, gebundene
/// Instanz.

@ProviderFor(analyticsRepository)
const analyticsRepositoryProvider = AnalyticsRepositoryProvider._();

/// Home-Office und Insights (#537) vom Backend. Ohne Anmeldung ohne
/// `ApiClient` (#598): die Tabs sind dann gesperrt, Aufrufe werfen
/// `NotSignedInException`. Login- und Profilwechsel bauen eine neue, gebundene
/// Instanz.

final class AnalyticsRepositoryProvider extends $FunctionalProvider<
    AnalyticsRepository,
    AnalyticsRepository,
    AnalyticsRepository> with $Provider<AnalyticsRepository> {
  /// Home-Office und Insights (#537) vom Backend. Ohne Anmeldung ohne
  /// `ApiClient` (#598): die Tabs sind dann gesperrt, Aufrufe werfen
  /// `NotSignedInException`. Login- und Profilwechsel bauen eine neue, gebundene
  /// Instanz.
  const AnalyticsRepositoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'analyticsRepositoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$analyticsRepositoryHash();

  @$internal
  @override
  $ProviderElement<AnalyticsRepository> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AnalyticsRepository create(Ref ref) {
    return analyticsRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AnalyticsRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AnalyticsRepository>(value),
    );
  }
}

String _$analyticsRepositoryHash() =>
    r'afe8f016133bf1e0ce50772a778554855824f02d';

/// Verlauf der Arbeitsorte je Nutzer und Profil (#526) für die Vorschläge.
/// Wird aus den Einträgen gespeist, die [workRepository] ohnehin liest oder
/// speichert (kein zusätzlicher Lesezugriff).

@ProviderFor(workLocationHistory)
const workLocationHistoryProvider = WorkLocationHistoryProvider._();

/// Verlauf der Arbeitsorte je Nutzer und Profil (#526) für die Vorschläge.
/// Wird aus den Einträgen gespeist, die [workRepository] ohnehin liest oder
/// speichert (kein zusätzlicher Lesezugriff).

final class WorkLocationHistoryProvider extends $FunctionalProvider<
    WorkLocationHistory,
    WorkLocationHistory,
    WorkLocationHistory> with $Provider<WorkLocationHistory> {
  /// Verlauf der Arbeitsorte je Nutzer und Profil (#526) für die Vorschläge.
  /// Wird aus den Einträgen gespeist, die [workRepository] ohnehin liest oder
  /// speichert (kein zusätzlicher Lesezugriff).
  const WorkLocationHistoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'workLocationHistoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$workLocationHistoryHash();

  @$internal
  @override
  $ProviderElement<WorkLocationHistory> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  WorkLocationHistory create(Ref ref) {
    return workLocationHistory(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WorkLocationHistory value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WorkLocationHistory>(value),
    );
  }
}

String _$workLocationHistoryHash() =>
    r'db28968532097b08fc5261b3b803569166634880';

/// Sperre für den Saldo-Abruf während der Datenübernahme nach der Anmeldung
/// (#536, R6); eine Instanz je Prozess.

@ProviderFor(overtimeBalanceGate)
const overtimeBalanceGateProvider = OvertimeBalanceGateProvider._();

/// Sperre für den Saldo-Abruf während der Datenübernahme nach der Anmeldung
/// (#536, R6); eine Instanz je Prozess.

final class OvertimeBalanceGateProvider extends $FunctionalProvider<
    OvertimeBalanceGate,
    OvertimeBalanceGate,
    OvertimeBalanceGate> with $Provider<OvertimeBalanceGate> {
  /// Sperre für den Saldo-Abruf während der Datenübernahme nach der Anmeldung
  /// (#536, R6); eine Instanz je Prozess.
  const OvertimeBalanceGateProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'overtimeBalanceGateProvider',
          isAutoDispose: false,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$overtimeBalanceGateHash();

  @$internal
  @override
  $ProviderElement<OvertimeBalanceGate> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  OvertimeBalanceGate create(Ref ref) {
    return overtimeBalanceGate(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(OvertimeBalanceGate value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<OvertimeBalanceGate>(value),
    );
  }
}

String _$overtimeBalanceGateHash() =>
    r'4823fc60d02bb26a89c2839a4e07ea90385bcf91';

@ProviderFor(overtimeRepository)
const overtimeRepositoryProvider = OvertimeRepositoryProvider._();

final class OvertimeRepositoryProvider extends $FunctionalProvider<
    OvertimeRepository,
    OvertimeRepository,
    OvertimeRepository> with $Provider<OvertimeRepository> {
  const OvertimeRepositoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'overtimeRepositoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$overtimeRepositoryHash();

  @$internal
  @override
  $ProviderElement<OvertimeRepository> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  OvertimeRepository create(Ref ref) {
    return overtimeRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(OvertimeRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<OvertimeRepository>(value),
    );
  }
}

String _$overtimeRepositoryHash() =>
    r'7d820da4ea804b63d60817889c2f54964a748f4b';

/// `null`, wenn kein Nutzer eingeloggt ist - anders als [WorkRepository]/
/// [OvertimeRepository] ohne Local-Fallback, da Wochen-Reflexionen ein
/// Premium-Feature sind und die UI ohnehin ein Login voraussetzt (#137).

@ProviderFor(weeklyReflectionRepository)
const weeklyReflectionRepositoryProvider =
    WeeklyReflectionRepositoryProvider._();

/// `null`, wenn kein Nutzer eingeloggt ist - anders als [WorkRepository]/
/// [OvertimeRepository] ohne Local-Fallback, da Wochen-Reflexionen ein
/// Premium-Feature sind und die UI ohnehin ein Login voraussetzt (#137).

final class WeeklyReflectionRepositoryProvider extends $FunctionalProvider<
    WeeklyReflectionRepository?,
    WeeklyReflectionRepository?,
    WeeklyReflectionRepository?> with $Provider<WeeklyReflectionRepository?> {
  /// `null`, wenn kein Nutzer eingeloggt ist - anders als [WorkRepository]/
  /// [OvertimeRepository] ohne Local-Fallback, da Wochen-Reflexionen ein
  /// Premium-Feature sind und die UI ohnehin ein Login voraussetzt (#137).
  const WeeklyReflectionRepositoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'weeklyReflectionRepositoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$weeklyReflectionRepositoryHash();

  @$internal
  @override
  $ProviderElement<WeeklyReflectionRepository?> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  WeeklyReflectionRepository? create(Ref ref) {
    return weeklyReflectionRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WeeklyReflectionRepository? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WeeklyReflectionRepository?>(value),
    );
  }
}

String _$weeklyReflectionRepositoryHash() =>
    r'caa22074ec2760b432dba9deafa0f2a2fcbd4640';

/// `null`, wenn kein Nutzer eingeloggt ist - wie [WeeklyReflectionRepository]
/// ein Premium-Feature, das ein Login voraussetzt (#138).

@ProviderFor(workProfileRepository)
const workProfileRepositoryProvider = WorkProfileRepositoryProvider._();

/// `null`, wenn kein Nutzer eingeloggt ist - wie [WeeklyReflectionRepository]
/// ein Premium-Feature, das ein Login voraussetzt (#138).

final class WorkProfileRepositoryProvider extends $FunctionalProvider<
    WorkProfileRepository?,
    WorkProfileRepository?,
    WorkProfileRepository?> with $Provider<WorkProfileRepository?> {
  /// `null`, wenn kein Nutzer eingeloggt ist - wie [WeeklyReflectionRepository]
  /// ein Premium-Feature, das ein Login voraussetzt (#138).
  const WorkProfileRepositoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'workProfileRepositoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$workProfileRepositoryHash();

  @$internal
  @override
  $ProviderElement<WorkProfileRepository?> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  WorkProfileRepository? create(Ref ref) {
    return workProfileRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WorkProfileRepository? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WorkProfileRepository?>(value),
    );
  }
}

String _$workProfileRepositoryHash() =>
    r'8ae78af8b649cd469d6cc8999413ef245201907b';

/// Alle Profile des Nutzers inkl. des stets vorhandenen Standard-Profils,
/// für den Profil-Wechsler in der UI.

@ProviderFor(workProfiles)
const workProfilesProvider = WorkProfilesProvider._();

/// Alle Profile des Nutzers inkl. des stets vorhandenen Standard-Profils,
/// für den Profil-Wechsler in der UI.

final class WorkProfilesProvider extends $FunctionalProvider<
        AsyncValue<List<WorkProfileEntity>>,
        List<WorkProfileEntity>,
        FutureOr<List<WorkProfileEntity>>>
    with
        $FutureModifier<List<WorkProfileEntity>>,
        $FutureProvider<List<WorkProfileEntity>> {
  /// Alle Profile des Nutzers inkl. des stets vorhandenen Standard-Profils,
  /// für den Profil-Wechsler in der UI.
  const WorkProfilesProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'workProfilesProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$workProfilesHash();

  @$internal
  @override
  $FutureProviderElement<List<WorkProfileEntity>> $createElement(
          $ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<List<WorkProfileEntity>> create(Ref ref) {
    return workProfiles(ref);
  }
}

String _$workProfilesHash() => r'4611511e2e740db34fffb3cc6bc28111d2268763';

@ProviderFor(getAuthStateChangesUseCase)
const getAuthStateChangesUseCaseProvider =
    GetAuthStateChangesUseCaseProvider._();

final class GetAuthStateChangesUseCaseProvider extends $FunctionalProvider<
    GetAuthStateChanges,
    GetAuthStateChanges,
    GetAuthStateChanges> with $Provider<GetAuthStateChanges> {
  const GetAuthStateChangesUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'getAuthStateChangesUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$getAuthStateChangesUseCaseHash();

  @$internal
  @override
  $ProviderElement<GetAuthStateChanges> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GetAuthStateChanges create(Ref ref) {
    return getAuthStateChangesUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GetAuthStateChanges value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GetAuthStateChanges>(value),
    );
  }
}

String _$getAuthStateChangesUseCaseHash() =>
    r'bf7bbf319ae6847141c8809c2aff872414959612';

@ProviderFor(authState)
const authStateProvider = AuthStateProvider._();

final class AuthStateProvider extends $FunctionalProvider<
        AsyncValue<UserEntity?>, UserEntity?, Stream<UserEntity?>>
    with $FutureModifier<UserEntity?>, $StreamProvider<UserEntity?> {
  const AuthStateProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'authStateProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$authStateHash();

  @$internal
  @override
  $StreamProviderElement<UserEntity?> $createElement(
          $ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<UserEntity?> create(Ref ref) {
    return authState(ref);
  }
}

String _$authStateHash() => r'cc8c06b81674631de67c15f23fa1ae48ad242ca7';

@ProviderFor(signInWithGoogleUseCase)
const signInWithGoogleUseCaseProvider = SignInWithGoogleUseCaseProvider._();

final class SignInWithGoogleUseCaseProvider extends $FunctionalProvider<
    SignInWithGoogle,
    SignInWithGoogle,
    SignInWithGoogle> with $Provider<SignInWithGoogle> {
  const SignInWithGoogleUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'signInWithGoogleUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$signInWithGoogleUseCaseHash();

  @$internal
  @override
  $ProviderElement<SignInWithGoogle> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SignInWithGoogle create(Ref ref) {
    return signInWithGoogleUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SignInWithGoogle value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SignInWithGoogle>(value),
    );
  }
}

String _$signInWithGoogleUseCaseHash() =>
    r'6001dd6f5babe8a3a80b9160392511ac27a1eed7';

@ProviderFor(signOutUseCase)
const signOutUseCaseProvider = SignOutUseCaseProvider._();

final class SignOutUseCaseProvider
    extends $FunctionalProvider<SignOut, SignOut, SignOut>
    with $Provider<SignOut> {
  const SignOutUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'signOutUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$signOutUseCaseHash();

  @$internal
  @override
  $ProviderElement<SignOut> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SignOut create(Ref ref) {
    return signOutUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SignOut value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SignOut>(value),
    );
  }
}

String _$signOutUseCaseHash() => r'3bed81504ce4ae4cb01b282cc35b0088ecab9433';

/// Lokale Daten eines Nutzers (#581), aufgeräumt nach dem Löschen des Kontos.

@ProviderFor(localUserDataRepository)
const localUserDataRepositoryProvider = LocalUserDataRepositoryProvider._();

/// Lokale Daten eines Nutzers (#581), aufgeräumt nach dem Löschen des Kontos.

final class LocalUserDataRepositoryProvider extends $FunctionalProvider<
    LocalUserDataRepository,
    LocalUserDataRepository,
    LocalUserDataRepository> with $Provider<LocalUserDataRepository> {
  /// Lokale Daten eines Nutzers (#581), aufgeräumt nach dem Löschen des Kontos.
  const LocalUserDataRepositoryProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'localUserDataRepositoryProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$localUserDataRepositoryHash();

  @$internal
  @override
  $ProviderElement<LocalUserDataRepository> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  LocalUserDataRepository create(Ref ref) {
    return localUserDataRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LocalUserDataRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LocalUserDataRepository>(value),
    );
  }
}

String _$localUserDataRepositoryHash() =>
    r'ff035e59ddc382583241e9869f9e52c9d269368e';

/// Leert den lokalen Firestore-Cache beim nächsten Start nach dem Löschen
/// des Kontos (#589). Der Start selbst nutzt die Klasse direkt in `main.dart`.

@ProviderFor(firestoreCacheReset)
const firestoreCacheResetProvider = FirestoreCacheResetProvider._();

/// Leert den lokalen Firestore-Cache beim nächsten Start nach dem Löschen
/// des Kontos (#589). Der Start selbst nutzt die Klasse direkt in `main.dart`.

final class FirestoreCacheResetProvider extends $FunctionalProvider<
    FirestoreCacheReset,
    FirestoreCacheReset,
    FirestoreCacheReset> with $Provider<FirestoreCacheReset> {
  /// Leert den lokalen Firestore-Cache beim nächsten Start nach dem Löschen
  /// des Kontos (#589). Der Start selbst nutzt die Klasse direkt in `main.dart`.
  const FirestoreCacheResetProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'firestoreCacheResetProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$firestoreCacheResetHash();

  @$internal
  @override
  $ProviderElement<FirestoreCacheReset> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  FirestoreCacheReset create(Ref ref) {
    return firestoreCacheReset(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FirestoreCacheReset value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FirestoreCacheReset>(value),
    );
  }
}

String _$firestoreCacheResetHash() =>
    r'adda8ddebebe88ccbf7daf5db28cbf714ffa23db';

@ProviderFor(deleteAccountUseCase)
const deleteAccountUseCaseProvider = DeleteAccountUseCaseProvider._();

final class DeleteAccountUseCaseProvider
    extends $FunctionalProvider<DeleteAccount, DeleteAccount, DeleteAccount>
    with $Provider<DeleteAccount> {
  const DeleteAccountUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'deleteAccountUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$deleteAccountUseCaseHash();

  @$internal
  @override
  $ProviderElement<DeleteAccount> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DeleteAccount create(Ref ref) {
    return deleteAccountUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DeleteAccount value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DeleteAccount>(value),
    );
  }
}

String _$deleteAccountUseCaseHash() =>
    r'8e6d2f59188cd5b0b45e6752fbee3d593b94ec26';

@ProviderFor(reauthenticateUseCase)
const reauthenticateUseCaseProvider = ReauthenticateUseCaseProvider._();

final class ReauthenticateUseCaseProvider
    extends $FunctionalProvider<Reauthenticate, Reauthenticate, Reauthenticate>
    with $Provider<Reauthenticate> {
  const ReauthenticateUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'reauthenticateUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$reauthenticateUseCaseHash();

  @$internal
  @override
  $ProviderElement<Reauthenticate> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Reauthenticate create(Ref ref) {
    return reauthenticateUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Reauthenticate value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Reauthenticate>(value),
    );
  }
}

String _$reauthenticateUseCaseHash() =>
    r'b950bc62e28ee4f659e8d58c5334ec4e82d87689';

@ProviderFor(getThemeModeUseCase)
const getThemeModeUseCaseProvider = GetThemeModeUseCaseProvider._();

final class GetThemeModeUseCaseProvider
    extends $FunctionalProvider<GetThemeMode, GetThemeMode, GetThemeMode>
    with $Provider<GetThemeMode> {
  const GetThemeModeUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'getThemeModeUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$getThemeModeUseCaseHash();

  @$internal
  @override
  $ProviderElement<GetThemeMode> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GetThemeMode create(Ref ref) {
    return getThemeModeUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GetThemeMode value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GetThemeMode>(value),
    );
  }
}

String _$getThemeModeUseCaseHash() =>
    r'875809a1996729cf44843e83bb83a33369d5f6ba';

@ProviderFor(setThemeModeUseCase)
const setThemeModeUseCaseProvider = SetThemeModeUseCaseProvider._();

final class SetThemeModeUseCaseProvider
    extends $FunctionalProvider<SetThemeMode, SetThemeMode, SetThemeMode>
    with $Provider<SetThemeMode> {
  const SetThemeModeUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'setThemeModeUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$setThemeModeUseCaseHash();

  @$internal
  @override
  $ProviderElement<SetThemeMode> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SetThemeMode create(Ref ref) {
    return setThemeModeUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SetThemeMode value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SetThemeMode>(value),
    );
  }
}

String _$setThemeModeUseCaseHash() =>
    r'1e09916a86847fb2d2e7c4200824938b0449761e';

@ProviderFor(getTodayWorkEntryUseCase)
const getTodayWorkEntryUseCaseProvider = GetTodayWorkEntryUseCaseProvider._();

final class GetTodayWorkEntryUseCaseProvider extends $FunctionalProvider<
    GetTodayWorkEntry,
    GetTodayWorkEntry,
    GetTodayWorkEntry> with $Provider<GetTodayWorkEntry> {
  const GetTodayWorkEntryUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'getTodayWorkEntryUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$getTodayWorkEntryUseCaseHash();

  @$internal
  @override
  $ProviderElement<GetTodayWorkEntry> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GetTodayWorkEntry create(Ref ref) {
    return getTodayWorkEntryUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GetTodayWorkEntry value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GetTodayWorkEntry>(value),
    );
  }
}

String _$getTodayWorkEntryUseCaseHash() =>
    r'dde53bb0a8325b8881666a6679c270f95af3e460';

@ProviderFor(getOpenPastWorkEntriesUseCase)
const getOpenPastWorkEntriesUseCaseProvider =
    GetOpenPastWorkEntriesUseCaseProvider._();

final class GetOpenPastWorkEntriesUseCaseProvider extends $FunctionalProvider<
    GetOpenPastWorkEntries,
    GetOpenPastWorkEntries,
    GetOpenPastWorkEntries> with $Provider<GetOpenPastWorkEntries> {
  const GetOpenPastWorkEntriesUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'getOpenPastWorkEntriesUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$getOpenPastWorkEntriesUseCaseHash();

  @$internal
  @override
  $ProviderElement<GetOpenPastWorkEntries> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GetOpenPastWorkEntries create(Ref ref) {
    return getOpenPastWorkEntriesUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GetOpenPastWorkEntries value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GetOpenPastWorkEntries>(value),
    );
  }
}

String _$getOpenPastWorkEntriesUseCaseHash() =>
    r'23c13854e854b6a7312507252b2c911653d0dcd2';

@ProviderFor(closeOpenWorkEntryUseCase)
const closeOpenWorkEntryUseCaseProvider = CloseOpenWorkEntryUseCaseProvider._();

final class CloseOpenWorkEntryUseCaseProvider extends $FunctionalProvider<
    CloseOpenWorkEntry,
    CloseOpenWorkEntry,
    CloseOpenWorkEntry> with $Provider<CloseOpenWorkEntry> {
  const CloseOpenWorkEntryUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'closeOpenWorkEntryUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$closeOpenWorkEntryUseCaseHash();

  @$internal
  @override
  $ProviderElement<CloseOpenWorkEntry> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  CloseOpenWorkEntry create(Ref ref) {
    return closeOpenWorkEntryUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CloseOpenWorkEntry value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CloseOpenWorkEntry>(value),
    );
  }
}

String _$closeOpenWorkEntryUseCaseHash() =>
    r'f1e6519c3dc9599c8a3d82695cad502a39fcf28a';

@ProviderFor(saveWorkEntryUseCase)
const saveWorkEntryUseCaseProvider = SaveWorkEntryUseCaseProvider._();

final class SaveWorkEntryUseCaseProvider
    extends $FunctionalProvider<SaveWorkEntry, SaveWorkEntry, SaveWorkEntry>
    with $Provider<SaveWorkEntry> {
  const SaveWorkEntryUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'saveWorkEntryUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$saveWorkEntryUseCaseHash();

  @$internal
  @override
  $ProviderElement<SaveWorkEntry> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SaveWorkEntry create(Ref ref) {
    return saveWorkEntryUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SaveWorkEntry value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SaveWorkEntry>(value),
    );
  }
}

String _$saveWorkEntryUseCaseHash() =>
    r'822f82b9ad54a254e8a10d23590818a56217d2ce';

@ProviderFor(toggleBreakUseCase)
const toggleBreakUseCaseProvider = ToggleBreakUseCaseProvider._();

final class ToggleBreakUseCaseProvider
    extends $FunctionalProvider<ToggleBreak, ToggleBreak, ToggleBreak>
    with $Provider<ToggleBreak> {
  const ToggleBreakUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'toggleBreakUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$toggleBreakUseCaseHash();

  @$internal
  @override
  $ProviderElement<ToggleBreak> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ToggleBreak create(Ref ref) {
    return toggleBreakUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ToggleBreak value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ToggleBreak>(value),
    );
  }
}

String _$toggleBreakUseCaseHash() =>
    r'e7aaa46859efbd7e3f20865699004c0ed1b0620a';

@ProviderFor(getWorkEntriesForMonthUseCase)
const getWorkEntriesForMonthUseCaseProvider =
    GetWorkEntriesForMonthUseCaseProvider._();

final class GetWorkEntriesForMonthUseCaseProvider extends $FunctionalProvider<
    GetWorkEntriesForMonth,
    GetWorkEntriesForMonth,
    GetWorkEntriesForMonth> with $Provider<GetWorkEntriesForMonth> {
  const GetWorkEntriesForMonthUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'getWorkEntriesForMonthUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$getWorkEntriesForMonthUseCaseHash();

  @$internal
  @override
  $ProviderElement<GetWorkEntriesForMonth> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GetWorkEntriesForMonth create(Ref ref) {
    return getWorkEntriesForMonthUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GetWorkEntriesForMonth value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GetWorkEntriesForMonth>(value),
    );
  }
}

String _$getWorkEntriesForMonthUseCaseHash() =>
    r'8df8919bf44e55cc74b00862746042761d2b284c';

@ProviderFor(startOrStopTimerUseCase)
const startOrStopTimerUseCaseProvider = StartOrStopTimerUseCaseProvider._();

final class StartOrStopTimerUseCaseProvider extends $FunctionalProvider<
    StartOrStopTimer,
    StartOrStopTimer,
    StartOrStopTimer> with $Provider<StartOrStopTimer> {
  const StartOrStopTimerUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'startOrStopTimerUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$startOrStopTimerUseCaseHash();

  @$internal
  @override
  $ProviderElement<StartOrStopTimer> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  StartOrStopTimer create(Ref ref) {
    return startOrStopTimerUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(StartOrStopTimer value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<StartOrStopTimer>(value),
    );
  }
}

String _$startOrStopTimerUseCaseHash() =>
    r'752ed93281064952520a951ac94b1add83802557';

@ProviderFor(getOvertimeUseCase)
const getOvertimeUseCaseProvider = GetOvertimeUseCaseProvider._();

final class GetOvertimeUseCaseProvider
    extends $FunctionalProvider<GetOvertime, GetOvertime, GetOvertime>
    with $Provider<GetOvertime> {
  const GetOvertimeUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'getOvertimeUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$getOvertimeUseCaseHash();

  @$internal
  @override
  $ProviderElement<GetOvertime> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GetOvertime create(Ref ref) {
    return getOvertimeUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GetOvertime value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GetOvertime>(value),
    );
  }
}

String _$getOvertimeUseCaseHash() =>
    r'afc8e224ff7b14ae34d4ff7f3eb4524b44ba5b24';

@ProviderFor(updateOvertimeUseCase)
const updateOvertimeUseCaseProvider = UpdateOvertimeUseCaseProvider._();

final class UpdateOvertimeUseCaseProvider
    extends $FunctionalProvider<UpdateOvertime, UpdateOvertime, UpdateOvertime>
    with $Provider<UpdateOvertime> {
  const UpdateOvertimeUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'updateOvertimeUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$updateOvertimeUseCaseHash();

  @$internal
  @override
  $ProviderElement<UpdateOvertime> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  UpdateOvertime create(Ref ref) {
    return updateOvertimeUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdateOvertime value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdateOvertime>(value),
    );
  }
}

String _$updateOvertimeUseCaseHash() =>
    r'9906c542f68f20872623d95f2b0d19425c4f25bd';

@ProviderFor(setOvertimeUseCase)
const setOvertimeUseCaseProvider = SetOvertimeUseCaseProvider._();

final class SetOvertimeUseCaseProvider
    extends $FunctionalProvider<SetOvertime, SetOvertime, SetOvertime>
    with $Provider<SetOvertime> {
  const SetOvertimeUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'setOvertimeUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$setOvertimeUseCaseHash();

  @$internal
  @override
  $ProviderElement<SetOvertime> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SetOvertime create(Ref ref) {
    return setOvertimeUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SetOvertime value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SetOvertime>(value),
    );
  }
}

String _$setOvertimeUseCaseHash() =>
    r'936ce8199bf7b8f484def7a3fbd09c3877cc1da4';

@ProviderFor(getLastOvertimeUpdateUseCase)
const getLastOvertimeUpdateUseCaseProvider =
    GetLastOvertimeUpdateUseCaseProvider._();

final class GetLastOvertimeUpdateUseCaseProvider extends $FunctionalProvider<
    GetLastOvertimeUpdate,
    GetLastOvertimeUpdate,
    GetLastOvertimeUpdate> with $Provider<GetLastOvertimeUpdate> {
  const GetLastOvertimeUpdateUseCaseProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'getLastOvertimeUpdateUseCaseProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$getLastOvertimeUpdateUseCaseHash();

  @$internal
  @override
  $ProviderElement<GetLastOvertimeUpdate> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GetLastOvertimeUpdate create(Ref ref) {
    return getLastOvertimeUpdateUseCase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GetLastOvertimeUpdate value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GetLastOvertimeUpdate>(value),
    );
  }
}

String _$getLastOvertimeUpdateUseCaseHash() =>
    r'1acfcd3c1c348feed234c9692ed3dba1b77418ee';

/// Schnittstelle zum Home-Screen-Widget (#276). Nur Android hat ein Widget;
/// sonst (Web, iOS, Desktop) ein No-op. Im Test überschreibbar.

@ProviderFor(homeWidgetGateway)
const homeWidgetGatewayProvider = HomeWidgetGatewayProvider._();

/// Schnittstelle zum Home-Screen-Widget (#276). Nur Android hat ein Widget;
/// sonst (Web, iOS, Desktop) ein No-op. Im Test überschreibbar.

final class HomeWidgetGatewayProvider extends $FunctionalProvider<
    HomeWidgetGateway,
    HomeWidgetGateway,
    HomeWidgetGateway> with $Provider<HomeWidgetGateway> {
  /// Schnittstelle zum Home-Screen-Widget (#276). Nur Android hat ein Widget;
  /// sonst (Web, iOS, Desktop) ein No-op. Im Test überschreibbar.
  const HomeWidgetGatewayProvider._()
      : super(
          from: null,
          argument: null,
          retry: null,
          name: r'homeWidgetGatewayProvider',
          isAutoDispose: true,
          dependencies: null,
          $allTransitiveDependencies: null,
        );

  @override
  String debugGetCreateSourceHash() => _$homeWidgetGatewayHash();

  @$internal
  @override
  $ProviderElement<HomeWidgetGateway> $createElement(
          $ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  HomeWidgetGateway create(Ref ref) {
    return homeWidgetGateway(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(HomeWidgetGateway value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<HomeWidgetGateway>(value),
    );
  }
}

String _$homeWidgetGatewayHash() => r'9414bb0888bbdd744a08c30ac4da9846c49faaa1';

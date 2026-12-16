import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_work_time/core/providers/clock_provider.dart';
import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/providers/settings_sync_provider.dart';
import 'package:flutter_work_time/core/providers/subscription_provider.dart';
import 'package:flutter_work_time/domain/entities/user_entity.dart';
import 'package:flutter_work_time/presentation/state/trend_state.dart';
import 'package:flutter_work_time/presentation/view_models/settings_view_model.dart';
import 'package:flutter_work_time/presentation/view_models/trend_view_model.dart';

import '../../support/trend_fixture.dart';

// #597: Berichte laden erst, wenn eine gerade geänderte Einstellung beim
// Server liegt (`whenSynced`), und laden nach dem Ereignis „Einstellungen
// gespeichert“ (`settingsRevisionProvider`) neu. Beispiel Trend; Berichte,
// Urlaubsbilanz, Insights und Jahresvergleich nutzen denselben Weg
// (`awaitSettingsSynced`, `ref.listen(settingsRevisionProvider)`).

/// Einstellungen, deren Speichern noch unterwegs ist, bis [release].
class _PendingSettings extends NoOpSettingsRepository {
  Completer<void>? hold;
  int waits = 0;

  void release() => hold?.complete();

  @override
  Future<void>? whenSynced({Duration timeout = const Duration(seconds: 5)}) {
    waits++;
    return hold?.future;
  }
}

class _DefaultProfile extends ActiveWorkProfileIdNotifier {
  @override
  String? build() => null;
}

const _user = UserEntity(id: 'u1', email: 'a@b.c');

void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  late ProviderContainer container;
  late FakeTrendApi api;
  late _PendingSettings settings;

  setUp(() {
    final now = DateTime(2026, 11, 12, 10);
    settings = _PendingSettings();
    api = FakeTrendApi(
        (c) => Future.value(trendJson(c.date, c.granularity.apiValue)));
    container = ProviderContainer(overrides: [
      clockProvider.overrideWithValue(() => now),
      apiClientProvider.overrideWithValue(api),
      settingsRepositoryProvider.overrideWithValue(settings),
      activeWorkProfileIdProvider.overrideWith(_DefaultProfile.new),
      isPremiumProvider.overrideWith((ref) => true),
      authStateProvider.overrideWith((ref) => Stream.value(_user)),
    ]);
  });

  tearDown(() => container.dispose());

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> ready() async {
    container.listen(authStateProvider, (_, __) {});
    container.listen(trendViewModelProvider, (_, __) {});
    await settle();
  }

  test('lädt erst, wenn die Einstellungen gespeichert sind', () async {
    await ready();
    settings.hold = Completer<void>();
    container.read(trendViewModelProvider.notifier).ensureLoaded();
    await settle();
    expect(settings.waits, 1);
    expect(api.calls, isEmpty, reason: 'Speichern noch unterwegs');
    expect(container.read(trendViewModelProvider).status, TrendStatus.loading);

    settings.release();
    await settle();
    expect(api.calls, hasLength(1));
    expect(container.read(trendViewModelProvider).status, TrendStatus.data);
  });

  test('„Einstellungen gespeichert“ lädt eine geladene Ansicht neu', () async {
    await ready();
    container.read(trendViewModelProvider.notifier).ensureLoaded();
    await settle();
    expect(api.calls, hasLength(1));

    container.read(settingsRevisionProvider.notifier).bump();
    await settle();
    expect(api.calls, hasLength(2));
    expect(container.read(trendViewModelProvider).status, TrendStatus.data);
  });

  test('nicht angeforderte Ansicht lädt beim Ereignis nicht', () async {
    await ready();
    container.read(settingsRevisionProvider.notifier).bump();
    await settle();
    expect(api.calls, isEmpty);
    expect(container.read(trendViewModelProvider).status, TrendStatus.idle);
  });
}

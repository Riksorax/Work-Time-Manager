import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/domain/entities/user_entity.dart';

import '../../support/analytics_fixture.dart';
import '../../support/fake_repositories.dart';

/// `analyticsRepositoryProvider` (#537, #598): angemeldet Backend mit Bindung
/// an das aktive Profil, ohne Anmeldung keine Werte und keine Anfrage.
void main() {
  late FakeAnalyticsApi api;
  late FakeWorkRepository work;

  setUp(() {
    api = FakeAnalyticsApi();
    work = FakeWorkRepository();
  });

  ProviderContainer make(UserEntity? user) {
    final c = ProviderContainer(overrides: [
      authStateProvider.overrideWithValue(AsyncValue.data(user)),
      apiClientProvider.overrideWithValue(api),
      workRepositoryProvider.overrideWithValue(work),
      activeWorkProfileIdProvider.overrideWith(TestProfile.new),
      deviceTimeZoneProvider.overrideWithValue(const FixedTimeZone()),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  test('angemeldet: Backend, Profil des aktiven Profils', () async {
    final c = make(const UserEntity(id: 'u', email: 'a@b.c'));
    final repo = c.read(analyticsRepositoryProvider);
    await repo.homeOfficeYear(2026);
    expect(api.homeOfficeCalls.single.profileId, isNull);
    expect(work.monthReads, isEmpty);

    (c.read(activeWorkProfileIdProvider.notifier) as TestProfile).select('p2');
    final switched = c.read(analyticsRepositoryProvider);
    expect(identical(switched, repo), isFalse);
    await switched.homeOfficeMonth(2026, 6);
    expect(api.homeOfficeCalls.last, (year: 2026, profileId: 'p2'));
    await switched.insights(DateTime(2026, 1, 10));
    expect(api.insightsCalls, hasLength(1));
  });

  test(
      'ohne Anmeldung: NotSignedInException, keine Anfrage, keine lokale '
      'Rechnung', () async {
    final c = make(null);
    final repo = c.read(analyticsRepositoryProvider);
    await expectLater(
        repo.homeOfficeYear(2026), throwsA(isA<NotSignedInException>()));
    await expectLater(
        repo.homeOfficeMonth(2026, 6), throwsA(isA<NotSignedInException>()));
    await expectLater(repo.insights(DateTime(2026, 1, 10)),
        throwsA(isA<NotSignedInException>()));
    expect(api.homeOfficeCalls, isEmpty);
    expect(api.insightsCalls, isEmpty);
    expect(work.monthReads, isEmpty);
  });
}

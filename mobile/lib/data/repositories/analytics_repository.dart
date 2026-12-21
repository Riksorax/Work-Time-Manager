import '../../core/utils/api_errors.dart';
import '../../core/utils/timezone_utils.dart';
import '../../domain/entities/home_office_report.dart';
import '../../domain/entities/insights_report.dart';
import '../datasources/remote/api_client.dart';

/// Home-Office-Werte eines Monats für den Monats-Export (#282, #537).
typedef HomeOfficeMonth = ({HomeOfficeCounts counts, List<DateTime> dates});

/// Auswertungen Home-Office und Insights (#537) vom Backend
/// (`GET /api/reports/home-office/{year}`, `GET /api/reports/insights/...`)
/// für das gebundene Profil. Die App rechnet nichts nach und hat keinen
/// Offline-Ersatz; Fehler gehen unverändert an den Aufrufer.
///
/// Ohne Anmeldung ([api] `null`) gibt es keine Werte (#598): Insights-, Monats-
/// und Jahres-Tab sind dann gesperrt, jeder Aufruf wirft
/// [NotSignedInException] wie der `ApiClient` selbst, ohne Anfrage.
///
/// Die Instanz ist an Nutzer und Profil gebunden; der Provider baut bei einem
/// Login- oder Profilwechsel eine neue.
class AnalyticsRepository {
  AnalyticsRepository({
    required ApiClient? api,
    String? profileId,
    DeviceTimeZone timeZone = const DeviceTimeZone(),
  })  : _api = api,
        _profileId = profileId,
        _timeZone = timeZone;

  final ApiClient? _api;
  final String? _profileId;
  final DeviceTimeZone _timeZone;

  ApiClient _signedIn(String op) => _api ?? (throw NotSignedInException(op));

  /// Home-Office-Auswertung des Jahres [year].
  Future<HomeOfficeReport> homeOfficeYear(int year) async =>
      _signedIn('getHomeOfficeReport')
          .getHomeOfficeReport(year, profileId: _profileId);

  /// Home-Office-Werte des Monats [month] in [year] aus der Jahresantwort
  /// (`months[]` und `homeOfficeDates` des Monats).
  Future<HomeOfficeMonth> homeOfficeMonth(int year, int month) async {
    final report = await homeOfficeYear(year);
    return (counts: report.month(month), dates: report.datesInMonth(month));
  }

  /// Insights der [insightsMonthCount] Monate bis zum Monat von [today]
  /// (lokaler Kalendertag).
  Future<InsightsReport> insights(DateTime today) async {
    final api = _signedIn('getInsightsReport');
    final zone = await _timeZone.ianaName();
    return api.getInsightsReport(today, zone, profileId: _profileId);
  }
}

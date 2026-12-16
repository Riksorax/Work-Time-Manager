import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_work_time/data/repositories/analytics_repository.dart';

import '../../support/analytics_fixture.dart';
import '../../support/api_backed_work_repository.dart';
import '../../support/timezone_guard.dart';

/// #537/#598: Die App zeigt Home-Office und Insights nur vom Backend. Dieser
/// Test schickt die **erwarteten Backend-Antworten** der gemeinsamen Testfälle
/// (`testdata/home-office-parity`, `testdata/insights-parity`, auch vom
/// Backend geprüft) durch die echte Lesegrenze des `ApiClient` über das
/// [AnalyticsRepository] und prüft, dass jede Zahl unverändert ankommt.
/// Kalendertage werden nie über eine Zone gelesen (#418), deshalb läuft der
/// Test auch unter fremden Zonen (`*_tz_test`).
void main() {
  registerTimezoneCanary();

  List<Map<String, dynamic>> load(String dir) =>
      ((jsonDecode(File('../testdata/$dir/cases.json').readAsStringSync())
              as Map<String, dynamic>)['cases'] as List<dynamic>)
          .cast<Map<String, dynamic>>();

  DateTime day(String s) => DateTime(int.parse(s.substring(0, 4)),
      int.parse(s.substring(5, 7)), int.parse(s.substring(8, 10)));

  ({int ho, int office, int total, double? ratio}) counts(
          Map<String, dynamic> j) =>
      (
        ho: j['homeOfficeDays'] as int,
        office: j['officeDays'] as int,
        total: j['totalDays'] as int,
        ratio: (j['homeOfficeRatio'] as num?)?.toDouble(),
      );

  group('Home-Office', () {
    for (final c in load('home-office-parity')) {
      test(c['name'] as String, () async {
        final year = c['year'] as int;
        final expected = c['expected'] as Map<String, dynamic>;
        final work = ApiBackedWork();
        work.backend.reports['/api/reports/home-office/$year'] =
            http.Response(jsonEncode(expected), 200);
        final repo = AnalyticsRepository(api: work.api);

        final report = await repo.homeOfficeYear(year);
        final c2 = report.total;
        expect((
          ho: c2.homeOfficeDays,
          office: c2.officeDays,
          total: c2.totalDays,
          ratio: c2.ratio
        ), counts(expected));
        final dates = [
          for (final d in (expected['homeOfficeDates'] as List<dynamic>))
            day(d as String)
        ]..sort();
        expect(report.homeOfficeDates, dates);

        final months = {
          for (final m in (expected['months'] as List<dynamic>)
              .cast<Map<String, dynamic>>())
            m['month'] as int: counts(m)
        };
        for (var m = 1; m <= 12; m++) {
          final r = await repo.homeOfficeMonth(year, m);
          expect((
            ho: r.counts.homeOfficeDays,
            office: r.counts.officeDays,
            total: r.counts.totalDays,
            ratio: r.counts.ratio
          ), months[m], reason: 'Monat $m');
          expect(
              r.dates,
              [
                for (final d in dates)
                  if (d.month == m) d
              ],
              reason: 'Monat $m');
        }
      });
    }
  });

  group('Insights', () {
    for (final c in load('insights-parity')) {
      test(c['name'] as String, () async {
        final today = day(c['referenceDate'] as String);
        final zone = c['timeZone'] as String;
        final expected = c['expected'] as Map<String, dynamic>;
        final work = ApiBackedWork();
        work.backend.reports[
                '/api/reports/insights/${today.year}/${today.month}/${today.day}'] =
            http.Response(jsonEncode(expected), 200);
        final repo =
            AnalyticsRepository(api: work.api, timeZone: FixedTimeZone(zone));

        final report = await repo.insights(today);
        final tzQuery = work.backend.requests
            .where((u) => u.path.contains('/reports/insights/'))
            .single
            .queryParameters['tz'];
        expect(tzQuery, zone);

        expect(report.from, day(expected['from'] as String));
        expect(report.to, day(expected['to'] as String));
        expect(report.dailyTarget.inMilliseconds, expected['dailyTargetMs']);
        final streak = expected['overtimeStreak'] as Map<String, dynamic>;
        expect(report.warningThresholdDays, streak['warningThresholdDays']);
        expect((
          report.burnoutStatus.currentStreak,
          report.burnoutStatus.longestStreak,
          report.burnoutStatus.isWarning
        ), (
          streak['currentStreak'],
          streak['longestStreak'],
          streak['isWarning']
        ));
        expect([
          for (final w in report.weekdayAverages)
            (
              w.weekday,
              w.averageWorkDuration.inMilliseconds,
              w.deviationFromOverallAverage.inMilliseconds,
              w.sampleCount
            )
        ], [
          for (final w in (expected['weekdayAverages'] as List<dynamic>)
              .cast<Map<String, dynamic>>())
            (
              w['weekday'],
              w['averageWorkedMs'],
              w['deviationMs'],
              w['sampleCount']
            )
        ]);
        expect([
          for (final b in report.heatmap)
            (b.startHour, b.averageOvertime.inMilliseconds, b.sampleCount)
        ], [
          for (final b in (expected['startTimeHeatmap'] as List<dynamic>)
              .cast<Map<String, dynamic>>())
            (b['startHour'], b['averageOvertimeMs'], b['sampleCount'])
        ]);
      });
    }
  });
}

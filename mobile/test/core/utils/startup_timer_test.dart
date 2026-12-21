import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/utils/startup_timer.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Messpunkte für die Startzeit (#596). Die Zeit kommt aus einer von Hand
/// gestellten Uhr, nie aus der echten Zeit.
void main() {
  late int now;
  late List<String> lines;
  late StartupTimer timer;

  setUp(() {
    now = 1000; // beliebiger Ursprung: alles relativ zu start()
    lines = [];
    timer = StartupTimer(elapsedMs: () => now, output: lines.add);
  });

  group('Startphase', () {
    test('ohne start() inaktiv: Marken und Spannen sind No-ops', () async {
      expect(timer.isActive, isFalse);
      timer.mark('a');
      timer.markAuth(signedIn: true);
      expect(timer.spanStart(), isNull);
      expect(await timer.measure('m', () async => 42), 42);
      expect(timer.measureSync('s', () => 'x'), 'x');
      expect(timer.authKnown, isFalse);
      expect(timer.finish('dashboard'), isNull);
      expect(lines, isEmpty);
    });

    test('start() aktiviert, finish() beendet die Startphase', () {
      timer.start();
      expect(timer.isActive, isTrue);
      expect(timer.isFinished, isFalse);
      timer.finish('dashboard');
      expect(timer.isActive, isFalse);
      expect(timer.isFinished, isTrue);
    });

    test('ein zweites start() setzt den Ursprung nicht zurück', () {
      timer.start();
      now += 50;
      timer.start();
      expect(timer.elapsedMs, 50);
    });
  });

  group('Marken und Spannen', () {
    test('Marke hält ms seit start() fest', () {
      timer.start();
      now += 12;
      timer.mark('prefs');
      now += 30;
      timer.mark('run_app');
      final line = timer.finish('dashboard')!;
      expect(line, '[Startup] dashboard total=42ms; prefs@12, run_app@42');
    });

    test('measure hält Dauer und Ende fest und reicht das Ergebnis durch',
        () async {
      timer.start();
      now += 5;
      final result = await timer.measure('firebase', () async {
        now += 120;
        return 'ok';
      });
      expect(result, 'ok');
      expect(timer.finish('dashboard'),
          '[Startup] dashboard total=125ms; firebase=120@125');
    });

    test('measure reicht Fehler unverändert durch und misst trotzdem',
        () async {
      timer.start();
      await expectLater(
        timer.measure<void>('rc', () async {
          now += 7;
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(timer.finish('x'), '[Startup] x total=7ms; rc=7@7');
    });

    test('measureSync misst synchrone Schritte', () {
      timer.start();
      final value = timer.measureSync('tz', () {
        now += 80;
        return 3;
      });
      expect(value, 3);
      expect(timer.finish('x'), '[Startup] x total=80ms; tz=80@80');
    });

    test('noch laufende Spannen erscheinen als open=n', () {
      timer.start();
      final a = timer.spanStart();
      timer.spanStart();
      now += 10;
      timer.spanEnd('token getOvertime', a);
      expect(timer.finish('dashboard'),
          '[Startup] dashboard total=10ms; token getOvertime=10@10; open=1');
    });

    test('Spanne, die nach finish() endet, wird verworfen', () {
      timer.start();
      final a = timer.spanStart();
      timer.finish('dashboard');
      timer.spanEnd('late', a);
      expect(lines, hasLength(1));
      expect(lines.single, isNot(contains('late')));
    });

    test('markAuth zählt nur den ersten Auth-Wert, ohne Nutzer-ID', () {
      timer.start();
      expect(timer.authKnown, isFalse);
      now += 3;
      timer.markAuth(signedIn: true);
      now += 3;
      timer.markAuth(signedIn: false);
      expect(timer.authKnown, isTrue);
      expect(timer.finish('x'), '[Startup] x total=6ms; auth_signed_in@3');
    });

    test('Gast: auth_guest', () {
      timer.start();
      timer.markAuth(signedIn: false);
      expect(timer.finish('x'), contains('auth_guest@0'));
    });
  });

  group('Zusammenfassung', () {
    test('wird genau einmal ausgegeben', () {
      timer.start();
      timer.mark('a');
      expect(timer.finish('dashboard'), isNotNull);
      timer.mark('b');
      expect(timer.finish('dashboard'), isNull);
      expect(timer.finish('timeout'), isNull);
      expect(lines, ['[Startup] dashboard total=0ms; a@0']);
    });

    test('Marken nach finish() werden nicht mehr gesammelt', () async {
      timer.start();
      timer.finish('dashboard');
      timer.mark('late');
      await timer.measure('late2', () async {});
      expect(timer.spanStart(), isNull);
      expect(lines, hasLength(1));
    });
  });

  group('startupPathPattern', () {
    test('ersetzt Zahlen und entfernt /api und Query', () {
      expect(startupPathPattern('/api/work-entries/2026/12/2'),
          '/work-entries/{n}/{n}/{n}');
      expect(startupPathPattern('/api/overtime'), '/overtime');
      expect(startupPathPattern('/api/reports/insights/2026/1/5'),
          '/reports/insights/{n}/{n}/{n}');
    });

    test('nicht sprechende Segmente werden {x}', () {
      expect(startupPathPattern('/api/users/AbC123xyz/settings'),
          '/users/{x}/settings');
    });
  });

  group('StartupTimingClient', () {
    test('misst in der Startphase je Anfrage Methode und Pfad-Muster',
        () async {
      timer.start();
      final inner = MockClient((request) async {
        now += 250;
        return http.Response('{}', 200);
      });
      final client = StartupTimingClient(inner, timer: timer);
      final res = await client.get(Uri.parse(
          'https://example.invalid/api/work-entries/2026/12/2?profileId=p1'));
      expect(res.statusCode, 200);
      expect(res.body, '{}');
      final line = timer.finish('dashboard')!;
      expect(line, contains('http GET /work-entries/{n}/{n}/{n}=250@250'));
      expect(line, isNot(contains('p1')));
      expect(line, isNot(contains('example.invalid')));
    });

    test('außerhalb der Startphase nur Durchreichen', () async {
      final inner = MockClient((_) async => http.Response('x', 404));
      final client = StartupTimingClient(inner, timer: timer);
      final res = await client.get(Uri.parse('https://example.invalid/api/a'));
      expect(res.statusCode, 404);
      expect(timer.spanStart(), isNull);
      expect(lines, isEmpty);
    });

    test('Fehler der Anfrage werden durchgereicht', () async {
      timer.start();
      final inner = MockClient((_) async => throw http.ClientException('x'));
      final client = StartupTimingClient(inner, timer: timer);
      await expectLater(client.get(Uri.parse('https://example.invalid/api/a')),
          throwsA(isA<http.ClientException>()));
      expect(timer.finish('x'), contains('http GET /a=0@0'));
    });
  });
}

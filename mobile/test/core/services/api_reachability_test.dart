import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/services/api_reachability.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/reported_logs.dart';

// #580, Plan 4.4: „API wieder erreichbar“ = erste HTTP-Antwort nach einem
// Netzwerkfehler.
void main() {
  late ApiReachability reachability;
  late List<void> events;
  var offline = false;
  var status = 200;

  setUp(() {
    reachability = ApiReachability();
    events = [];
    reachability.restored.listen(events.add);
    offline = false;
    status = 200;
  });
  tearDown(() => reachability.dispose());

  http.Client client() => ReachabilityClient(
        MockClient((request) async {
          if (offline) throw const SocketException('offline');
          return http.Response('{}', status);
        }),
        reachability,
      );

  Uri uri() => Uri.parse('https://api.example/api/me');

  test('ohne vorherigen Fehler kein Ereignis', () async {
    await client().get(uri());
    await Future<void>.delayed(Duration.zero);
    expect(events, isEmpty);
    expect(reachability.isUnreachable, isFalse);
  });

  test('Netzwerkfehler, dann Antwort: genau ein Ereignis', () async {
    offline = true;
    await expectLater(client().get(uri()), throwsA(isA<Exception>()));
    expect(reachability.isUnreachable, isTrue);
    offline = false;
    // Auch eine Fehlerantwort zeigt: der Server ist erreichbar.
    status = 503;
    await client().get(uri());
    await client().get(uri());
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(1));
    expect(reachability.isUnreachable, isFalse);
  });

  for (final entry in transientNetworkErrors.entries) {
    test('${entry.key} zählt als nicht erreichbar', () {
      reachability.reportError(entry.value);
      expect(reachability.isUnreachable, isTrue);
    });
  }

  test('andere Fehler zählen nicht', () {
    reachability.reportError(StateError('kaputt'));
    reachability.reportError(http.ClientException('Connection closed'));
    expect(reachability.isUnreachable, isFalse);
  });
}

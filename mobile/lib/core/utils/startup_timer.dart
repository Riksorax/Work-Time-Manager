import 'package:http/http.dart' as http;

import 'logger.dart';

/// Messpunkte für die Startzeit der App (#596, Teil 1: Messung).
///
/// `main()` startet den globalen [StartupTimer.instance] als Allererstes. Bis
/// zur ersten Zusammenfassung ([finish]) ist die **Startphase** aktiv: Marken
/// ([mark]) und Zeitspannen ([measure], [spanStart]/[spanEnd]) werden
/// gesammelt, danach ist jeder Aufruf ein No-op. Die Zusammenfassung erscheint
/// genau einmal pro Prozess als **eine** Logzeile `[Startup] …` (über
/// `logger.i`, auch im Release-Build per `adb logcat` lesbar).
///
/// Ohne [start] (Tests, Hintergrund-Isolate der Timer-Aktionen) ist der Timer
/// nie aktiv und kostet nur eine Abfrage von [isActive]. Messpunkte ändern
/// kein Verhalten: Ergebnisse und Fehler von [measure] werden unverändert
/// durchgereicht. Namen sind feste Bezeichner, **nie Nutzerdaten**.
///
/// Format der Zeile (Reihenfolge = Zeitpunkt der Erfassung, Zeiten in ms seit
/// [start]):
///
/// `[Startup] <grund> total=<ms>ms; <name>@<ms>, <name>=<dauer>@<ende>, …`
///
/// `name@ms` ist eine Marke, `name=dauer@ende` eine Zeitspanne. Am Ende steht
/// `open=<n>`, wenn beim Abschluss noch gemessene Vorgänge (z. B. API-Aufrufe)
/// liefen.
class StartupTimer {
  /// [elapsedMs] liefert eine monotone Zeit in ms (Default: eine eigene
  /// [Stopwatch]); [output] nimmt die fertige Zeile entgegen (Default
  /// `logger.i`). Beides ist für Tests injizierbar.
  StartupTimer({int Function()? elapsedMs, void Function(String line)? output})
      : _clock = elapsedMs ?? _stopwatchClock(),
        _output = output ?? _logOutput;

  /// Der Timer des App-Prozesses (nur `main()` startet ihn).
  static final StartupTimer instance = StartupTimer();

  static int Function() _stopwatchClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsedMilliseconds;
  }

  static void _logOutput(String line) => logger.i(line);

  final int Function() _clock;
  final void Function(String line) _output;
  final List<String> _entries = [];

  int? _t0;
  bool _finished = false;
  bool _authKnown = false;
  int _open = 0;

  /// Startphase aktiv: gestartet und noch keine Zusammenfassung ausgegeben.
  bool get isActive => _t0 != null && !_finished;

  /// Ob die Zusammenfassung schon ausgegeben wurde.
  bool get isFinished => _finished;

  /// Ob der erste Auth-Wert in der Startphase schon bekannt ist ([markAuth]).
  bool get authKnown => _authKnown;

  /// ms seit [start] (0, wenn nicht gestartet).
  int get elapsedMs {
    final t0 = _t0;
    return t0 == null ? 0 : _clock() - t0;
  }

  /// Startet die Messung (nur einmal wirksam).
  void start() {
    if (_t0 != null) return;
    _t0 = _clock();
  }

  /// Hält eine Marke fest (`name@ms`).
  void mark(String name) {
    if (!isActive) return;
    _entries.add('$name@$elapsedMs');
  }

  /// Hält den ersten bekannten Auth-Status fest (`auth_signed_in` bzw.
  /// `auth_guest`, ohne Nutzer-ID). Spätere Aufrufe zählen nicht.
  void markAuth({required bool signedIn}) {
    if (!isActive || _authKnown) return;
    _authKnown = true;
    mark(signedIn ? 'auth_signed_in' : 'auth_guest');
  }

  /// Beginn einer Zeitspanne; `null` außerhalb der Startphase. Zusammen mit
  /// [spanEnd] für Vorgänge, die sich nicht als Closure messen lassen.
  int? spanStart() {
    if (!isActive) return null;
    _open++;
    return elapsedMs;
  }

  /// Ende einer mit [spanStart] begonnenen Zeitspanne (`name=dauer@ende`).
  /// Endet sie erst nach der Zusammenfassung, wird sie verworfen.
  void spanEnd(String name, int? startMs) {
    if (startMs == null) return;
    if (_open > 0) _open--;
    if (!isActive) return;
    final end = elapsedMs;
    _entries.add('$name=${end - startMs}@$end');
  }

  /// Misst [body] als Zeitspanne [name]; Ergebnis und Fehler unverändert.
  Future<T> measure<T>(String name, Future<T> Function() body) async {
    final start = spanStart();
    try {
      return await body();
    } finally {
      spanEnd(name, start);
    }
  }

  /// Synchrone Variante von [measure].
  T measureSync<T>(String name, T Function() body) {
    final start = spanStart();
    try {
      return body();
    } finally {
      spanEnd(name, start);
    }
  }

  /// Gibt die Zusammenfassung einmalig aus und beendet die Startphase.
  /// Liefert die Zeile, `null` wenn nicht aktiv (nicht gestartet oder schon
  /// ausgegeben).
  String? finish(String reason) {
    if (!isActive) return null;
    final total = elapsedMs;
    _finished = true;
    final buffer = StringBuffer('[Startup] $reason total=${total}ms; ')
      ..write(_entries.join(', '));
    if (_open > 0) buffer.write('; open=$_open');
    final line = buffer.toString();
    _entries.clear();
    _output(line);
    return line;
  }
}

/// Pfad-Muster einer API-URL ohne variable Teile: Ziffern werden `{n}`,
/// andere nicht sprechende Segmente `{x}`; `/api` und die Query (z. B.
/// `profileId`) fallen weg. `/api/work-entries/2026/12/2?profileId=a` →
/// `/work-entries/{n}/{n}/{n}`.
String startupPathPattern(String path) {
  final word = RegExp(r'^[a-z][a-z-]*$');
  final digits = RegExp(r'^\d+$');
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isNotEmpty && segments.first == 'api') segments.removeAt(0);
  final mapped = segments.map((s) {
    if (word.hasMatch(s)) return s;
    return digits.hasMatch(s) ? '{n}' : '{x}';
  });
  return '/${mapped.join('/')}';
}

/// HTTP-Client, der in der Startphase die Dauer jeder Anfrage bis zu den
/// Antwort-Headern als `http <METHODE> <pfad-muster>` festhält (#596). Außerhalb
/// der Startphase reicht er nur durch.
class StartupTimingClient extends http.BaseClient {
  StartupTimingClient(this._inner, {StartupTimer? timer})
      : _timer = timer ?? StartupTimer.instance;

  final http.Client _inner;
  final StartupTimer _timer;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final start = _timer.spanStart();
    if (start == null) return _inner.send(request);
    try {
      return await _inner.send(request);
    } finally {
      _timer.spanEnd(
          'http ${request.method} ${startupPathPattern(request.url.path)}',
          start);
    }
  }

  @override
  void close() => _inner.close();
}

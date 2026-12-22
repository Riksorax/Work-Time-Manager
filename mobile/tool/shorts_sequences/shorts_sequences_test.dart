// Bewegte Bildfolgen für die Kurzvideos aus der echten App (#575).
//
// Aufruf (aus `mobile/`, ohne Android-SDK, braucht `ffmpeg`):
//
//   flutter test tool/shorts_sequences
//
// Schreibt je Folge `<name>.mp4` (H.264, 30 Bilder/s, 1080 × 1920, ohne Ton)
// und `<name>.json` (Marken und Ausschnitte) nach
// `../marketing/shorts/frames/de/`. Die Einzelbilder liegen nur in einem
// temporären Ordner; `--dart-define=SHORTS_SEQUENCE_FRAMES=<ordner>` behält
// sie als `<ordner>/<name>/00000.png …`, `--dart-define=FFMPEG=<pfad>` wählt
// ein anderes ffmpeg, `--dart-define=SHORTS_SEQUENCE_TRACE=true` gibt je Bild
// die Scroll-Position aus. Getrennt von den Standbildern
// (`tool/shorts_frames`), weil der Lauf länger dauert. Details:
// `mobile/CLAUDE.md`, „App-Bilder für Kurzvideos (#575)“.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/providers/providers.dart'
    show weeklyReflectionRepositoryProvider;
import 'package:flutter_work_time/domain/entities/break_entity.dart';
import 'package:flutter_work_time/domain/entities/settings_entity.dart';
import 'package:flutter_work_time/domain/entities/weekly_reflection_entity.dart';
import 'package:flutter_work_time/domain/entities/work_entry_entity.dart';
import 'package:flutter_work_time/domain/repositories/weekly_reflection_repository.dart';
import 'package:flutter_work_time/domain/utils/assistant_query.dart';
import 'package:flutter_work_time/presentation/screens/dashboard_screen.dart';
import 'package:flutter_work_time/presentation/screens/settings_page.dart';
import 'package:flutter_work_time/presentation/view_models/open_entry_view_model.dart';
import 'package:flutter_work_time/presentation/view_models/reports_view_model.dart';
import 'package:flutter_work_time/presentation/view_models/theme_view_model.dart';
import 'package:flutter_work_time/presentation/widgets/add_adjustment_modal.dart';
import 'package:flutter_work_time/presentation/widgets/assistant_query_sheet.dart';
import 'package:flutter_work_time/presentation/widgets/batch_quick_entry_dialog.dart';
import 'package:flutter_work_time/presentation/widgets/dashboard_work_locations.dart';
import 'package:flutter_work_time/presentation/widgets/edit_break_modal.dart';
import 'package:flutter_work_time/presentation/widgets/edit_workdays_modal.dart';
import 'package:flutter_work_time/presentation/widgets/holiday_banner.dart';
import 'package:flutter_work_time/presentation/widgets/leave_balance_card.dart';
import 'package:flutter_work_time/presentation/widgets/open_entry_banner.dart';
import 'package:flutter_work_time/presentation/widgets/work_locations_sheet.dart';
import 'package:flutter_work_time/presentation/widgets/work_profile_switcher.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../shared/screen_renderer.dart';
import '../shorts_frames/shorts_data.dart';
import '../store_screenshots/store_data.dart';

const _locale = 'de';
const _out = '../marketing/shorts/frames/$_locale';
const _fps = 30;
const _keepFrames = String.fromEnvironment('SHORTS_SEQUENCE_FRAMES');
const _ffmpeg = String.fromEnvironment('FFMPEG', defaultValue: 'ffmpeg');

/// `--dart-define=SHORTS_SEQUENCE_TRACE=true` gibt je Bild die Scroll-Position
/// aus (zum Abstimmen der Wischgesten).
const _trace = bool.fromEnvironment('SHORTS_SEQUENCE_TRACE');

/// Weg des Fingers bei den beiden Wischgesten in logischen Pixeln. So
/// gewählt, dass das Ausschwingen die Seite gerade bis ans Ende bzw. an den
/// Anfang trägt und dort weich ankommt (Seite scrollt vor dem Start 193,6).
const _swipeUpDistance = 158.0;
const _swipeDownDistance = 160.0;

/// Wischwege in `pause_ergaenzt`: bis ans Seitenende vor dem Beenden (Seite
/// scrollt 230,6) und danach das kurze Stück, um das die Pausen-Karte die
/// Seite verlängert (35,0).
const _breakSwipeUpDistance = 201.0;
const _breakSwipeCardDistance = 36.0;

/// Weg des Fingers in `pausen_ergaenzt_lang`, nachdem die beiden Pausen-Karten
/// erschienen sind: bis ans neue Seitenende (abgestimmt mit
/// `SHORTS_SEQUENCE_TRACE`, der Finger hält am Ende an, kein Ausschwingen).
const _longBreakSwipeCardDistance = 126.5;

/// Zeit des Bildes [frame] seit Beginn der Folge. Auf Mikrosekunden gerundet;
/// 30 Bilder ergeben trotzdem genau eine Sekunde.
Duration _timeOf(int frame) =>
    Duration(microseconds: (frame * 1000000 / _fps).round());

/// Nimmt eine Folge auf: Die Uhr der App ([clock]) und die Zeit des Tests
/// (Animationen, `Timer`) laufen je Bild gemeinsam um 1/30 s weiter.
class _Recorder {
  _Recorder(this._t, this.name, {required DateTime startsAt})
      : _startsAt = startsAt,
        _dir = _keepFrames.isEmpty
            ? Directory.systemTemp.createTempSync('shorts_sequence_')
            : (Directory('$_keepFrames/$name')..createSync(recursive: true));

  final WidgetTester _t;
  final String name;
  final DateTime _startsAt;
  final Directory _dir;
  late final AppScreen app;

  /// Anzahl der bisher aufgenommenen Bilder = Nummer des nächsten Bildes.
  int frames = 0;

  DateTime clock() => _startsAt.add(_timeOf(frames > 0 ? frames - 1 : 0));

  /// Nimmt [count] Bilder auf. Vor jedem Bild außer dem ersten der Folge
  /// vergeht 1/30 s; die Uhr steht schon während des Schritts auf der Zeit
  /// des neuen Bildes, damit ein darin fälliger `Timer` sie sieht.
  Future<void> record(int count) async {
    for (var i = 0; i < count; i++) {
      if (frames > 0) {
        final step = _timeOf(frames) - _timeOf(frames - 1);
        frames++;
        await _t.pump(step);
      } else {
        frames++;
      }
      final image = await app.capture();
      final file = (frames - 1).toString().padLeft(5, '0');
      await writePng(_t, image, '${_dir.path}/$file.png');
      image.dispose();
    }
  }

  /// Setzt die Einzelbilder zu `<name>.mp4` zusammen und schreibt
  /// `<name>.json`.
  Future<void> finish({
    required Map<String, int> marks,
    required Map<String, Rect> regions,
  }) async {
    final args = [
      '-y', '-loglevel', 'error',
      '-framerate', '$_fps', '-i', '${_dir.path}/%05d.png',
      '-an',
      // Farben ausdrücklich nach BT.709 (ohne Angabe rechnet ffmpeg mit
      // BT.601, Player lesen HD aber als BT.709: Farbstich gegenüber den
      // Standbildern).
      '-vf', 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p',
      '-colorspace', 'bt709', '-color_primaries', 'bt709',
      '-color_trc', 'bt709', '-color_range', 'tv',
      '-c:v', 'libx264', '-crf', '14', '-preset', 'slow',
      '-r', '$_fps', '-movflags', '+faststart',
      '$_out/$name.mp4',
    ];
    late ProcessResult result;
    await _t.runAsync(() async {
      Directory(_out).createSync(recursive: true);
      result = await Process.run(_ffmpeg, args);
    });
    expect(result.exitCode, 0, reason: 'ffmpeg: ${result.stderr}');

    final json = {
      'fps': _fps,
      'bilder': frames,
      'marken': marks,
      'ausschnitte': {
        for (final e in regions.entries) e.key: _fraction(e.value),
      },
    };
    File('$_out/$name.json')
        .writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(json)}'
            '\n');
    if (_keepFrames.isEmpty) _dir.deleteSync(recursive: true);
  }
}

/// [rect] (logische Pixel) als Anteil von Bildbreite und -höhe.
Map<String, double> _fraction(Rect rect) {
  const width = screenLogicalWidth;
  const height = screenHeight / screenDpr;
  double part(double value, double of) =>
      double.parse((value / of).clamp(0.0, 1.0).toStringAsFixed(4));
  final visible = rect.intersect(const Rect.fromLTWH(0, 0, width, height));
  return {
    'x': part(visible.left, width),
    'y': part(visible.top, height),
    'breite': part(visible.width, width),
    'hoehe': part(visible.height, height),
  };
}

/// Fläche der gezeichneten Zeilen aller Texte unter [finder] (ein `Text`
/// selbst ist im Dashboard so breit wie die Spalte).
Rect _textRect(WidgetTester t, Finder finder) {
  final paragraphs = find.descendant(
      of: finder, matching: find.byType(RichText), matchRoot: true);
  expect(paragraphs, findsWidgets);
  Rect? all;
  for (final element in paragraphs.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    final boxes = paragraph.getBoxesForSelection(TextSelection(
        baseOffset: 0, extentOffset: paragraph.text.toPlainText().length));
    for (final box in boxes) {
      final rect = MatrixUtils.transformRect(
          paragraph.getTransformTo(null), box.toRect());
      all = all?.expandToInclude(rect) ?? rect;
    }
  }
  return all!;
}

/// Überschrift und Wert eines Überstunden-Blocks.
Rect _overtimeRect(WidgetTester t, String label) => _textRect(t,
    find.ancestor(of: find.text(label), matching: find.byType(Column)).first);

String _timer(int seconds) => '00:00:${seconds.toString().padLeft(2, '0')}';

/// Dauer wie der Timer des Dashboards: `HH:MM:SS`.
String _hms(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

/// Sichtbarer Text unter [finder] (genau ein Treffer).
String _read(WidgetTester t, Finder finder) {
  expect(finder, findsOneWidget);
  return t
      .widgetList<RichText>(find.descendant(
          of: finder, matching: find.byType(RichText), matchRoot: true))
      .map((r) => r.text.toPlainText())
      .join(' | ');
}

/// Punkt im Bild aus Anteilen von Breite und Höhe (logische Pixel).
Offset _at(double x, double y) =>
    Offset(screenLogicalWidth * x, screenHeight / screenDpr * y);

/// Echte Wischgeste: Finger bei [from] aufsetzen, in [frames] Bildern um [dy]
/// ziehen (zum Ende etwas schneller) und in der Bewegung abheben, sodass die
/// Seite ausschwingt. Die Zeitstempel der Zeigerereignisse sind die Zeiten der
/// Bilder, daraus bestimmt Flutter die Geschwindigkeit beim Abheben. [frame]
/// nimmt ein Bild auf. Gibt die Nummer des Bildes zurück, mit dem der Finger
/// aufsetzt.
Future<int> _swipeBy(WidgetTester t, _Recorder rec,
    Future<void> Function() frame, Offset from, double dy,
    {required int frames}) async {
  const speedup = 0.1;
  final first = rec.frames;
  final finger = await t.createGesture();
  await finger.down(from, timeStamp: _timeOf(first));
  await frame();
  for (var i = 1; i <= frames; i++) {
    final u = i / frames;
    final part = (1 - speedup) * u + speedup * u * u;
    await finger.moveTo(from + Offset(0, dy * part),
        timeStamp: _timeOf(first + i));
    // Abheben noch vor dem letzten Bild der Geste: Das Ausschwingen beginnt
    // dann mit diesem Bild und schließt ohne Standbild an.
    if (i == frames) await finger.up(timeStamp: _timeOf(first + i));
    await frame();
  }
  return first;
}

/// Echte Wischgeste ohne Ausschwingen: Finger bei [from] aufsetzen, in
/// [frames] Bildern weich anfahrend und weich abbremsend um [dy] ziehen,
/// [hold] Bilder still halten (Flutter misst beim Abheben dann keine
/// Geschwindigkeit) und abheben. Die Seite steht danach genau dort, wo der
/// Finger sie hingeschoben hat. Gibt die Nummer des Bildes zurück, mit dem
/// der Finger aufsetzt.
Future<int> _dragBy(WidgetTester t, _Recorder rec,
    Future<void> Function() frame, Offset from, double dy,
    {required int frames, int hold = 3}) async {
  final first = rec.frames;
  final finger = await t.createGesture();
  await finger.down(from, timeStamp: _timeOf(first));
  await frame();
  for (var i = 1; i <= frames; i++) {
    final u = i / frames;
    final part = u * u * (3 - 2 * u);
    await finger.moveTo(from + Offset(0, dy * part),
        timeStamp: _timeOf(first + i));
    await frame();
  }
  for (var i = 1; i <= hold; i++) {
    await frame();
  }
  await finger.up(timeStamp: _timeOf(rec.frames - 1));
  return first;
}

/// In-Memory-Repository für das Video `wochen-reflexion` (KW 45 vorausgefüllt).
class _FakeWeeklyReflectionRepository implements WeeklyReflectionRepository {
  _FakeWeeklyReflectionRepository(this._initial);

  WeeklyReflectionEntity? _initial;

  @override
  Future<WeeklyReflectionEntity?> getReflection(int year, int week) async =>
      _initial;

  @override
  Future<void> saveReflection(WeeklyReflectionEntity reflection) async {
    _initial = reflection;
  }
}

void main() {
  setUpAll(() async {
    await loadScreenFonts();
    await initializeDateFormatting(_locale, null);
  });

  // Morgens: Dashboard steht ruhig, Wisch nach oben bis zum Knopf
  // „Zeiterfassung starten“ (er liegt am Seitenanfang im unteren Bereich,
  // den TikTok/Instagram mit ihren Bedienelementen überdecken), Tipp, Wisch
  // zurück an den Seitenanfang, dort läuft der Timer im Sekundentakt.
  testWidgets('start_morgens', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const idle = 30; // 1,0 s ruhig stehen
    const swipe = 13; // Finger zieht 0,43 s
    const settle = 21; // Ausschwingen und Ruhe bis zum Tipp (0,7 s)
    const rest = 9; // davon mindestens 0,3 s ohne jede Bewegung
    const press = 6; // Finger 0,2 s auf dem Knopf
    const hold = 18; // 0,6 s „Zeiterfassung beenden“ zeigen
    const top = 150; // 5 s am Seitenanfang
    // Bild, mit dem der Finger loslässt. In diesem Augenblick ist es genau
    // 7:52:00 Uhr (die App rundet die Startzeit auf die Minute), die Folge
    // beginnt entsprechend früher.
    const release = idle + 1 + swipe + settle + press - 1;
    // Freie Mitte des Videos: oben verdecken die Plattformen bis y ≈ 0,13,
    // unten ab y ≈ 0,78.
    const freeTop = 0.15;
    const freeBottom = 0.75;

    final rec = _Recorder(t, 'start_morgens',
        startsAt: shortsStart.subtract(_timeOf(release)));
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, entries: shortsEntries(null));
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final startButton = find.widgetWithText(
        ElevatedButton, l10n.startTimeTracking,
        skipOffstage: true);
    final stopButton = find.widgetWithText(
        ElevatedButton, l10n.stopTimeTracking,
        skipOffstage: true);
    expect(startButton, findsOneWidget);
    final scroll = Scrollable.of(t.element(startButton)).position;

    /// Die Seite steht: kein Scrollen, kein Ausschwingen, keine Animation.
    bool quiet() =>
        !scroll.isScrollingNotifier.value && !t.binding.hasScheduledFrame;

    /// Nimmt ein Bild auf und prüft, was in jedem Bild gelten muss: keine
    /// Fehlermeldung, kein Überlauf, und zu jeder vollen Sekunde nach dem
    /// Loslassen zeigt der Timer genau diese Sekunde.
    Future<void> frame() async {
      await rec.record(1);
      final frame = rec.frames - 1;
      if (_trace) {
        debugPrint('Bild $frame: ${scroll.pixels.toStringAsFixed(1)}'
            '${quiet() ? '' : ' bewegt'}');
      }
      expect(find.byType(SnackBar), findsNothing, reason: 'Bild $frame');
      expect(t.takeException(), isNull, reason: 'Bild $frame');
      final sinceRelease = frame - release;
      if (sinceRelease > 0 && sinceRelease % _fps == 0) {
        expect(find.text(_timer(sinceRelease ~/ _fps)), findsOneWidget,
            reason: 'Bild $frame');
      }
    }

    Future<int> swipeBy(Offset from, double dy) =>
        _swipeBy(t, rec, frame, from, dy, frames: swipe);

    // ── vor dem Start, Seitenanfang ────────────────────────────────────
    expect(scroll.pixels, 0);
    regions['timer_vor_start'] = _textRect(t, find.text(_timer(0)));
    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // ── Wisch nach oben bis ans Seitenende: weiter kann die Seite vor dem
    // Start nicht scrollen, der Knopf steht dann in der freien Mitte ──────
    marks['wisch_hoch'] = await swipeBy(_at(0.75, 0.68), -_swipeUpDistance);
    var quietFrames = 0;
    for (var i = 0; i < settle; i++) {
      await frame();
      quietFrames = quiet() ? quietFrames + 1 : 0;
    }
    expect(quietFrames, greaterThanOrEqualTo(rest),
        reason: 'Seite steht vor dem Tipp nicht lange genug ruhig');
    expect(scroll.pixels, scroll.maxScrollExtent);

    // ── Tipp auf den Knopf: Finger aufsetzen, halten, loslassen ─────────
    final startRect = t.getRect(startButton);
    regions['start_knopf'] = startRect;
    final startPart = _fraction(startRect);
    expect(startPart['y'], greaterThanOrEqualTo(freeTop));
    expect(startPart['y']! + startPart['hoehe']!, lessThanOrEqualTo(freeBottom),
        reason: 'Start-Knopf liegt beim Tipp nicht in der freien Mitte');
    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(startRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    expect(rec.frames - 1, release);
    expect(rec.clock(), shortsStart);
    await finger.up(timeStamp: _timeOf(release));

    // ── nach dem Start: der Timer der App (`Timer.periodic`, 1 s) tickt,
    // der Knopf heißt jetzt „Zeiterfassung beenden“ ──────────────────────
    while (stopButton.evaluate().isEmpty) {
      expect(rec.frames - release, lessThan(_fps),
          reason: 'Timer wurde nicht gestartet');
      await frame();
    }
    marks['gestartet'] = rec.frames - 1;
    expect(startButton, findsNothing);
    final stopRect = t.getRect(stopButton);
    regions['beenden_knopf'] = stopRect;
    final stopPart = _fraction(stopRect);
    expect(stopPart['y'], greaterThanOrEqualTo(freeTop));
    expect(stopPart['y']! + stopPart['hoehe']!, lessThanOrEqualTo(freeBottom),
        reason: 'Beenden-Knopf liegt nicht in der freien Mitte');
    for (var i = 1; i < hold; i++) {
      await frame();
    }
    expect(t.getRect(stopButton), stopRect);

    // ── Wisch zurück an den Seitenanfang ───────────────────────────────
    marks['wisch_runter'] = await swipeBy(_at(0.75, 0.36), _swipeDownDistance);
    while (scroll.pixels != 0 || !quiet()) {
      expect(rec.frames - marks['wisch_runter']!, lessThan(3 * _fps),
          reason: 'Seite kommt nicht am Anfang zur Ruhe');
      await frame();
    }
    // Das zuletzt aufgenommene Bild zeigt die Seite schon ruhig am Anfang.
    marks['oben'] = rec.frames - 1;

    // ── am Seitenanfang: der Timer zählt weiter ────────────────────────
    for (var i = 1; i < top; i++) {
      await frame();
    }
    expect(scroll.pixels, 0);
    final seconds = (rec.frames - 1 - release) ~/ _fps;

    regions['timer'] = _textRect(t, find.text(_timer(seconds)));
    regions['brutto_zeile'] =
        _textRect(t, find.text(l10n.grossAttendance(_timer(seconds))));
    regions['ueberstunden_gesamt'] = _overtimeRect(t, l10n.overtimeTotalLabel);
    regions['heutige_ueberstunden'] = _overtimeRect(t, l10n.overtimeTodayLabel);
    regions['feierabend_zeile'] =
        _textRect(t, find.textContaining(l10n.expectedEndTime('')));
    regions['gleitzeit_null_zeile'] =
        _textRect(t, find.textContaining(l10n.expectedEndTimeWithBalance('')));
    regions['startzeit_feld'] = t.getRect(find
        .ancestor(
            of: find.text(l10n.startTimeLabel),
            matching: find.byType(InputDecorator))
        .first);

    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Früher Nachmittag: um 8:07 Uhr gekommen, 45 Minuten Mittagspause sind
  // vorbei, der Timer läuft. Die Seite steht 7 s ruhig am Seitenanfang, nur
  // der Timer zählt im Sekundentakt. Keine Geste: Die Feierabend-Zeilen
  // stehen schon da, die App hat sie aus dem Eintrag gerechnet.
  testWidgets('feierabend_mittags',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const length = 7 * _fps; // 7 s
    // Zeit vom Öffnen der App bis zum ersten Bild. Der Timer der App
    // (`Timer.periodic`, 1 s) beginnt beim Öffnen; nach genau 2 s fällt jeder
    // seiner Schläge auf eine volle Sekunde der Folge. Die Uhr steht bis zum
    // ersten Bild auf dem Beginn der Folge.
    const leadIn = Duration(seconds: 2);

    final rec = _Recorder(t, 'feierabend_mittags', startsAt: shortsAfterLunch);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, entries: shortsEntries(shortsTodayAfterLunch()));
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final l10n = l10nOf(t);

    final stopButton = find.widgetWithText(
        ElevatedButton, l10n.stopTimeTracking,
        skipOffstage: true);
    expect(stopButton, findsOneWidget);
    final scroll = Scrollable.of(t.element(stopButton)).position;

    /// Netto-Arbeitszeit und Anwesenheit [seconds] nach Beginn der Folge,
    /// aus dem Eintrag gerechnet.
    Duration gross(int seconds) =>
        shortsAfterLunch.difference(shortsLateStart) +
        Duration(seconds: seconds);
    Duration net(int seconds) =>
        gross(seconds) - shortsLunchEnd.difference(shortsLunchStart);

    Map<String, Rect> measure(int seconds) => {
          'timer': _textRect(t, find.text(_hms(net(seconds)))),
          'brutto_zeile': _textRect(
              t, find.text(l10n.grossAttendance(_hms(gross(seconds))))),
          'ueberstunden_gesamt': _overtimeRect(t, l10n.overtimeTotalLabel),
          'heutige_ueberstunden': _overtimeRect(t, l10n.overtimeTodayLabel),
          'feierabend_zeile':
              _textRect(t, find.textContaining(l10n.expectedEndTime(''))),
          'gleitzeit_null_zeile': _textRect(
              t, find.textContaining(l10n.expectedEndTimeWithBalance(''))),
          'startzeit_feld': t.getRect(find
              .ancestor(
                  of: find.text(l10n.startTimeLabel),
                  matching: find.byType(InputDecorator))
              .first),
        };

    /// Was die App gerade anzeigt (für den Sprechtext des Videos).
    void trace(String when) {
      if (!_trace) return;
      Finder block(String label) => find
          .ancestor(of: find.text(label), matching: find.byType(Column))
          .first;
      final lines = {
        'Timer': _read(
            t,
            find.byWidgetPredicate((w) =>
                w is Text &&
                RegExp(r'^\d\d:\d\d:\d\d$').hasMatch(w.data ?? ''))),
        'Brutto': _read(t, find.textContaining(l10n.grossAttendance(''))),
        'Gesamt': _read(t, block(l10n.overtimeTotalLabel)),
        'Heute': _read(t, block(l10n.overtimeTodayLabel)),
        'Feierabend': _read(t, find.textContaining(l10n.expectedEndTime(''))),
        'Gleitzeit 0':
            _read(t, find.textContaining(l10n.expectedEndTimeWithBalance(''))),
        'Startzeit': t
            .widget<EditableText>(find.descendant(
                of: find
                    .ancestor(
                        of: find.text(l10n.startTimeLabel),
                        matching: find.byType(InputDecorator))
                    .first,
                matching: find.byType(EditableText)))
            .controller
            .text,
      };
      debugPrint('$when: $lines');
    }

    expect(scroll.pixels, 0);
    final regions = measure(0);
    trace('Bild 0');
    for (var i = 0; i < length; i++) {
      await rec.record(1);
      final frame = rec.frames - 1;
      expect(find.byType(SnackBar), findsNothing, reason: 'Bild $frame');
      expect(t.takeException(), isNull, reason: 'Bild $frame');
      expect(scroll.pixels, 0, reason: 'Bild $frame');
      // Zu jeder vollen Sekunde zeigen Timer und Brutto-Zeile genau diese
      // Sekunde, dazwischen die davor.
      final seconds = frame ~/ _fps;
      expect(find.text(_hms(net(seconds))), findsOneWidget,
          reason: 'Bild $frame');
      expect(
          find.text(l10n.grossAttendance(_hms(gross(seconds)))), findsOneWidget,
          reason: 'Bild $frame');
    }
    expect(rec.frames, length);
    expect(rec.clock(), shortsAfterLunch.add(_timeOf(length - 1)));
    // Während der ganzen Folge läuft der Timer, nichts verschiebt sich.
    expect(stopButton, findsOneWidget);
    expect(measure((length - 1) ~/ _fps), regions);
    trace('Bild ${length - 1}');

    await rec.finish(marks: const {}, regions: regions);
    await rec.app.close();
  });

  // Nachmittags um 16:40 Uhr, seit 7:52 Uhr durchgearbeitet, keine Pause
  // eingetragen: Die Seite steht am Anfang, der Timer zählt. Wisch nach oben
  // bis ans Seitenende, Tipp auf „Zeiterfassung beenden“. Beim Beenden
  // ergänzt die App die fehlende Pause (Karte mit Kennzeichen „Automatisch“
  // in der Pausenliste, `BreakCalculatorService.calculateAndApplyBreaks`).
  // Die Karte erscheint am unteren Rand; ein kurzer Wisch holt sie in die
  // freie Mitte, dort steht die Seite bis zum Ende.
  testWidgets('pause_ergaenzt', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const idle = 96; // 3,2 s ruhig am Seitenanfang (Frage bis „Kein Problem.“)
    const swipe = 13; // Finger zieht 0,43 s
    const settle = 21; // Ausschwingen und Ruhe bis zum Tipp (0,7 s)
    const rest = 9; // davon mindestens 0,3 s ohne jede Bewegung
    const press = 6; // Finger 0,2 s auf dem Knopf
    const show = 15; // 0,5 s: die Karte erscheint, die Seite steht
    const length = 240; // 8 s
    // Wie in `feierabend_mittags`: 2 s vom Öffnen bis zum ersten Bild, damit
    // die Schläge des Timers auf die vollen Sekunden der Folge fallen.
    const leadIn = Duration(seconds: 2);
    const freeTop = 0.15;
    const freeBottom = 0.75;
    // Untere Grenze der freien Fläche im Video (1500 von 1920 px).
    const videoBottom = 1500 / 1920;

    final rec = _Recorder(t, 'pause_ergaenzt', startsAt: storeNow);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, entries: shortsEntries(shortsTodayWithoutBreak()));
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final stopButton = find.widgetWithText(
        ElevatedButton, l10n.stopTimeTracking,
        skipOffstage: true);
    final startButton = find.widgetWithText(
        ElevatedButton, l10n.startTimeTracking,
        skipOffstage: true);
    final autoCard = find.ancestor(
        of: find.text(l10n.automaticChipLabel), matching: find.byType(Card));
    expect(stopButton, findsOneWidget);
    expect(find.text(l10n.noBreaksYet), findsOneWidget);
    final scroll = Scrollable.of(t.element(stopButton)).position;

    /// Die Seite steht: kein Scrollen, kein Ausschwingen, keine Animation.
    bool quiet() =>
        !scroll.isScrollingNotifier.value && !t.binding.hasScheduledFrame;

    /// Bis zum Beenden: Timer und Brutto-Zeile sind gleich (keine Pause).
    Duration worked(int seconds) =>
        storeNow.difference(shortsStart) + Duration(seconds: seconds);
    int? release;

    /// Was die App gerade anzeigt (für den Sprechtext des Videos): alle
    /// Texte des Dashboards von oben nach unten, dazu die Zeitfelder.
    void trace(String when) {
      if (!_trace) return;
      final dashboard = find.byType(DashboardScreen);
      final texts = t
          .widgetList<RichText>(
              find.descendant(of: dashboard, matching: find.byType(RichText)))
          .map((r) => r.text.toPlainText())
          .where((s) => s.trim().isNotEmpty && s.codeUnitAt(0) < 0xE000)
          .join(' | ');
      final fields = t
          .widgetList<EditableText>(find.descendant(
              of: dashboard, matching: find.byType(EditableText)))
          .map((e) => e.controller.text)
          .join(' | ');
      debugPrint('$when (Uhr ${rec.clock()}, Scroll '
          '${scroll.pixels.toStringAsFixed(1)}/'
          '${scroll.maxScrollExtent.toStringAsFixed(1)}): $texts '
          '|| Felder: $fields');
    }

    /// Nimmt ein Bild auf und prüft, was in jedem Bild gelten muss: keine
    /// Fehlermeldung, kein Überlauf, und bis zum Beenden zeigt der Timer zu
    /// jeder vollen Sekunde genau diese Sekunde.
    Future<void> frame() async {
      await rec.record(1);
      final frame = rec.frames - 1;
      if (_trace) {
        debugPrint('Bild $frame: ${scroll.pixels.toStringAsFixed(1)}'
            '${quiet() ? '' : ' bewegt'}');
      }
      expect(find.byType(SnackBar), findsNothing, reason: 'Bild $frame');
      expect(t.takeException(), isNull, reason: 'Bild $frame');
      if (release == null && frame % _fps == 0) {
        final shown = _hms(worked(frame ~/ _fps));
        expect(find.text(shown), findsOneWidget, reason: 'Bild $frame');
        expect(find.text(l10n.grossAttendance(shown)), findsOneWidget,
            reason: 'Bild $frame');
      }
    }

    // ── Seitenanfang: Timer läuft, keine Pause ─────────────────────────
    expect(scroll.pixels, 0);
    final timer = find.text(_hms(worked(0)));
    regions['timer_brutto'] = _textRect(
        t, find.ancestor(of: timer, matching: find.byType(Column)).first);
    trace('Bild 0');
    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // ── Wisch nach oben bis ans Seitenende, der Knopf steht in der Mitte ─
    marks['wisch_hoch'] = await _swipeBy(
        t, rec, frame, _at(0.75, 0.68), -_breakSwipeUpDistance,
        frames: swipe);
    var quietFrames = 0;
    for (var i = 0; i < settle; i++) {
      await frame();
      quietFrames = quiet() ? quietFrames + 1 : 0;
    }
    expect(quietFrames, greaterThanOrEqualTo(rest),
        reason: 'Seite steht vor dem Tipp nicht lange genug ruhig');
    expect(scroll.pixels, scroll.maxScrollExtent);
    expect(find.text(l10n.noBreaksYet), findsOneWidget);

    // ── Tipp auf „Zeiterfassung beenden“ ───────────────────────────────
    final stopRect = t.getRect(stopButton);
    regions['beenden_knopf'] = stopRect;
    final stopPart = _fraction(stopRect);
    expect(stopPart['y'], greaterThanOrEqualTo(freeTop));
    expect(stopPart['y']! + stopPart['hoehe']!, lessThanOrEqualTo(freeBottom),
        reason: 'Beenden-Knopf liegt beim Tipp nicht in der freien Mitte');
    trace('vor dem Tipp');
    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(stopRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    release = rec.frames - 1;
    await finger.up(timeStamp: _timeOf(release));

    // ── beendet: die App ergänzt die Pause ─────────────────────────────
    while (autoCard.evaluate().isEmpty) {
      expect(rec.frames - release, lessThan(_fps),
          reason: 'Pause wurde nicht ergänzt');
      await frame();
    }
    marks['beendet'] = rec.frames - 1;
    expect(stopButton, findsNothing);
    expect(startButton, findsOneWidget);
    expect(autoCard, findsOneWidget);
    expect(find.text(l10n.noBreaksYet), findsNothing);
    for (var i = 1; i < show; i++) {
      await frame();
    }
    trace('nach dem Beenden');

    // ── kurzer Wisch: die Karte rückt in die freie Mitte ───────────────
    marks['wisch_karte'] = await _swipeBy(
        t, rec, frame, _at(0.75, 0.66), -_breakSwipeCardDistance,
        frames: swipe);
    while (scroll.pixels != scroll.maxScrollExtent || !quiet()) {
      expect(rec.frames - marks['wisch_karte']!, lessThan(3 * _fps),
          reason: 'Seite kommt am Ende nicht zur Ruhe');
      await frame();
    }
    // Das zuletzt aufgenommene Bild zeigt die Seite schon ruhig am Ende.
    marks['ergaenzt'] = rec.frames - 1;
    final cardRect = t.getRect(autoCard);
    final cardPart = _fraction(cardRect);
    expect(cardPart['y'], greaterThanOrEqualTo(freeTop));
    expect(cardPart['y']! + cardPart['hoehe']!, lessThanOrEqualTo(videoBottom),
        reason: 'Karte liegt nicht in der freien Fläche des Videos');
    regions['pause_karte'] = cardRect;
    // Zeitraum und Dauer der ergänzten Pause: vier Stunden nach Beginn,
    // 30 Minuten (Arbeitszeit 8:48 h, also zwischen 6 und 9 Stunden).
    String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:'
        '${d.minute.toString().padLeft(2, '0')}';
    final autoStart = shortsStart.add(const Duration(hours: 4));
    final pauseLine = '${hm(autoStart)} - '
        '${hm(autoStart.add(const Duration(minutes: 30)))} · '
        '${l10n.breakDurationMinutes(30)}';
    regions['pause_zeile'] = _textRect(t, find.text(pauseLine));
    regions['automatisch'] = t.getRect(find
        .ancestor(
            of: find.text(l10n.automaticChipLabel), matching: find.byType(Chip))
        .first);

    // ── die Seite steht bis zum Ende ───────────────────────────────────
    while (rec.frames < length) {
      await frame();
    }
    expect(scroll.pixels, scroll.maxScrollExtent);
    expect(t.getRect(autoCard), cardRect);
    // Nach dem Beenden rechnet die App ohne die ergänzte Pause nicht mehr:
    // Netto = Brutto − 30 Minuten.
    expect(find.text(_hms(worked(0) - const Duration(minutes: 30))),
        findsOneWidget);
    trace('Bild ${length - 1}');

    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Langer Tag (Video `pausen-lang`): seit 7:52 Uhr ohne Pause, es ist
  // 17:30 Uhr, also über 9 Stunden. Ablauf wie `pause_ergaenzt`; beim Beenden
  // ergänzt die App zwei Pausen (`BreakCalculatorService._calculateBreaks`:
  // ab 9 Stunden Brutto 30 Minuten vier Stunden nach Beginn und 15 Minuten
  // zwei Stunden nach deren Ende). Die beiden Karten erscheinen am unteren
  // Rand; ein ruhiger Wisch ohne Ausschwingen holt sie gleich danach in die
  // freie Fläche, dort steht die Seite bis zum Ende.
  testWidgets('pausen_ergaenzt_lang',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    // Abgestimmt auf den Ton des Videos: der Finger setzt bei Bild 119 auf
    // („Beenden tippen“ im zweiten Satz).
    const idle = 84; // 2,8 s ruhig am Seitenanfang
    const swipe = 13; // Finger zieht 0,43 s
    const settle = 21; // Ausschwingen und Ruhe bis zum Tipp (0,7 s)
    const rest = 9; // davon mindestens 0,3 s ohne jede Bewegung
    const press = 6; // Finger 0,2 s auf dem Knopf
    const show = 4; // die Karten erscheinen, die Seite steht kurz (0,13 s)
    const drag = 12; // Finger zieht die Karten 0,4 s hoch
    const length = 264; // 8,8 s
    const leadIn = Duration(seconds: 2);
    const freeTop = 0.15;
    const freeBottom = 0.75;
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final rec =
        _Recorder(t, 'pausen_ergaenzt_lang', startsAt: shortsLongDayEnd);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, entries: shortsEntries(shortsTodayWithoutBreak()));
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final stopButton = find.widgetWithText(
        ElevatedButton, l10n.stopTimeTracking,
        skipOffstage: true);
    final startButton = find.widgetWithText(
        ElevatedButton, l10n.startTimeTracking,
        skipOffstage: true);
    final autoCards = find.ancestor(
        of: find.text(l10n.automaticChipLabel), matching: find.byType(Card));
    expect(stopButton, findsOneWidget);
    expect(find.text(l10n.noBreaksYet), findsOneWidget);
    final scroll = Scrollable.of(t.element(stopButton)).position;

    bool quiet() =>
        !scroll.isScrollingNotifier.value && !t.binding.hasScheduledFrame;

    /// Lage der Pausen-Karten, von oben nach unten.
    List<Rect> cardRects() => [
          for (var i = 0; i < autoCards.evaluate().length; i++)
            t.getRect(autoCards.at(i)),
        ]..sort((a, b) => a.top.compareTo(b.top));

    /// Bis zum Beenden: Timer und Brutto-Zeile sind gleich (keine Pause).
    Duration worked(int seconds) =>
        shortsLongDayEnd.difference(shortsStart) + Duration(seconds: seconds);
    expect(worked(0), greaterThan(const Duration(hours: 9)));
    int? release;

    void trace(String when) {
      if (!_trace) return;
      final dashboard = find.byType(DashboardScreen);
      final texts = t
          .widgetList<RichText>(
              find.descendant(of: dashboard, matching: find.byType(RichText)))
          .map((r) => r.text.toPlainText())
          .where((s) => s.trim().isNotEmpty && s.codeUnitAt(0) < 0xE000)
          .join(' | ');
      final fields = t
          .widgetList<EditableText>(find.descendant(
              of: dashboard, matching: find.byType(EditableText)))
          .map((e) => e.controller.text)
          .join(' | ');
      debugPrint('$when (Uhr ${rec.clock()}, Scroll '
          '${scroll.pixels.toStringAsFixed(1)}/'
          '${scroll.maxScrollExtent.toStringAsFixed(1)}): $texts '
          '|| Felder: $fields');
    }

    /// Scroll-Position je aufgenommenem Bild.
    final positions = <double>[];

    Future<void> frame() async {
      await rec.record(1);
      final frame = rec.frames - 1;
      positions.add(scroll.pixels);
      if (_trace) {
        debugPrint('Bild $frame: ${scroll.pixels.toStringAsFixed(1)}'
            '/${scroll.maxScrollExtent.toStringAsFixed(1)}'
            '${quiet() ? '' : ' bewegt'}');
      }
      expect(find.byType(SnackBar), findsNothing, reason: 'Bild $frame');
      expect(t.takeException(), isNull, reason: 'Bild $frame');
      if (release == null && frame % _fps == 0) {
        final shown = _hms(worked(frame ~/ _fps));
        expect(find.text(shown), findsOneWidget, reason: 'Bild $frame');
        expect(find.text(l10n.grossAttendance(shown)), findsOneWidget,
            reason: 'Bild $frame');
      }
    }

    // ── Seitenanfang: Timer läuft, keine Pause ─────────────────────────
    expect(scroll.pixels, 0);
    final timer = find.text(_hms(worked(0)));
    regions['timer_brutto'] = _textRect(
        t, find.ancestor(of: timer, matching: find.byType(Column)).first);
    trace('Bild 0');
    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // ── Wisch nach oben bis ans Seitenende, der Knopf steht in der Mitte ─
    marks['wisch_hoch'] = await _swipeBy(
        t, rec, frame, _at(0.75, 0.68), -_breakSwipeUpDistance,
        frames: swipe);
    var quietFrames = 0;
    for (var i = 0; i < settle; i++) {
      await frame();
      quietFrames = quiet() ? quietFrames + 1 : 0;
    }
    expect(quietFrames, greaterThanOrEqualTo(rest),
        reason: 'Seite steht vor dem Tipp nicht lange genug ruhig');
    expect(scroll.pixels, scroll.maxScrollExtent);
    expect(find.text(l10n.noBreaksYet), findsOneWidget);

    // ── Tipp auf „Zeiterfassung beenden“ ───────────────────────────────
    final stopRect = t.getRect(stopButton);
    regions['beenden_knopf'] = stopRect;
    final stopPart = _fraction(stopRect);
    expect(stopPart['y'], greaterThanOrEqualTo(freeTop));
    expect(stopPart['y']! + stopPart['hoehe']!, lessThanOrEqualTo(freeBottom),
        reason: 'Beenden-Knopf liegt beim Tipp nicht in der freien Mitte');
    trace('vor dem Tipp');
    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(stopRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    release = rec.frames - 1;
    await finger.up(timeStamp: _timeOf(release));

    // ── beendet: die App ergänzt zwei Pausen ───────────────────────────
    while (autoCards.evaluate().isEmpty) {
      expect(rec.frames - release, lessThan(_fps),
          reason: 'Pausen wurden nicht ergänzt');
      await frame();
    }
    marks['beendet'] = rec.frames - 1;
    expect(stopButton, findsNothing);
    expect(startButton, findsOneWidget);
    expect(autoCards, findsNWidgets(2));
    expect(find.text(l10n.noBreaksYet), findsNothing);
    trace('beendet');
    for (var i = 1; i < show; i++) {
      await frame();
    }

    // ── ruhiger Wisch: beide Karten rücken in die freie Fläche ─────────
    marks['wisch_karten'] = await _dragBy(
        t, rec, frame, _at(0.75, 0.66), -_longBreakSwipeCardDistance,
        frames: drag, hold: 2);
    while (!quiet()) {
      expect(rec.frames - marks['wisch_karten']!, lessThan(2 * _fps),
          reason: 'Seite kommt nicht zur Ruhe');
      await frame();
    }
    // Erstes Bild, ab dem die Seite an ihrer endgültigen Stelle steht (der
    // Finger liegt dann noch kurz still auf, bevor er abhebt).
    var settled = rec.frames - 1;
    while (positions[settled - 1] == scroll.pixels) {
      settled--;
    }
    marks['ergaenzt'] = settled;
    trace('ergaenzt');
    // Am Seitenende oder höchstens 2 logische Pixel davor (der Finger
    // schiebt die Seite nie über das Ende hinaus, sonst dehnt Android sie).
    expect(scroll.maxScrollExtent - scroll.pixels, inInclusiveRange(0, 2));

    final cards = cardRects();
    final both = cards.first.expandToInclude(cards.last);
    final bothPart = _fraction(both);
    expect(bothPart['y'], greaterThanOrEqualTo(videoTop));
    expect(bothPart['y']! + bothPart['hoehe']!, lessThanOrEqualTo(videoBottom),
        reason: 'Karten liegen nicht in der freien Fläche des Videos');
    regions['pause_karte_1'] = cards.first;
    regions['pause_karte_2'] = cards.last;
    regions['pausen_karten'] = both;
    // Zeitraum und Dauer der ergänzten Pausen, in der Reihenfolge der Liste.
    String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:'
        '${d.minute.toString().padLeft(2, '0')}';
    String line(DateTime start, int minutes) => '${hm(start)} - '
        '${hm(start.add(Duration(minutes: minutes)))} · '
        '${l10n.breakDurationMinutes(minutes)}';
    final first = shortsStart.add(const Duration(hours: 4));
    final second = first.add(const Duration(minutes: 30 + 120));
    final line1 = find.text(line(first, 30));
    final line2 = find.text(line(second, 15));
    expect(t.getRect(line1).top, lessThan(t.getRect(line2).top));
    regions['pause_zeile_1'] = _textRect(t, line1);
    regions['pause_zeile_2'] = _textRect(t, line2);
    regions['endzeit_feld'] = t.getRect(find
        .ancestor(
            of: find.text(l10n.endTimeLabel),
            matching: find.byType(InputDecorator))
        .first);

    // ── die Seite steht bis zum Ende ───────────────────────────────────
    while (rec.frames < length) {
      await frame();
    }
    expect(positions.skip(settled), everyElement(positions[settled]));
    expect(cardRects(), cards);
    // Netto = Brutto − 45 Minuten.
    expect(find.text(_hms(worked(0) - const Duration(minutes: 45))),
        findsOneWidget);
    trace('Bild ${length - 1}');

    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `ueberstunden` (Gleitzeitkonto, Free): der laufende Tag der
  // Store-Bilder um 16:40 Uhr (Beginn 7:52 Uhr, Mittagspause 30 Minuten,
  // Timer läuft, „Heutige Überstunden“ im Plus). Die Seite steht 9 s ruhig
  // am Seitenanfang, nur Timer und Brutto-Zeile zählen. Keine Geste.
  testWidgets('ueberstunden_nachmittags',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const length = 9 * _fps; // 9 s
    // Wie in `feierabend_mittags`: 2 s vom Öffnen bis zum ersten Bild, damit
    // die Schläge des Timers auf die vollen Sekunden der Folge fallen.
    const leadIn = Duration(seconds: 2);

    final today = storeTodayEntry(storeTextsDe);
    final rec = _Recorder(t, 'ueberstunden_nachmittags', startsAt: storeNow);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, entries: shortsEntries(today));
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final l10n = l10nOf(t);

    final stopButton = find.widgetWithText(
        ElevatedButton, l10n.stopTimeTracking,
        skipOffstage: true);
    expect(stopButton, findsOneWidget);
    final scroll = Scrollable.of(t.element(stopButton)).position;

    /// Anwesenheit und Netto-Arbeitszeit [seconds] nach Beginn der Folge,
    /// aus dem Eintrag gerechnet (eine abgeschlossene Pause).
    expect(today.breaks, hasLength(1));
    final lunch =
        today.breaks.single.end!.difference(today.breaks.single.start);
    Duration gross(int seconds) =>
        storeNow.difference(today.workStart!) + Duration(seconds: seconds);
    Duration net(int seconds) => gross(seconds) - lunch;
    // Der Tag liegt über dem Soll: „Heutige Überstunden“ ist nicht rot.
    expect(net(0), greaterThan(const Duration(hours: 8)));

    Rect field(String label) => t.getRect(find
        .ancestor(of: find.text(label), matching: find.byType(InputDecorator))
        .first);
    Map<String, Rect> measure(int seconds) => {
          'timer': _textRect(t, find.text(_hms(net(seconds)))),
          'brutto_zeile': _textRect(
              t, find.text(l10n.grossAttendance(_hms(gross(seconds))))),
          'ueberstunden_gesamt': _overtimeRect(t, l10n.overtimeTotalLabel),
          'heutige_ueberstunden': _overtimeRect(t, l10n.overtimeTodayLabel),
          'feierabend_zeile':
              _textRect(t, find.textContaining(l10n.expectedEndTime(''))),
          'gleitzeit_null_zeile': _textRect(
              t, find.textContaining(l10n.expectedEndTimeWithBalance(''))),
          'startzeit_feld': field(l10n.startTimeLabel),
          'endzeit_feld': field(l10n.endTimeLabel),
        };

    /// Was die App gerade anzeigt (für den Sprechtext des Videos): alle
    /// Texte des Dashboards von oben nach unten, dazu die Zeitfelder.
    void trace(String when) {
      if (!_trace) return;
      final dashboard = find.byType(DashboardScreen);
      final texts = t
          .widgetList<RichText>(
              find.descendant(of: dashboard, matching: find.byType(RichText)))
          .map((r) => r.text.toPlainText())
          .where((s) => s.trim().isNotEmpty && s.codeUnitAt(0) < 0xE000)
          .join(' | ');
      final fields = t
          .widgetList<EditableText>(find.descendant(
              of: dashboard, matching: find.byType(EditableText)))
          .map((e) => e.controller.text)
          .join(' | ');
      final colors = [
        for (final label in [l10n.overtimeTotalLabel, l10n.overtimeTodayLabel])
          '$label: ${t.widgetList<Text>(find.descendant(of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first, matching: find.byType(Text))).map((w) => '${w.data} ${w.style?.color}').join(', ')}',
      ];
      debugPrint('$when (Uhr ${rec.clock()}): $texts || Felder: $fields '
          '|| Farben: $colors');
    }

    expect(scroll.pixels, 0);
    final regions = measure(0);
    trace('Bild 0');
    if (_trace) {
      for (final e in regions.entries) {
        debugPrint('${e.key}: y ${(e.value.top * screenDpr).round()} bis '
            '${(e.value.bottom * screenDpr).round()} px');
      }
    }
    for (var i = 0; i < length; i++) {
      await rec.record(1);
      final frame = rec.frames - 1;
      expect(find.byType(SnackBar), findsNothing, reason: 'Bild $frame');
      expect(t.takeException(), isNull, reason: 'Bild $frame');
      expect(scroll.pixels, 0, reason: 'Bild $frame');
      // Zu jeder vollen Sekunde zeigen Timer und Brutto-Zeile genau diese
      // Sekunde, dazwischen die davor.
      final seconds = frame ~/ _fps;
      expect(find.text(_hms(net(seconds))), findsOneWidget,
          reason: 'Bild $frame');
      expect(
          find.text(l10n.grossAttendance(_hms(gross(seconds)))), findsOneWidget,
          reason: 'Bild $frame');
    }
    expect(rec.frames, length);
    expect(rec.clock(), storeNow.add(_timeOf(length - 1)));
    expect(stopButton, findsOneWidget);
    expect(measure((length - 1) ~/ _fps), regions);
    trace('Bild ${length - 1}');

    await rec.finish(marks: const {}, regions: regions);
    await rec.app.close();
  });

  // Video `prognose` (Premium): Berichte, Reiter „Insights“. Die Seite steht
  // am Anfang, solange die Frage läuft (die Platte des Videos deckt dabei die
  // Karte „Prognose zum Jahresende“); dann holt ein ruhiger Wisch ohne
  // Ausschwingen die Karte nach oben, dort steht die Seite bis zum Ende.
  testWidgets('ueberstunden_trend',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    // Abgestimmt auf den Ton des Videos: Der Finger setzt mit dem Ende der
    // Frage auf (Bild 97, die Platte blendet bis Bild 100 aus).
    const idle = 97; // 3,2 s ruhig am Seitenanfang
    const drag = 18; // Finger zieht 0,6 s weich nach oben
    const length = 283; // 9,4 s
    // Weg des Fingers: Die Seite scrollt um die Berührungsschwelle weniger
    // (rund 18 logische Pixel). Danach steht die Überschrift „Wochen-Trend“
    // auf Höhe des Premium-Kennzeichens im Video (rechts daneben ist die
    // Zeile leer), die Zeilen der Karte darunter.
    const trendSwipeDistance = 138.0;
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;
    // Premium-Kennzeichen des Videos: y 280 bis 356 von 1920, rechts.
    const badgeBottom = 356 / 1920;

    final rec = _Recorder(t, 'ueberstunden_trend', startsAt: shortsAfterLunch);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 4), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final weeklyCard = find.byKey(const ValueKey('trend-weekly'));
    final forecastCard = find.byKey(const ValueKey('trend-forecast'));
    final chartCard = find
        .ancestor(
            of: find.text(l10n.trendWorkedTitleWeek),
            matching: find.byType(Card))
        .first;
    expect(weeklyCard, findsOneWidget);
    expect(forecastCard, findsOneWidget);
    final scroll = Scrollable.of(t.element(forecastCard)).position;

    /// Texte einer Karte, von oben nach unten (für den Sprechtext).
    String texts(Finder card) => t
        .widgetList<RichText>(
            find.descendant(of: card, matching: find.byType(RichText)))
        .map((r) => r.text.toPlainText())
        .where((s) => s.trim().isNotEmpty && s.codeUnitAt(0) < 0xE000)
        .join(' | ');
    void trace(String when) {
      if (!_trace) return;
      String px(Rect r) => 'y ${(r.top * screenDpr).round()} bis '
          '${(r.bottom * screenDpr).round()} px';
      debugPrint('$when (Uhr ${rec.clock()}, Scroll '
          '${scroll.pixels.toStringAsFixed(1)}/'
          '${scroll.maxScrollExtent.toStringAsFixed(1)}): '
          'Wochen-Trend ${px(t.getRect(weeklyCard))}: ${texts(weeklyCard)} '
          '|| Prognose ${px(t.getRect(forecastCard))}: '
          '${texts(forecastCard)} || Diagramm ab '
          '${px(t.getRect(chartCard))}');
    }

    final positions = <double>[];
    Future<void> frame() async {
      await rec.record(1);
      positions.add(scroll.pixels);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    // ── Seitenanfang: Lage der Karten im ersten Bild ───────────────────
    expect(scroll.pixels, 0);
    regions['wochen_trend_oben'] = t.getRect(weeklyCard);
    regions['prognose_karte_oben'] = t.getRect(forecastCard);
    regions['diagramm_oben'] = t.getRect(chartCard);
    trace('Bild 0');
    for (var i = 0; i < idle; i++) {
      await frame();
    }
    expect(positions, everyElement(0.0));

    // ── ruhiger Wisch: die Prognose-Karte rückt nach oben ──────────────
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.5, 0.7), -trendSwipeDistance,
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['wisch']!, lessThan(2 * _fps),
          reason: 'Seite kommt nicht zur Ruhe');
      await frame();
    }
    // Erstes Bild, ab dem die Seite an ihrer endgültigen Stelle steht.
    var settled = rec.frames - 1;
    while (settled > 0 && positions[settled - 1] == scroll.pixels) {
      settled--;
    }
    marks['prognose'] = settled;
    trace('prognose');

    final cardRect = t.getRect(forecastCard);
    final cardPart = _fraction(cardRect);
    expect(cardPart['y'], greaterThanOrEqualTo(videoTop));
    expect(cardPart['y']! + cardPart['hoehe']!, lessThanOrEqualTo(videoBottom),
        reason: 'Prognose-Karte liegt nicht in der freien Fläche des Videos');
    regions['prognose_karte'] = cardRect;
    // Neben dem Premium-Kennzeichen steht nur die Überschrift „Wochen-Trend“
    // (unter der Leiste der Reiter); alle Zeilen darunter beginnen erst unter
    // dem Kennzeichen.
    final weekTitle = _fraction(_textRect(t, find.text(l10n.trendWeekTitle)));
    expect(weekTitle['y'], greaterThanOrEqualTo(videoTop));
    for (final e in find
        .descendant(of: weeklyCard, matching: find.byType(RichText))
        .evaluate()) {
      final text = (e.widget as RichText).text.toPlainText();
      if (text == l10n.trendWeekTitle) continue;
      expect(_fraction(_textRect(t, find.byWidget(e.widget)))['y'],
          greaterThanOrEqualTo(badgeBottom),
          reason: '„$text“ liegt unter dem Premium-Kennzeichen');
    }

    // ── die Seite steht bis zum Ende ───────────────────────────────────
    while (rec.frames < length) {
      await frame();
    }
    expect(positions.skip(settled), everyElement(positions[settled]));
    expect(t.getRect(forecastCard), cardRect);
    trace('Bild ${length - 1}');

    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `pdf` (Premium): Berichte, Reiter „Jährlich“. Die Seite steht ruhig
  // am Seitenanfang, solange Frage und Einleitung laufen; dann tippt der
  // Finger auf „PDF-Export“, das echte Popup-Menü klappt animiert auf und
  // zeigt Jahresbericht, Home-Office-Auswertung sowie Urlaub und Krankheit
  // als PDF.
  testWidgets('jahr_pdf_export', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    // Abgestimmt auf den Ton von `pdf.yaml`: Szene 1 (117 Bilder) + Szene 2
    // bis zum Beginn von „tippen“ (62 Bilder) = Bild 179.
    const idle = 179;
    const press = 6; // Finger 0,2 s auf dem Button
    const length = 336; // 11,2 s (deckt alle 333 App-Bilder)
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;
    // Premium-Kennzeichen des Videos: y 280 bis 356 von 1920, rechts.
    const badgeBottom = 356 / 1920;

    final rec = _Recorder(t, 'jahr_pdf_export', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 3), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final exportButton = find.byKey(const ValueKey('yearlyExportMenu'));
    expect(exportButton, findsOneWidget);

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    // ── Seitenanfang: Button und Zeilenpositionen vermessen ────────────
    final buttonRect = t.getRect(exportButton);
    final buttonPart = _fraction(buttonRect);
    expect(buttonPart['y'], greaterThanOrEqualTo(badgeBottom),
        reason: 'PDF-Export liegt unter dem Premium-Kennzeichen');
    expect(
        buttonPart['y']! + buttonPart['hoehe']!, lessThanOrEqualTo(videoBottom),
        reason: 'PDF-Export liegt in der unteren Schutzzone');
    regions['pdf_export_knopf'] = buttonRect;

    if (_trace) {
      String px(Rect r) => 'y ${(r.top * screenDpr).round()} bis '
          '${(r.bottom * screenDpr).round()} px';
      debugPrint('pdf_export_knopf: ${px(buttonRect)}');
      for (final w in t.widgetList<RichText>(find.byType(RichText))) {
        final txt = w.text.toPlainText().trim();
        if (txt.isEmpty || txt.codeUnitAt(0) >= 0xE000) continue;
        final rect = t.getRect(find.byWidget(w).first);
        if (rect.top * screenDpr >= 250 && rect.bottom * screenDpr <= 1600) {
          debugPrint('  TEXT ${px(rect)}: $txt');
        }
      }
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // ── Tipp auf „PDF-Export“ ──────────────────────────────────────────
    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(buttonRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    // ── Popup-Menü klappt animiert auf und kommt zur Ruhe ──────────────
    final itemYearly = find.text(l10n.exportYearlyReportPdfButton);
    final itemHomeOffice = find.text(l10n.exportHomeOfficePdfButton);
    final itemLeave = find.text(l10n.exportLeaveReportPdfButton);
    while (itemYearly.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'PDF-Menü öffnet sich nicht oder kommt nicht zur Ruhe');
      await frame();
    }
    marks['menue_offen'] = rec.frames - 1;
    expect(itemYearly, findsOneWidget);
    expect(itemHomeOffice, findsOneWidget);
    expect(itemLeave, findsOneWidget);

    final menuCard =
        find.ancestor(of: itemYearly, matching: find.byType(Material)).first;
    final menuRect = t.getRect(menuCard);
    final menuPart = _fraction(menuRect);
    expect(menuPart['y'], greaterThanOrEqualTo(videoTop));
    expect(menuPart['y']! + menuPart['hoehe']!, lessThanOrEqualTo(videoBottom),
        reason: 'PDF-Menü liegt nicht in der freien Fläche');
    regions['pdf_menue'] = menuRect;

    if (_trace) {
      debugPrint('pdf_menue: y ${(menuRect.top * screenDpr).round()} bis '
          '${(menuRect.bottom * screenDpr).round()} px, '
          'x ${(menuRect.left * screenDpr).round()} bis '
          '${(menuRect.right * screenDpr).round()} px');
    }

    // ── Menü steht ruhig bis zum Ende ──────────────────────────────────
    while (rec.frames < length) {
      await frame();
    }
    expect(t.getRect(menuCard), menuRect);

    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `home-office-tage` (Free): Dashboard um 16:40 Uhr (Tag im Plus,
  // keine rote Zahl), Home-Office-Schalter zunächst aus. Ruhe am Seitenanfang
  // während der Frage, ruhiger Wisch nach oben bis zum Schalter „Von zu Hause
  // gearbeitet“, echter Tipp -> Schalter gleitet animiert auf AN.
  testWidgets('home_office_tag', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const idle = 124; // S1 (124 Bilder = 4,13 s) ruhig am Seitenanfang
    const drag = 18; // Finger zieht 0,6 s weich nach oben
    const press = 6; // Finger 0,2 s auf dem Schalter
    const length = 325; // 10,8 s (deckt alle 315 App-Bilder)
    const leadIn = Duration(seconds: 2);
    const freeTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final rec = _Recorder(t, 'home_office_tag', startsAt: storeNow);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, entries: shortsEntries(shortsTodayNoHomeOffice()));
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final hoTile = find.ancestor(
        of: find.text(l10n.homeOfficeToggleLabel),
        matching: find.byType(SwitchListTile));
    expect(hoTile, findsOneWidget);
    expect(t.widget<SwitchListTile>(hoTile).value, isFalse);
    final scroll = Scrollable.of(t.element(hoTile)).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    // ── Seitenanfang während der Frage ─────────────────────────────────
    expect(scroll.pixels, 0);
    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // ── ruhiger Wisch nach oben: Schalter rückt in die obere freie Mitte ─
    // Finger startet rechts neben der Überschrift „Heutige Überstunden“ (leer).
    final beforeRect = t.getRect(hoTile);
    // Ziel: Oberkante des Schalters bei ca. y = 0,28 (538 px), damit das
    // Schild (ca. 313 px + 36 px Abstand) sauber darunter in [250..1500] liegt.
    final targetTop = screenHeight / screenDpr * 0.28;
    final desiredDelta =
        (beforeRect.top - targetTop).clamp(0.0, scroll.maxScrollExtent);
    // Berührungsschwelle (~18 log. px) einkalkulieren.
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.65), -(desiredDelta + 18.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['wisch']!, lessThan(2 * _fps),
          reason: 'Seite kommt nach dem Wisch nicht zur Ruhe');
      await frame();
    }
    for (var i = 0; i < 6; i++) {
      await frame();
    }

    // ── Tipp direkt auf den Schalter rechts in „Von zu Hause gearbeitet“ ──
    final switchRect = t.getRect(hoTile);
    final switchKnob =
        find.descendant(of: hoTile, matching: find.byType(Switch)).first;
    final knobRect = t.getRect(switchKnob);
    final switchPart = _fraction(switchRect);
    expect(switchPart['y'], greaterThanOrEqualTo(freeTop));
    expect(switchPart['y']! + switchPart['hoehe']!, lessThanOrEqualTo(0.60),
        reason: 'Home-Office-Schalter liegt zu tief für das Schild darunter');
    regions['home_office_schalter'] = switchRect;
    regions['home_office_knopf'] = knobRect;
    if (_trace) {
      debugPrint(
          'home_office_schalter: y ${(switchRect.top * screenDpr).round()} '
          'bis ${(switchRect.bottom * screenDpr).round()} px; '
          'home_office_knopf: x ${(knobRect.left * screenDpr).round()}..'
          '${(knobRect.right * screenDpr).round()} '
          'y ${(knobRect.top * screenDpr).round()}..'
          '${(knobRect.bottom * screenDpr).round()} px '
          '(scroll ${scroll.pixels.toStringAsFixed(1)}/${scroll.maxScrollExtent.toStringAsFixed(1)})');
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(knobRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    while (!t.widget<SwitchListTile>(hoTile).value ||
        t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'Home-Office-Schalter schaltet nicht ein');
      await frame();
    }
    marks['aktiv'] = rec.frames - 1;
    expect(t.widget<SwitchListTile>(hoTile).value, isTrue);
    expect(switchPart['y']! + switchPart['hoehe']!,
        lessThanOrEqualTo(videoBottom));

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `resturlaub` (Free): Einstellungen (Resturlaub-Karte aus dem
  // Store-Datensatz: 4 von 30 Tagen übrig, 26 genommen, 3 Kranktage). Ruhe am
  // Seitenanfang (Frage verdeckt den Bereich darunter), dann ruhiger Wisch auf
  // die Resturlaub-Karte in die obere freie Fläche.
  testWidgets('resturlaub_anzeige',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 90; // S1 (90 Bilder = 3,00 s)
    const drag = 18;
    const length = 230; // deckt alle 212 App-Bilder
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final rec = _Recorder(t, 'resturlaub_anzeige', startsAt: storeNow);
    // Free-Funktion: ohne Premium-Status zeigen die Einstellungen weder das
    // orangefarbene Premium-Abzeichen noch „Dein Abo“, und die Resturlaub-Karte
    // liegt im ersten Bild sauber hinter der Frage-Platte.
    rec.app = await openAppScreen(t, const ScreenMotif(page: 2), _locale,
        clock: rec.clock, isPremium: false);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final scrollFinder = find
        .descendant(
            of: find.byType(SettingsPage), matching: find.byType(Scrollable))
        .first;
    final scroll = t.state<ScrollableState>(scrollFinder).position;
    final leaveCard = find.byType(LeaveBalanceCard);

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    if (_trace && leaveCard.evaluate().isNotEmpty) {
      final r0 = t.getRect(leaveCard);
      debugPrint('resturlaub_karte Bild 0: y ${(r0.top * screenDpr).round()} '
          'bis ${(r0.bottom * screenDpr).round()} px: ${_read(t, leaveCard)}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Wisch nach oben: Resturlaub-Karte rückt in die obere freie Fläche
    // (Oberkante ca. y = 0,21 = 403 px), damit das Schild sauber darunter steht.
    final desiredDelta = leaveCard.evaluate().isNotEmpty
        ? (t.getRect(leaveCard).top - screenHeight / screenDpr * 0.21)
            .clamp(0.0, scroll.maxScrollExtent)
        : 340.0;
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.72), -(desiredDelta + 18.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    expect(leaveCard, findsOneWidget);
    // Falls die Karte noch zu tief liegt, sanft nachjustieren.
    final afterTop = t.getRect(leaveCard).top;
    final targetTop = screenHeight / screenDpr * 0.21;
    if ((afterTop - targetTop).abs() > 30) {
      final fix = (afterTop - targetTop)
          .clamp(-scroll.pixels, scroll.maxScrollExtent - scroll.pixels);
      await _dragBy(
          t, rec, frame, _at(0.88, 0.72), -(fix + (fix >= 0 ? 18.0 : -18.0)),
          frames: 10, hold: 2);
      while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
        await frame();
      }
    }
    marks['karte_sichtbar'] = rec.frames - 1;

    final cardRect = t.getRect(leaveCard);
    final cardPart = _fraction(cardRect);
    if (_trace) {
      debugPrint(
          'resturlaub_karte Ziel: y ${(cardRect.top * screenDpr).round()} '
          'bis ${(cardRect.bottom * screenDpr).round()} px: ${_read(t, leaveCard)}');
    }
    expect(cardPart['y'], greaterThanOrEqualTo(videoTop - 0.02));
    expect(cardPart['y']! + cardPart['hoehe']!, lessThanOrEqualTo(0.62),
        reason: 'Resturlaub-Karte liegt zu tief für das Schild darunter');
    expect(cardPart['y']! + cardPart['hoehe']!, lessThanOrEqualTo(videoBottom));
    regions['resturlaub_karte'] = cardRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `pausen-timer` (Free): Dashboard um 16:39:55 Uhr (Tag im Plus,
  // keine rote Zahl; Mittagspause abgeschlossen, Kaffeepause läuft seit 16:25).
  // Ruhe am Seitenanfang (Anwesenheit tickt weiter, Netto-Timer pausiert), dann
  // ruhiger Wisch nach oben bis zur laufenden Pausen-Karte („Kaffeepause ·
  // 16:25 - Läuft · 15 Min“), die bei 16:40:00 live umspringt.
  testWidgets('pause_live_timer', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const idle = 111; // S1 (111 Bilder = 3,70 s) ruhig am Seitenanfang
    const drag = 18;
    const length = 255; // 8,5 s (deckt alle 238 App-Bilder)
    const leadIn = Duration(seconds: 2);
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final startClock = DateTime(2026, 11, 11, 16, 39, 56);
    final baseToday = storeTodayEntry(storeTextsDe);
    final todayWithCoffee = baseToday.copyWith(
      breaks: [
        ...baseToday.breaks,
        BreakEntity(
          id: 'c-today',
          name: storeTextsDe.coffee,
          start: DateTime(2026, 11, 11, 16, 25),
        ),
      ],
    );

    final rec = _Recorder(t, 'pause_live_timer', startsAt: startClock);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, entries: shortsEntries(todayWithCoffee));
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final stopBreakBtn =
        find.widgetWithText(ElevatedButton, l10n.stopBreak, skipOffstage: true);
    expect(stopBreakBtn, findsOneWidget);
    final scroll = Scrollable.of(t.element(stopBreakBtn)).position;

    bool quiet() =>
        !scroll.isScrollingNotifier.value && !t.binding.hasScheduledFrame;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    expect(scroll.pixels, 0);
    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // ── ruhiger Wisch bis ans Seitenende: laufende Kaffeepause in freier Fläche
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.65), -(scroll.maxScrollExtent + 80.0),
        frames: drag, hold: 2);
    while (!quiet()) {
      await frame();
    }
    marks['pause_laeuft'] = rec.frames - 1;

    final runningCard = find
        .ancestor(
            of: find.textContaining(l10n.breakInProgress),
            matching: find.byType(Card))
        .first;
    expect(runningCard, findsOneWidget);
    final cardRect = t.getRect(runningCard);
    final cardPart = _fraction(cardRect);
    if (_trace) {
      debugPrint('laufende_pause: y ${(cardRect.top * screenDpr).round()} bis '
          '${(cardRect.bottom * screenDpr).round()} px: ${_read(t, runningCard)}');
    }
    expect(cardPart['y'], greaterThanOrEqualTo(videoTop));
    expect(cardPart['y']! + cardPart['hoehe']!, lessThanOrEqualTo(videoBottom),
        reason: 'Laufende Pausen-Karte liegt in der Schutzzone');
    regions['laufende_pause'] = cardRect;

    while (rec.frames < length) {
      await frame();
    }
    if (_trace) {
      debugPrint('Ende laufende_pause: ${_read(t, runningCard)}');
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `kalender-nachtrag` (Free): Berichte -> Täglich (November 2026),
  // ausgewählter Arbeitstag (04.11.2026, grüner Saldo). Ruhe am Seitenanfang
  // während der Frage, Wisch zum Tagesbericht, echter Tipp auf das Bearbeiten-
  // Icon -> EditWorkEntryModal gleitet auf („Eintrag für den 4.11.2026 bearbeiten“).
  testWidgets('kalender_nachtrag',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 98; // S1 (98 Bilder = 3,27 s) ruhig am Kalender
    const press = 6;
    const length = 315; // 10,5 s (deckt alle 302 App-Bilder)
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final rec = _Recorder(t, 'kalender_nachtrag', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 0), _locale,
        clock: rec.clock);
    await selectReportDay(t, rec.app.container);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final calendarCard = find.byType(Card).first;
    final calRect = t.getRect(calendarCard);
    regions['kalender_karte'] = calRect;
    final editIcon = find.byIcon(Icons.edit).first;
    expect(editIcon, findsOneWidget);
    final scroll = Scrollable.of(t.element(editIcon)).position;
    if (_trace) {
      debugPrint('kalender_karte: y ${(calRect.top * screenDpr).round()} bis '
          '${(calRect.bottom * screenDpr).round()} px');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // ── Wisch hoch zum Tagesbericht (Bearbeiten-Stift in freier Mitte) ─
    final deltaToBottom = scroll.maxScrollExtent - scroll.pixels;
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.72), -(deltaToBottom + 18.0),
        frames: 16, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    for (var i = 0; i < 12; i++) {
      await frame();
    }

    final btnRect = t.getRect(editIcon);
    final btnPart = _fraction(btnRect);
    if (_trace) {
      debugPrint('eintrag_knopf: y ${(btnRect.top * screenDpr).round()} bis '
          '${(btnRect.bottom * screenDpr).round()} px '
          '(scroll ${scroll.pixels.toStringAsFixed(1)}/${scroll.maxScrollExtent.toStringAsFixed(1)})');
    }
    expect(btnPart['y'], greaterThanOrEqualTo(videoTop));
    expect(btnPart['y']! + btnPart['hoehe']!, lessThanOrEqualTo(videoBottom),
        reason: 'Bearbeiten-Knopf liegt in der Schutzzone');
    regions['eintrag_knopf'] = btnRect;

    // ── Tipp auf das Bearbeiten-Icon ───────────────────────────────────
    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(btnRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final sheetTitle = find.textContaining('2026');
    while (find
            .byType(DropdownButtonFormField<WorkEntryType>)
            .evaluate()
            .isEmpty ||
        t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'Bearbeiten-Blatt öffnet sich nicht');
      await frame();
    }
    marks['blatt_offen'] = rec.frames - 1;

    final dropdown = find.byType(DropdownButtonFormField<WorkEntryType>).first;
    final modalHeader = find.textContaining('bearbeiten').first;
    final headRect =
        t.getRect(modalHeader).expandToInclude(t.getRect(dropdown));
    final headPart = _fraction(headRect);
    if (_trace) {
      debugPrint('bearbeiten_kopf: y ${(headRect.top * screenDpr).round()} bis '
          '${(headRect.bottom * screenDpr).round()} px (${_read(t, modalHeader)})');
    }
    expect(sheetTitle, findsWidgets);
    expect(headPart['y'], greaterThanOrEqualTo(videoTop - 0.04));
    expect(headPart['y']! + headPart['hoehe']!, lessThanOrEqualTo(0.60),
        reason: 'Bearbeiten-Kopf liegt zu tief für das Schild darunter');
    regions['bearbeiten_kopf'] = headRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // ── Paket B: Free Komfort & Schutz ─────────────────────────────────────

  // Video `feiertage-bundesland` (Free): Einstellungen (Abschnitt Bundesland).
  // Ruhe während der Frage, echter Tipp auf „Bundesland“ -> Dialog „Bundesland
  // wählen“ klappt auf (NRW angehakt).
  testWidgets('feiertage_bundesland',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 145; // S1 (105) + 40 Bilder in S2 -> Tipp auf „Bundesland“
    const press = 6;
    const length = 310; // deckt alle 297 App-Bilder
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final rec = _Recorder(t, 'feiertage_bundesland', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(page: 2), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(SettingsPage), matching: find.byType(Scrollable))
        .first;
    final bundeslandText = find.text(l10n.bundeslandTitle);
    await t.scrollUntilVisible(bundeslandText, 200, scrollable: scrollFinder);
    await scrollTo(
        t, find.ancestor(of: bundeslandText, matching: find.byType(ListTile)),
        alignment: 0.42);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final tile =
        find.ancestor(of: bundeslandText, matching: find.byType(ListTile));
    final tileRect = t.getRect(tile);
    final tilePart = _fraction(tileRect);
    if (_trace) {
      debugPrint('bundesland_zeile: y ${(tileRect.top * screenDpr).round()} '
          'bis ${(tileRect.bottom * screenDpr).round()} px');
    }
    expect(tilePart['y'], greaterThanOrEqualTo(videoTop));
    expect(tilePart['y']! + tilePart['hoehe']!, lessThanOrEqualTo(videoBottom));
    regions['bundesland_zeile'] = tileRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(tileRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final dialog = find.byType(SimpleDialog);
    while (dialog.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'Bundesland-Dialog öffnet sich nicht');
      await frame();
    }
    marks['dialog_offen'] = rec.frames - 1;

    // Kopf + erste Bundesländer des Dialogs (y ca. 260–920 px), damit das
    // Schild sauber darunter in der freien Fläche liegt.
    final dialogTitle = find.text(l10n.bundeslandPickerTitle);
    final bayern = find.text('Bayern');
    final berlin = find.text('Berlin');
    final dlgRect = t
        .getRect(dialogTitle)
        .expandToInclude(t.getRect(bayern))
        .expandToInclude(t.getRect(berlin));
    final dlgCard =
        find.descendant(of: dialog, matching: find.byType(Material)).first;
    final fullDlg = t.getRect(dlgCard);
    final highlightRect = Rect.fromLTRB(
      fullDlg.left,
      (fullDlg.top)
          .clamp(screenHeight / screenDpr * videoTop, screenHeight / screenDpr),
      fullDlg.right,
      dlgRect.bottom + 24,
    );
    if (_trace) {
      debugPrint(
          'bundesland_dialog full: y ${(fullDlg.top * screenDpr).round()} '
          'bis ${(fullDlg.bottom * screenDpr).round()} px; highlight: '
          'y ${(highlightRect.top * screenDpr).round()} bis '
          '${(highlightRect.bottom * screenDpr).round()} px');
    }
    regions['bundesland_dialog'] = highlightRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `warnungen-erinnerungen` (Free): Einstellungen -> Benachrichtigungen
  // aktiviert (18:00 Uhr, Start/Ende/Pausen). Tipp öffnet den Dialog.
  testWidgets('erinnerungen_dialog',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle =
        130; // S1 (88) + 42 Bilder in S2 -> Tipp auf „Benachrichtigungen“
    const press = 6;
    const length = 305; // deckt alle 290 App-Bilder
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final customSettings = SettingsEntity(
      bundesland: storeBundesland,
      use24HourFormat: true,
      locale: _locale,
      vacationDaysPerYear: storeVacationDaysPerYear,
      showWorkLocationOnDashboard: true,
      notificationsEnabled: true,
      notificationTime: '18:00',
      notifyWorkStart: true,
      notifyWorkEnd: true,
      notifyBreaks: true,
      warnOnOvertimeThreshold: true,
      overtimeThresholdHours: 20.0,
    );

    final rec = _Recorder(t, 'erinnerungen_dialog', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(page: 2), _locale,
        clock: rec.clock, settingsOverride: customSettings);
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(SettingsPage), matching: find.byType(Scrollable))
        .first;
    final notifText = find.text(l10n.notificationsTitle);
    await t.scrollUntilVisible(notifText, 200, scrollable: scrollFinder);
    await scrollTo(
        t, find.ancestor(of: notifText, matching: find.byType(ListTile)),
        alignment: 0.42);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final tile = find.ancestor(of: notifText, matching: find.byType(ListTile));
    final tileRect = t.getRect(tile);
    final tilePart = _fraction(tileRect);
    if (_trace) {
      debugPrint(
          'benachrichtigungen_zeile: y ${(tileRect.top * screenDpr).round()} '
          'bis ${(tileRect.bottom * screenDpr).round()} px');
    }
    expect(tilePart['y'], greaterThanOrEqualTo(videoTop));
    expect(tilePart['y']! + tilePart['hoehe']!, lessThanOrEqualTo(videoBottom));
    regions['benachrichtigungen_zeile'] = tileRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(tileRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final dialog = find.byType(Dialog);
    while (dialog.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'Benachrichtigungen-Dialog öffnet sich nicht');
      await frame();
    }
    marks['dialog_offen'] = rec.frames - 1;

    final timeText = find.text('18:00').last;
    final dlgCard =
        find.descendant(of: dialog, matching: find.byType(Material)).first;
    final fullDlg = t.getRect(dlgCard);
    final timeRect = t.getRect(timeText);
    final areaRect = Rect.fromLTRB(
      fullDlg.left + 16,
      (timeRect.top - 20)
          .clamp(screenHeight / screenDpr * videoTop, screenHeight / screenDpr),
      fullDlg.right - 16,
      timeRect.bottom + 20,
    );
    if (_trace) {
      debugPrint(
          'erinnerungen_bereich: y ${(areaRect.top * screenDpr).round()} '
          'bis ${(areaRect.bottom * screenDpr).round()} px');
    }
    regions['erinnerungen_bereich'] = areaRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `datenschutz-sperre` (Free): Einstellungen im Dunkelmodus,
  // Abschnitt PIN-/Biometrie-Sperre. Echter Tipp öffnet PinSetupDialog.
  testWidgets('app_sperre_dialog',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle =
        115; // S1 (74) + 41 Bilder in S2 -> Tipp auf „PIN-/Biometrie-Sperre“
    const press = 6;
    const length = 305; // deckt alle 293 App-Bilder
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final rec = _Recorder(t, 'app_sperre_dialog', startsAt: storeNow);
    rec.app = await openAppScreen(
        t, const ScreenMotif(page: 2, dark: true), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(SettingsPage), matching: find.byType(Scrollable))
        .first;
    final lockText = find.text(l10n.pinLockTitle);
    await t.scrollUntilVisible(lockText, 200, scrollable: scrollFinder);
    await scrollTo(
        t, find.ancestor(of: lockText, matching: find.byType(SwitchListTile)),
        alignment: 0.42);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final tile =
        find.ancestor(of: lockText, matching: find.byType(SwitchListTile));
    // Titelzeile „PIN-/Biometrie-Sperre“ liegt komplett über y = 1500 px
    // (der untere Rand des SwitchListTile ragt knapp in die Schutzzone).
    final tileRect = _textRect(t, lockText);
    final tilePart = _fraction(tileRect);
    expect(tile, findsOneWidget);
    if (_trace) {
      debugPrint('sperre_schalter: y ${(tileRect.top * screenDpr).round()} '
          'bis ${(tileRect.bottom * screenDpr).round()} px');
    }
    expect(tilePart['y'], greaterThanOrEqualTo(videoTop));
    expect(tilePart['y']! + tilePart['hoehe']!, lessThanOrEqualTo(videoBottom));
    regions['sperre_schalter'] = tileRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(tileRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final dialog = find.byType(AlertDialog);
    while (dialog.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'PIN-Dialog öffnet sich nicht');
      await frame();
    }
    marks['dialog_offen'] = rec.frames - 1;

    final dlgCard =
        find.descendant(of: dialog, matching: find.byType(Material)).first;
    final dlgRect = t.getRect(dlgCard);
    if (_trace) {
      debugPrint('pin_dialog: y ${(dlgRect.top * screenDpr).round()} bis '
          '${(dlgRect.bottom * screenDpr).round()} px');
    }
    regions['pin_dialog'] = dlgRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // ── Paket C: Premium-Auswertungen ──────────────────────────────────────

  // Video `jahresvergleich` (Premium): Berichte -> Jährlich (2026). Ruhe am
  // Seitenanfang, dann ruhiger Wisch runter zur Karte „Vergleich 2026 mit 2025“.
  testWidgets('jahr_vergleich', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const idle = 99; // S1 (99 Bilder = 3,30 s)
    const drag = 20;
    const length = 280; // deckt alle 270 App-Bilder
    const badgeBottom = 356 / 1920;

    final rec = _Recorder(t, 'jahr_vergleich', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 3), _locale,
        clock: rec.clock);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final scrollFinder = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    final scroll = t.state<ScrollableState>(scrollFinder).position;
    final compareCard = find.byKey(const ValueKey('yearlyComparisonCard'));

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Wisch runter zur Vergleichskarte (Oberkante direkt unter Premium-Kennzeichen,
    // damit die Karte darüber komplett aus dem Sichtfeld rollt).
    final targetTop = screenHeight / screenDpr * (badgeBottom + 0.002);
    final delta = compareCard.evaluate().isNotEmpty
        ? (t.getRect(compareCard).top - targetTop)
            .clamp(0.0, scroll.maxScrollExtent)
        : 380.0;
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.72), -(delta + 18.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    expect(compareCard, findsOneWidget);
    final afterTop = t.getRect(compareCard).top;
    if ((afterTop - targetTop).abs() > 25) {
      final fix = (afterTop - targetTop)
          .clamp(-scroll.pixels, scroll.maxScrollExtent - scroll.pixels);
      await _dragBy(
          t, rec, frame, _at(0.88, 0.72), -(fix + (fix >= 0 ? 18.0 : -18.0)),
          frames: 10, hold: 2);
      while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
        await frame();
      }
    }
    // Kurz warten bis YearlyComparisonCard geladen ist.
    for (var i = 0; i < 6; i++) {
      await frame();
    }
    marks['vergleich'] = rec.frames - 1;

    final workedRow = find.byKey(const ValueKey('yearCompareRow-worked'));
    expect(workedRow, findsOneWidget);
    final workedRect = t.getRect(workedRow);
    final cardRect = t.getRect(compareCard);
    regions['vergleich_arbeitszeit'] = workedRect;
    regions['vergleich_karte'] = cardRect;
    if (_trace) {
      debugPrint('vergleich_karte: y ${(cardRect.top * screenDpr).round()} bis '
          '${(cardRect.bottom * screenDpr).round()} px');
      debugPrint(
          'vergleich_arbeitszeit: y ${(workedRect.top * screenDpr).round()} '
          'bis ${(workedRect.bottom * screenDpr).round()} px');
      for (final k in [
        'worked',
        'overtime',
        'workDays',
        'vacationDays',
        'sickDays',
        'holidayDays'
      ]) {
        final f = find.byKey(ValueKey('yearCompareRow-$k'));
        if (f.evaluate().isNotEmpty) {
          final sem = t.widget<Semantics>(f);
          debugPrint('  ROW $k: ${sem.properties.label}');
        }
      }
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `berichte-uebersicht` (Premium): Berichte -> Monatlich (Oktober 2026,
  // letzter vollständiger Monat). Ruhe am Seitenanfang, ruhiger Wisch auf die
  // Monats-Statistikkarte und Wochenübersicht.
  testWidgets('monatsbericht_ansicht',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 116; // S1 (116 Bilder = 3,87 s)
    const drag = 18;
    const length = 320; // deckt alle 309 App-Bilder

    final rec = _Recorder(t, 'monatsbericht_ansicht', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 2), _locale,
        clock: rec.clock);
    rec.app.container
        .read(reportsViewModelProvider.notifier)
        .onMonthChanged(DateTime(storeToday.year, storeToday.month - 1));
    await settle(t);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final summaryCard = find
        .ancestor(
            of: find.text(l10n.totalWorkTimeLabel), matching: find.byType(Card))
        .first;
    expect(summaryCard, findsOneWidget);
    final scroll = Scrollable.of(t.element(summaryCard)).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    if (_trace) {
      final r0 = t.getRect(summaryCard);
      debugPrint('monat_karte Bild 0: y ${(r0.top * screenDpr).round()} bis '
          '${(r0.bottom * screenDpr).round()} px: ${_read(t, summaryCard)}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Leichter Wisch, damit die Karte knapp unter dem Premium-Kennzeichen steht
    // und die Wochenzeilen darunter voll ins Bild kommen.
    final beforeTop = t.getRect(summaryCard).top;
    final targetTop = screenHeight / screenDpr * 0.205;
    final delta = (beforeTop - targetTop).clamp(0.0, scroll.maxScrollExtent);
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.72), -(delta + 18.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    marks['bericht'] = rec.frames - 1;

    final cardRect = t.getRect(summaryCard);
    final workedRow = find
        .ancestor(
            of: find.text(l10n.totalWorkTimeLabel), matching: find.byType(Row))
        .first;
    final workedRect = t.getRect(workedRow);
    regions['monat_karte'] = cardRect;
    regions['monat_arbeitszeit'] = workedRect;
    if (_trace) {
      debugPrint('monat_karte Ziel: y ${(cardRect.top * screenDpr).round()} '
          'bis ${(cardRect.bottom * screenDpr).round()} px');
      debugPrint('monat_arbeitszeit: y ${(workedRect.top * screenDpr).round()} '
          'bis ${(workedRect.bottom * screenDpr).round()} px: ${_read(t, summaryCard)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `trend-diagramme` (Premium): Berichte -> Insights. Ruhe am
  // Seitenanfang (wie `prognose`), dann ruhiger Wisch runter zu den beiden
  // Diagrammen (Arbeitszeit je Woche + Überstunden im Zeitraum).
  testWidgets('trend_diagramme_wechsel',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 100; // S1 (100 Bilder = 3,33 s)
    const drag = 22;
    const length = 280; // deckt alle 269 App-Bilder

    final rec =
        _Recorder(t, 'trend_diagramme_wechsel', startsAt: shortsAfterLunch);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 4), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final barCard = find
        .ancestor(
            of: find.text(l10n.trendWorkedTitleWeek),
            matching: find.byType(Card))
        .first;
    expect(barCard, findsOneWidget);
    final scroll = Scrollable.of(t.element(barCard)).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Wisch runter: Das Balkendiagramm „Arbeitszeit je Woche“ beginnt direkt
    // unter dem Premium-Kennzeichen (y 280–356 px); die letzte Textzeile der
    // Karte darüber liegt damit unter der Tab-Leiste. Darunter bleibt Platz
    // fürs Schild.
    final beforeTop = t.getRect(barCard).top;
    final targetTop = screenHeight / screenDpr * 0.179;
    final delta = (beforeTop - targetTop).clamp(0.0, scroll.maxScrollExtent);
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.72), -(delta + 18.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    marks['diagramm'] = rec.frames - 1;

    final cardRect = t.getRect(barCard);
    regions['trend_balken_karte'] = cardRect;
    if (_trace) {
      debugPrint('trend_balken_karte: y ${(cardRect.top * screenDpr).round()} '
          'bis ${(cardRect.bottom * screenDpr).round()} px '
          '(scroll ${scroll.pixels.toStringAsFixed(1)}/${scroll.maxScrollExtent.toStringAsFixed(1)})');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `insights-wochentag` (Premium): Berichte -> Insights. Startet bei
  // den Diagrammen und wischt ruhig runter zur Wochentags-Analyse (Mo–Fr).
  testWidgets('insights_wochentage',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 84; // S1 (84 Bilder = 2,80 s)
    const drag = 22;
    const length = 260; // deckt alle 249 App-Bilder

    final rec = _Recorder(t, 'insights_wochentage', startsAt: shortsAfterLunch);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 4), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    final overtimeChartTitle = find.text(l10n.trendOvertimeTitle);
    await t.scrollUntilVisible(overtimeChartTitle, 200,
        scrollable: scrollFinder);
    await scrollTo(t, overtimeChartTitle, alignment: 0.08);

    final regions = <String, Rect>{};
    final marks = <String, int>{};
    final scroll = Scrollable.of(t.element(overtimeChartTitle)).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Wisch runter zur Wochentags-Analyse (Mo–Fr, keine roten Zahlen).
    marks['wisch'] = await _dragBy(t, rec, frame, _at(0.88, 0.72), -290.0,
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    marks['wochentage'] = rec.frames - 1;

    final weekdayHeader = find.text(l10n.weekdayAnalysisTitle);
    expect(weekdayHeader, findsOneWidget);
    final wedTile = find
        .ancestor(of: find.text('Mi').first, matching: find.byType(ListTile))
        .first;
    final wedCard =
        find.ancestor(of: wedTile, matching: find.byType(Card)).first;
    final wedRect = t.getRect(wedTile);
    regions['mittwoch_zeile'] = wedRect;
    regions['wochentag_karte'] = t.getRect(wedCard);
    if (_trace) {
      debugPrint(
          'wochentag_karte: y ${(t.getRect(wedCard).top * screenDpr).round()} '
          'bis ${(t.getRect(wedCard).bottom * screenDpr).round()} px');
      debugPrint('mittwoch_zeile: y ${(wedRect.top * screenDpr).round()} '
          'bis ${(wedRect.bottom * screenDpr).round()} px');
      for (final day in ['Mo', 'Di', 'Mi', 'Do', 'Fr']) {
        final f = find.text(day);
        if (f.evaluate().isNotEmpty) {
          final tile =
              find.ancestor(of: f.first, matching: find.byType(ListTile)).first;
          debugPrint('  DAY $day: ${_read(t, tile)}');
        }
      }
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // ── Paket D: Premium-Extras ────────────────────────────────────────────

  // Video `wochen-reflexion` (Premium): Berichte -> Wöchentlich (KW 45).
  // Echter Tipp auf „Wochen-Reflexion“ öffnet den Dialog mit Beispiel-Eintrag.
  testWidgets('wochen_reflexion_dialog',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle =
        140; // S1 (95) + 45 Bilder in S2 -> Tipp auf „Wochen-Reflexion“
    const press = 6;
    const length = 335; // deckt alle 326 App-Bilder
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final fakeReflection = _FakeWeeklyReflectionRepository(
      const WeeklyReflectionEntity(
        year: 2026,
        week: 45,
        whatWentWell: 'Projekt sauber abgeschlossen und Pausen eingehalten.',
        whatWasHard: 'Mittwoch viele Termine am Stück.',
      ),
    );

    final rec = _Recorder(t, 'wochen_reflexion_dialog', startsAt: storeNow);
    rec.app = await openAppScreen(
      t,
      const ScreenMotif(tab: 1),
      _locale,
      clock: rec.clock,
      extraOverrides: [
        weeklyReflectionRepositoryProvider.overrideWithValue(fakeReflection),
      ],
    );
    await selectReportDay(t, rec.app.container);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final refBtn = find.text(l10n.weeklyReflectionButton);
    expect(refBtn, findsOneWidget);
    final btnRect = t.getRect(refBtn);
    final btnPart = _fraction(btnRect);
    if (_trace) {
      debugPrint('reflexion_knopf: y ${(btnRect.top * screenDpr).round()} '
          'bis ${(btnRect.bottom * screenDpr).round()} px');
    }
    expect(btnPart['y'], greaterThanOrEqualTo(videoTop));
    expect(btnPart['y']! + btnPart['hoehe']!, lessThanOrEqualTo(videoBottom));
    regions['reflexion_knopf'] = btnRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(btnRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final dialog = find.byType(AlertDialog);
    while (dialog.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'Wochen-Reflexion-Dialog öffnet sich nicht');
      await frame();
    }
    // Kurz warten bis loadReflection die beiden Felder gefüllt hat.
    for (var i = 0; i < 6; i++) {
      await frame();
    }
    marks['dialog_offen'] = rec.frames - 1;

    final dlgCard =
        find.descendant(of: dialog, matching: find.byType(Material)).first;
    final dlgRect = t.getRect(dlgCard);
    if (_trace) {
      debugPrint('reflexion_dialog: y ${(dlgRect.top * screenDpr).round()} bis '
          '${(dlgRect.bottom * screenDpr).round()} px');
    }
    regions['reflexion_dialog'] = dlgRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `arbeitszeit-profile` (Premium): Dashboard mit Standard-Profil.
  // Echter Tipp auf den Profil-Wechsler, dann auf „Neues Profil“ -> öffnet den
  // mittigen Dialog „Neues Arbeitszeit-Profil“ mit eingetipptem „Nebenjob“
  // (komplett unterhalb des Premium-Kennzeichens, keine Schutzzonen-Kollision).
  testWidgets('profile_wechseln', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const idle = 132; // S1 (110) + 22 Bilder in S2 -> Tipp auf Profil-Wechsler
    const press = 6;
    const menuWait = 16; // Menü kurz sichtbar vor dem Tipp auf „Neues Profil“
    const length = 335; // deckt alle 320 App-Bilder
    const leadIn = Duration(seconds: 2);
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;
    const badgeBottom = 356 / 1920;

    final rec = _Recorder(t, 'profile_wechseln', startsAt: storeNow);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, profiles: [shortsProfiles.first]);
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final l10n = l10nOf(t);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final switcher = find.byType(WorkProfileSwitcher);
    expect(switcher, findsOneWidget);
    final swRect = t.getRect(switcher);
    regions['profil_knopf'] = swRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // 1. Echter Tipp auf den Profil-Wechsler im Header.
    marks['tipp'] = rec.frames;
    final finger1 = await t.createGesture();
    await finger1.down(swRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger1.up(timeStamp: _timeOf(rec.frames - 1));

    final newProfileItem = find.text(l10n.newProfileAction);
    while (newProfileItem.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'Profil-Wechsler-Menü öffnet sich nicht');
      await frame();
    }
    marks['menue_offen'] = rec.frames - 1;
    for (var i = 0; i < menuWait; i++) {
      await frame();
    }

    // 2. Echter Tipp auf „Neues Profil“ -> mittiger Dialog „Neues Arbeitszeit-Profil“.
    final itemRect = t.getRect(newProfileItem);
    final finger2 = await t.createGesture();
    await finger2.down(itemRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger2.up(timeStamp: _timeOf(rec.frames - 1));

    final dialog = find.byType(AlertDialog);
    while (dialog.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['menue_offen']!, lessThan(3 * _fps),
          reason: 'Dialog „Neues Profil“ öffnet sich nicht');
      await frame();
    }
    await t.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      shortsNewProfileName,
    );
    await frame();
    marks['dialog_offen'] = rec.frames - 1;

    final dlgCard =
        find.descendant(of: dialog, matching: find.byType(Material)).first;
    final dlgRect = t.getRect(dlgCard);
    final dlgPart = _fraction(dlgRect);
    if (_trace) {
      debugPrint('profil_dialog: y ${(dlgRect.top * screenDpr).round()} '
          'bis ${(dlgRect.bottom * screenDpr).round()} px (dialog_offen=${marks['dialog_offen']})');
    }
    expect(dlgPart['y'], greaterThanOrEqualTo(badgeBottom));
    expect(dlgPart['y'], greaterThanOrEqualTo(videoTop));
    expect(dlgPart['y']! + dlgPart['hoehe']!, lessThanOrEqualTo(videoBottom));
    regions['profil_dialog'] = dlgRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // ── Charge 3: Arbeitsorte, Überstunden-Grenze, Heatmap, Sprachabfragen ──

  // Video `arbeitsorte` (Free): Dashboard mit Büro & Kunde. Nach der Frage
  // ruhiger Wisch, echter Tipp auf das Bearbeiten-Icon der Arbeitsorte ->
  // WorkLocationsSheet gleitet auf, „Baustelle“ wird als dritter Chip ergänzt.
  testWidgets('arbeitsorte_blatt',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 104; // S1 (104 Bilder = 3,47 s)
    const drag = 18;
    const press = 6;
    const length = 340; // deckt alle 331 App-Bilder
    const leadIn = Duration(seconds: 2);
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final rec = _Recorder(t, 'arbeitsorte_blatt', startsAt: storeNow);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app =
        await openAppScreen(t, const ScreenMotif(), _locale, clock: rec.clock);
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    final locRow = find.byType(DashboardWorkLocations);
    expect(locRow, findsOneWidget);
    final scroll = Scrollable.of(t.element(locRow)).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Ruhiger Wisch, damit die Arbeitsorte-Zeile mittig in der freien Fläche steht.
    final beforeTop = t.getRect(locRow).top;
    final targetTop = screenHeight / screenDpr * 0.44;
    final delta = (beforeTop - targetTop).clamp(0.0, scroll.maxScrollExtent);
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.65), -(delta + 18.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    for (var i = 0; i < 4; i++) {
      await frame();
    }

    final editIcon =
        find.descendant(of: locRow, matching: find.byIcon(Icons.edit_outlined));
    final tapTarget = editIcon.evaluate().isNotEmpty ? editIcon.first : locRow;
    final tapRect = t.getRect(tapTarget);
    final tapPart = _fraction(tapRect);
    expect(tapPart['y'], greaterThanOrEqualTo(videoTop));
    expect(tapPart['y']! + tapPart['hoehe']!, lessThanOrEqualTo(videoBottom));
    regions['arbeitsorte_knopf'] = tapRect;

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(tapRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final sheet = find.byType(WorkLocationsSheet);
    while (sheet.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'Arbeitsorte-Blatt öffnet sich nicht');
      await frame();
    }
    final input = find.descendant(of: sheet, matching: find.byType(TextField));
    await t.enterText(input, 'Baustelle');
    await t.testTextInput.receiveAction(TextInputAction.done);
    for (var i = 0; i < 6; i++) {
      await frame();
    }
    marks['blatt_offen'] = rec.frames - 1;

    final sheetRect = t.getRect(sheet);
    final baustelle =
        find.descendant(of: sheet, matching: find.text('Baustelle'));
    expect(baustelle, findsOneWidget);
    final chipsRect = t
        .getRect(find.descendant(of: sheet, matching: find.text('Büro')).first)
        .expandToInclude(t.getRect(baustelle.first));
    final highlightRect = Rect.fromLTRB(
      sheetRect.left + 12,
      sheetRect.top + 8,
      sheetRect.right - 12,
      (chipsRect.bottom + 18).clamp(
          sheetRect.top + 80, screenHeight / screenDpr * videoBottom - 4),
    );
    if (_trace) {
      debugPrint(
          'arbeitsorte_sheet full: y ${(sheetRect.top * screenDpr).round()} '
          'bis ${(sheetRect.bottom * screenDpr).round()} px; chips: '
          'y ${(chipsRect.top * screenDpr).round()}..${(chipsRect.bottom * screenDpr).round()} px; '
          'highlight: y ${(highlightRect.top * screenDpr).round()}..${(highlightRect.bottom * screenDpr).round()} px '
          '(blatt_offen=${marks['blatt_offen']})');
    }
    regions['arbeitsorte_chips'] = highlightRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `ueberstunden-grenze` (Free): Einstellungen -> Benachrichtigungen ->
  // Wisch im Dialog auf den Abschnitt „Überstunden-Warnungen“ (20 Stunden).
  testWidgets('ueberstunden_grenze_dialog',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 126; // S1 (109) + 17 Bilder in S2 -> Tipp + Wisch im Dialog
    const press = 6;
    const drag = 18;
    const length = 325; // deckt alle 314 App-Bilder
    const videoTop = 250 / 1920;
    const videoBottom = 1500 / 1920;

    final customSettings = SettingsEntity(
      bundesland: storeBundesland,
      use24HourFormat: true,
      locale: _locale,
      vacationDaysPerYear: storeVacationDaysPerYear,
      showWorkLocationOnDashboard: true,
      notificationsEnabled: true,
      notificationTime: '18:00',
      notifyWorkStart: true,
      notifyWorkEnd: true,
      notifyBreaks: true,
      warnOnOvertimeThreshold: true,
      overtimeThresholdHours: 20.0,
      warnOnUndertimeThreshold: true,
      undertimeThresholdHours: 5.0,
    );

    final rec = _Recorder(t, 'ueberstunden_grenze_dialog', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(page: 2), _locale,
        clock: rec.clock, settingsOverride: customSettings);
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(SettingsPage), matching: find.byType(Scrollable))
        .first;
    final notifText = find.text(l10n.notificationsTitle);
    await t.scrollUntilVisible(notifText, 200, scrollable: scrollFinder);
    await scrollTo(
        t, find.ancestor(of: notifText, matching: find.byType(ListTile)),
        alignment: 0.42);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final tile = find.ancestor(of: notifText, matching: find.byType(ListTile));
    final tileRect = t.getRect(tile);
    regions['benachrichtigungen_zeile'] = tileRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(tileRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final dialog = find.byType(Dialog);
    while (dialog.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'Benachrichtigungen-Dialog öffnet sich nicht');
      await frame();
    }
    for (var i = 0; i < 6; i++) {
      await frame();
    }

    // Im Dialog nach unten wischen bis zum Abschnitt „Überstunden-Warnungen“.
    final dlgScrollFinder =
        find.descendant(of: dialog, matching: find.byType(Scrollable)).first;
    final dlgScroll = t.state<ScrollableState>(dlgScrollFinder).position;
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.5, 0.7), -(dlgScroll.maxScrollExtent + 60.0),
        frames: drag, hold: 2);
    while (dlgScroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    marks['warnungen_sichtbar'] = rec.frames - 1;

    final sectionTitle = find.text(l10n.overtimeWarningsSectionTitle);
    final warnTile = find.ancestor(
        of: find.text(l10n.warnOnOvertimeTitle),
        matching: find.byType(SwitchListTile));
    final thresholdField = find.descendant(
        of: dialog, matching: find.widgetWithText(TextField, '20.0'));
    expect(sectionTitle, findsOneWidget);
    expect(warnTile, findsOneWidget);
    expect(thresholdField, findsOneWidget);

    final dlgCard =
        find.descendant(of: dialog, matching: find.byType(Material)).first;
    final fullDlg = t.getRect(dlgCard);
    final areaRect = Rect.fromLTRB(
      fullDlg.left + 12,
      t
          .getRect(sectionTitle)
          .top
          .clamp(screenHeight / screenDpr * videoTop, screenHeight / screenDpr),
      fullDlg.right - 12,
      (t.getRect(thresholdField).bottom + 12).clamp(
          screenHeight / screenDpr * videoTop,
          screenHeight / screenDpr * videoBottom - 4),
    );
    if (_trace) {
      debugPrint('grenze_bereich: y ${(areaRect.top * screenDpr).round()} '
          'bis ${(areaRect.bottom * screenDpr).round()} px '
          '(warnungen_sichtbar=${marks['warnungen_sichtbar']})');
    }
    regions['grenze_bereich'] = areaRect;

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `insights-heatmap` (Premium): Berichte -> Insights. Startet bei der
  // Wochentags-Analyse und wischt ruhig runter zur Startzeit-Heatmap.
  testWidgets('insights_heatmap', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const idle = 78; // S1 (78 Bilder = 2,60 s)
    const drag = 22;
    const length = 290; // deckt alle 278 App-Bilder

    final rec = _Recorder(t, 'insights_heatmap', startsAt: shortsAfterLunch);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 4), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    final weekdayTitle = find.text(l10n.weekdayAnalysisTitle);
    await t.scrollUntilVisible(weekdayTitle, 200, scrollable: scrollFinder);
    await scrollTo(t, weekdayTitle, alignment: 0.08);

    final regions = <String, Rect>{};
    final marks = <String, int>{};
    final scroll = t.state<ScrollableState>(scrollFinder).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Bis ans Seitenende wischen -> Produktivitäts-Heatmap steht vollständig im Bild.
    final rem = (scroll.maxScrollExtent - scroll.pixels).clamp(0.0, 900.0);
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.72), -(rem + 40.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    marks['heatmap'] = rec.frames - 1;

    final heatmapHeader = find.text(l10n.productivityHeatmapTitle);
    expect(heatmapHeader, findsOneWidget);
    final headerRect = t.getRect(heatmapHeader);
    final cards = find.byType(Card);
    Finder? heatmapCard;
    for (var i = 0; i < cards.evaluate().length; i++) {
      final c = cards.at(i);
      if (t.getRect(c).top >= headerRect.top) {
        heatmapCard = c;
        break;
      }
    }
    expect(heatmapCard, isNotNull, reason: 'Heatmap-Karte nicht gefunden');
    final cardRect = t.getRect(heatmapCard!);
    regions['heatmap_karte'] = cardRect;
    regions['heatmap_titel'] = Rect.fromLTRB(
      cardRect.left,
      headerRect.top - 8,
      cardRect.right,
      headerRect.bottom + 8,
    );
    final tiles =
        find.descendant(of: heatmapCard, matching: find.byType(ListTile));
    if (tiles.evaluate().isNotEmpty) {
      regions['heatmap_zeile_1'] = t.getRect(tiles.first);
    }
    if (_trace) {
      debugPrint('heatmap_header: y ${(headerRect.top * screenDpr).round()} '
          'bis ${(headerRect.bottom * screenDpr).round()} px');
      debugPrint('heatmap_karte: y ${(cardRect.top * screenDpr).round()} '
          'bis ${(cardRect.bottom * screenDpr).round()} px '
          '(heatmap=${marks['heatmap']})');
      for (var i = 0; i < tiles.evaluate().length; i++) {
        final tile = tiles.at(i);
        final tr = t.getRect(tile);
        final trailingColors = t
            .widgetList<Text>(
                find.descendant(of: tile, matching: find.byType(Text)))
            .map((w) => '${w.data} [${w.style?.color}]')
            .join(' | ');
        debugPrint(
            '  ROW $i (y ${(tr.top * screenDpr).round()}..${(tr.bottom * screenDpr).round()}): $trailingColors');
      }
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `assistant-abfragen` (Premium): Dashboard um 16:40 Uhr. Nach der
  // Frage öffnet sich das echte Antwort-Sheet des Google Assistant (#287) für
  // „Überstunden Gesamt: +19:35“ (grün, identisch zum Dashboard).
  testWidgets('assistant_abfrage_sheet',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 95; // S1 (95 Bilder = 3,17 s)
    const length = 255; // deckt alle 242 App-Bilder
    const leadIn = Duration(seconds: 2);

    final rec = _Recorder(t, 'assistant_abfrage_sheet', startsAt: storeNow);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app =
        await openAppScreen(t, const ScreenMotif(), _locale, clock: rec.clock);
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Echtes Antwort-Sheet der Sprachabfrage (#287, Wochen-Trend) über dem Dashboard öffnen.
    final ctx = t.element(find.byType(DashboardScreen));
    // ignore: unawaited_futures
    showAssistantQuerySheet(ctx, AssistantQuery.trend);
    await frame();
    final sheet = find.byType(AssistantQuerySheet);
    while (sheet.evaluate().isEmpty ||
        find
            .descendant(of: sheet, matching: find.textContaining('+01:02'))
            .evaluate()
            .isEmpty ||
        t.binding.hasScheduledFrame) {
      expect(rec.frames - idle, lessThan(3 * _fps),
          reason: 'AssistantQuerySheet (Wochen-Trend) lädt nicht');
      await frame();
    }
    marks['antwort_offen'] = rec.frames - 1;

    final sheetRect = t.getRect(sheet);
    regions['assistant_sheet'] = sheetRect;
    final valFinder = find
        .descendant(of: sheet, matching: find.textContaining('+01:02'))
        .first;
    final valRect = t.getRect(valFinder);
    final highlightRect = Rect.fromLTRB(
      sheetRect.left + 12,
      sheetRect.top + 8,
      sheetRect.right - 12,
      (valRect.bottom + 14).clamp(
          sheetRect.top + 80, screenHeight / screenDpr * (1500 / 1920) - 4),
    );
    regions['assistant_antwort'] = highlightRect;
    if (_trace) {
      debugPrint('assistant_sheet: y ${(sheetRect.top * screenDpr).round()} '
          'bis ${(sheetRect.bottom * screenDpr).round()} px; '
          'wert: y ${(valRect.top * screenDpr).round()}..${(valRect.bottom * screenDpr).round()} px; '
          'highlight: y ${(highlightRect.top * screenDpr).round()}..${(highlightRect.bottom * screenDpr).round()} px '
          '(antwort_offen=${marks['antwort_offen']}): ${_read(t, sheet)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // ── Charge 4 (FEATURE-LISTE.md, Teil 1: 7 Free-Sequenzen) ───────────────

  // Video `gleitzeit-abbau` (Free): Dashboard um 13:30 Uhr mit realistischem
  // +02:00-Saldo, sodass „Mit Gleitzeit-Bilanz auf 0“ in der Zukunft liegt
  // (14:22 Uhr, zwei Stunden vor dem regulären Feierabend 16:22 Uhr).
  testWidgets('gleitzeit_abbau', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const length = 290; // ~9,67 s (deckt S1 + S2)
    const leadIn = Duration(seconds: 2);

    final today = storeTodayEntry(storeTextsDe);
    final rec = _Recorder(t, 'gleitzeit_abbau', startsAt: shortsAfterLunch);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(
      t,
      const ScreenMotif(),
      _locale,
      clock: rec.clock,
      entries: shortsEntries(today),
      overtimeOverride: const Duration(hours: 2),
      overtimeLastUpdate: storeToday.subtract(const Duration(days: 1)),
    );
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    await frame();
    final bilanzPrefix = l10n.expectedEndTimeWithBalance('').trim();
    final bilanzFinder = find.textContaining(bilanzPrefix);
    expect(bilanzFinder, findsOneWidget);
    final bilanzRect = _textRect(t, bilanzFinder);
    final feierabendPrefix = l10n.expectedEndTime('').trim();
    final feierabendFinder = find.textContaining(feierabendPrefix);
    expect(feierabendFinder, findsOneWidget);
    final feierabendRect = _textRect(t, feierabendFinder);

    regions['bilanz_zeile'] = Rect.fromLTRB(
      bilanzRect.left - 12,
      bilanzRect.top - 6,
      bilanzRect.right + 12,
      bilanzRect.bottom + 6,
    );
    regions['feierabend_beide'] = Rect.fromLTRB(
      (feierabendRect.left < bilanzRect.left
              ? feierabendRect.left
              : bilanzRect.left) -
          12,
      feierabendRect.top - 6,
      (feierabendRect.right > bilanzRect.right
              ? feierabendRect.right
              : bilanzRect.right) +
          12,
      bilanzRect.bottom + 6,
    );
    if (_trace) {
      debugPrint('gleitzeit_abbau: ${_read(t, find.byType(DashboardScreen))}');
      debugPrint('  bilanz_zeile: y ${(bilanzRect.top * screenDpr).round()}..'
          '${(bilanzRect.bottom * screenDpr).round()} px');
      debugPrint(
          '  feierabend_beide: y ${(feierabendRect.top * screenDpr).round()}..'
          '${(bilanzRect.bottom * screenDpr).round()} px');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `offener-vortag` (Free): Dashboard am Morgen mit offenem Eintrag vom
  // Vortag -> OpenEntryBanner -> Tipp auf „Beenden“ -> OpenEntryEndDialog.
  testWidgets('offener_vortag_banner',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 115; // S1 (~3,0 s) + Beginn S2 -> Tipp auf „Beenden“
    const press = 6;
    const length = 340; // ~11,33 s (deckt S1 + S2 + S3)

    final yesterday = storeToday.subtract(const Duration(days: 1));
    final openYesterday = WorkEntryEntity(
      id: storeDayKey(yesterday),
      date: yesterday,
      workStart:
          DateTime(yesterday.year, yesterday.month, yesterday.day, 7, 52),
      workEnd: null,
      breaks: const [],
    );
    final entries = shortsEntries(null)..[openYesterday.id] = openYesterday;
    final rec = _Recorder(
      t,
      'offener_vortag_banner',
      startsAt:
          DateTime(storeToday.year, storeToday.month, storeToday.day, 8, 5),
    );
    rec.app = await openAppScreen(
      t,
      const ScreenMotif(),
      _locale,
      clock: rec.clock,
      entries: entries,
      openEntryOverride: () => _OpenWithYesterday(openYesterday),
    );
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final banner = find.byType(OpenEntryBanner);
    expect(banner, findsOneWidget);
    final endBtn =
        find.descendant(of: banner, matching: find.text(l10n.openEntryEnd));
    expect(endBtn, findsOneWidget);
    regions['banner_bereich'] = t.getRect(banner);
    regions['beenden_knopf'] = t.getRect(endBtn);

    if (_trace) {
      final br = t.getRect(banner);
      final er = t.getRect(endBtn);
      debugPrint('offener_vortag_banner: ${_read(t, banner)}');
      debugPrint('  banner: y ${(br.top * screenDpr).round()}..'
          '${(br.bottom * screenDpr).round()} px; beenden_knopf: '
          'y ${(er.top * screenDpr).round()}..${(er.bottom * screenDpr).round()} px');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(t.getRect(endBtn).center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final dialog = find.byType(AlertDialog);
    while (dialog.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'OpenEntryEndDialog öffnet sich nicht');
      await frame();
    }
    for (var i = 0; i < 6; i++) {
      await frame();
    }
    marks['dialog_offen'] = rec.frames - 1;
    final dlgCard =
        find.descendant(of: dialog, matching: find.byType(Material)).first;
    final dlgRect = t.getRect(dlgCard);
    regions['vortag_dialog'] = dlgRect;
    if (_trace) {
      debugPrint('  vortag_dialog (offen=${marks['dialog_offen']}): '
          'y ${(dlgRect.top * screenDpr).round()}..${(dlgRect.bottom * screenDpr).round()} px: '
          '${_read(t, dialog)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `pause-nachtragen` (Free): Dashboard um 16:40 Uhr -> Wisch zu Pausen
  // -> Tipp auf Stift bei der zweiten Pause -> EditBreakModal -> live „Arzttermin“.
  testWidgets('pause_bearbeiten_dialog',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 92; // S1 (~3,0 s)
    const drag = 18;
    const press = 6;
    const length = 360; // ~12,0 s (deckt S1 + S2 + S3)
    const leadIn = Duration(seconds: 2);

    final today = storeTodayEntry(storeTextsDe).copyWith(
      breaks: [
        BreakEntity(
          id: 'l-today',
          name: storeTextsDe.lunch,
          start: DateTime(
              storeToday.year, storeToday.month, storeToday.day, 12, 10),
          end: DateTime(
              storeToday.year, storeToday.month, storeToday.day, 12, 40),
        ),
        BreakEntity(
          id: 'b-afternoon',
          name: 'Pause',
          start: DateTime(
              storeToday.year, storeToday.month, storeToday.day, 15, 0),
          end: DateTime(
              storeToday.year, storeToday.month, storeToday.day, 15, 20),
        ),
      ],
    );
    final rec = _Recorder(t, 'pause_bearbeiten_dialog', startsAt: storeNow);
    final watch = t.binding.clock.stopwatch()..start();
    rec.app = await openAppScreen(t, const ScreenMotif(), _locale,
        clock: rec.clock, entries: shortsEntries(today));
    final opened = watch.elapsed;
    expect(opened, lessThan(leadIn));
    await t.pump(leadIn - opened);

    final regions = <String, Rect>{};
    final marks = <String, int>{};
    final scrollFinder = find
        .descendant(
            of: find.byType(DashboardScreen), matching: find.byType(Scrollable))
        .first;
    final scroll = t.state<ScrollableState>(scrollFinder).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    final rem = (scroll.maxScrollExtent - scroll.pixels).clamp(0.0, 500.0);
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.85, 0.72), -(rem + 40.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    for (var i = 0; i < 10; i++) {
      await frame();
    }

    final editIcons = find.byIcon(Icons.edit);
    expect(editIcons, findsAtLeastNWidgets(2));
    final targetEdit = editIcons.last;
    final editRect = t.getRect(targetEdit);
    regions['pause_stift'] = editRect;

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(editRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final modal = find.byType(EditBreakModal);
    while (modal.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'EditBreakModal öffnet sich nicht');
      await frame();
    }
    final nameField =
        find.descendant(of: modal, matching: find.byType(TextField)).first;
    await t.enterText(nameField, 'Arzttermin');
    for (var i = 0; i < 6; i++) {
      await frame();
    }
    marks['dialog_offen'] = rec.frames - 1;
    final modalCard = find
        .descendant(
            of: find.byType(AlertDialog), matching: find.byType(Material))
        .first;
    final modalRect = t.getRect(modalCard);
    regions['pause_dialog'] = modalRect;
    if (_trace) {
      debugPrint(
          'pause_bearbeiten_dialog: edit y ${(editRect.top * screenDpr).round()}..'
          '${(editRect.bottom * screenDpr).round()} px; dialog (offen=${marks['dialog_offen']}): '
          'y ${(modalRect.top * screenDpr).round()}..${(modalRect.bottom * screenDpr).round()} px: '
          '${_read(t, modal)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `teilzeit-schicht` (Free): Einstellungen mit 4-Tage-Woche (Mo–Do,
  // 32 Std./Woche) -> Tipp auf „Arbeitstage“ -> EditWorkdaysModal zeigt Mo–Do.
  testWidgets('teilzeit_arbeitstage',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 120; // S1 (~3,2 s) + Beginn S2
    const press = 6;
    const length = 350; // ~11,67 s

    final partTimeSettings = SettingsEntity(
      weeklyTargetHours: 32.0,
      workdays: const [1, 2, 3, 4],
      bundesland: storeBundesland,
      use24HourFormat: true,
      locale: _locale,
      vacationDaysPerYear: storeVacationDaysPerYear,
      showWorkLocationOnDashboard: true,
    );
    final rec = _Recorder(t, 'teilzeit_arbeitstage', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(page: 2), _locale,
        clock: rec.clock, settingsOverride: partTimeSettings);
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final workdaysTile = find.ancestor(
        of: find.text(l10n.workdaysTitle), matching: find.byType(ListTile));
    expect(workdaysTile, findsOneWidget);
    final tileRect = t.getRect(workdaysTile);
    regions['arbeitstage_zeile'] = tileRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(tileRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final sheet = find.byType(EditWorkdaysModal);
    while (sheet.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'EditWorkdaysModal öffnet sich nicht');
      await frame();
    }
    for (var i = 0; i < 6; i++) {
      await frame();
    }
    marks['blatt_offen'] = rec.frames - 1;
    final sheetRect = t.getRect(sheet);
    // Oberer Teil des Bottom-Sheets (Überschrift + Beschreibung + Mo–So Chips),
    // innerhalb der freien Fläche (y <= 1500 px).
    final chips = find.descendant(of: sheet, matching: find.byType(FilterChip));
    final chipsBottom = t.getRect(chips.last).bottom;
    final highlightRect = Rect.fromLTRB(
      sheetRect.left + 12,
      sheetRect.top + 8,
      sheetRect.right - 12,
      (chipsBottom + 12).clamp(
          sheetRect.top + 80, screenHeight / screenDpr * (1500 / 1920) - 4),
    );
    regions['arbeitstage_blatt'] = highlightRect;
    if (_trace) {
      debugPrint(
          'teilzeit_arbeitstage: tile y ${(tileRect.top * screenDpr).round()}..'
          '${(tileRect.bottom * screenDpr).round()} px; sheet full: '
          'y ${(sheetRect.top * screenDpr).round()}..${(sheetRect.bottom * screenDpr).round()} px; '
          'chipsBottom: ${(chipsBottom * screenDpr).round()} px; '
          'highlight: y ${(highlightRect.top * screenDpr).round()}..'
          '${(highlightRect.bottom * screenDpr).round()} px (blatt_offen=${marks['blatt_offen']})');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `ueberstunden-anpassen` (Free): Einstellungen -> gescrollt auf
  // „Überstunden / Minusstunden anpassen“ -> Tipp -> AddAdjustmentModal mit +12:30.
  testWidgets('ueberstunden_anpassen_dialog',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 120;
    const press = 6;
    const length = 350;

    final rec =
        _Recorder(t, 'ueberstunden_anpassen_dialog', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(page: 2), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(SettingsPage), matching: find.byType(Scrollable))
        .first;
    final btnFinder =
        find.widgetWithText(ElevatedButton, l10n.adjustOvertimeButton);
    await t.scrollUntilVisible(btnFinder, 200, scrollable: scrollFinder);
    await scrollTo(t, btnFinder, alignment: 0.48);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final btnRect = t.getRect(btnFinder);
    regions['anpassen_knopf'] = btnRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(btnRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    final modal = find.byType(AddAdjustmentModal);
    while (modal.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'AddAdjustmentModal öffnet sich nicht');
      await frame();
    }
    final fields = find.descendant(of: modal, matching: find.byType(TextField));
    await t.enterText(fields.at(0), '12');
    await t.enterText(fields.at(1), '30');
    for (var i = 0; i < 6; i++) {
      await frame();
    }
    marks['dialog_offen'] = rec.frames - 1;
    final dlgCard = find
        .descendant(
            of: find.byType(AlertDialog), matching: find.byType(Material))
        .first;
    final dlgRect = t.getRect(dlgCard);
    regions['anpassen_dialog'] = dlgRect;
    if (_trace) {
      debugPrint(
          'ueberstunden_anpassen_dialog: btn y ${(btnRect.top * screenDpr).round()}..'
          '${(btnRect.bottom * screenDpr).round()} px; dialog (offen=${marks['dialog_offen']}): '
          'y ${(dlgRect.top * screenDpr).round()}..${(dlgRect.bottom * screenDpr).round()} px: '
          '${_read(t, modal)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `urlaub-schnelleintrag` (Free): Berichte -> Täglich (Kalender Nov 2026)
  // -> echter Long-Press-Drag über Mo 16. bis Fr 20. Nov -> Tipp auf
  // „Schnell-Eintrag für 5 Tage“ -> BatchQuickEntryDialog (Urlaub).
  testWidgets('urlaub_schnelleintrag_batch',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 100; // S1 (~3,2 s)
    const press = 6;
    const length = 360;

    final rec = _Recorder(t, 'urlaub_schnelleintrag_batch', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 0), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final grid = find.byType(GridView).first;
    final day16 = find.descendant(of: grid, matching: find.text('16')).first;
    final day20 = find.descendant(of: grid, matching: find.text('20')).first;
    final startPos = t.getRect(day16).center;
    final endPos = t.getRect(day20).center;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Echter Long-Press + Ziehen über 16.–20. November (5 Arbeitstage).
    marks['auswahl_start'] = rec.frames;
    final dragFinger = await t.createGesture();
    await dragFinger.down(startPos, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < 18; i++) {
      await frame(); // >= 500 ms für LongPressRecognizer
    }
    const steps = 16;
    for (var i = 1; i <= steps; i++) {
      final frac = i / steps;
      final pos = Offset.lerp(startPos, endPos, frac)!;
      await dragFinger.moveTo(pos, timeStamp: _timeOf(rec.frames));
      await frame();
    }
    await dragFinger.up(timeStamp: _timeOf(rec.frames - 1));
    for (var i = 0; i < 8; i++) {
      await frame();
    }

    final batchBtn = find.text(l10n.quickEntryTitleBatch(5));
    expect(batchBtn, findsOneWidget,
        reason: 'Batch-Schnelleintrag-Button nach Drag nicht sichtbar');
    // Sanft hochwischen, damit der Batch-Button voll in der freien Fläche liegt.
    final repScrollFinder = find.byType(Scrollable).first;
    final repScroll = t.state<ScrollableState>(repScrollFinder).position;
    if (t.getRect(batchBtn).bottom > screenHeight / screenDpr * (1450 / 1920)) {
      await _dragBy(t, rec, frame, _at(0.85, 0.72), -180.0,
          frames: 14, hold: 2);
      while (
          repScroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
        await frame();
      }
      for (var i = 0; i < 4; i++) {
        await frame();
      }
    }
    final btnRect = t.getRect(batchBtn);
    regions['schnelleintrag_knopf'] = btnRect;

    marks['tipp'] = rec.frames;
    final tapFinger = await t.createGesture();
    await tapFinger.down(btnRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await tapFinger.up(timeStamp: _timeOf(rec.frames - 1));

    final dialog = find.byType(BatchQuickEntryDialog);
    while (dialog.evaluate().isEmpty || t.binding.hasScheduledFrame) {
      expect(rec.frames - marks['tipp']!, lessThan(2 * _fps),
          reason: 'BatchQuickEntryDialog öffnet sich nicht');
      await frame();
    }
    for (var i = 0; i < 6; i++) {
      await frame();
    }
    marks['dialog_offen'] = rec.frames - 1;
    final dlgCard = find
        .descendant(
            of: find.byType(AlertDialog), matching: find.byType(Material))
        .first;
    final dlgRect = t.getRect(dlgCard);
    regions['urlaub_dialog'] = dlgRect;
    if (_trace) {
      debugPrint(
          'urlaub_schnelleintrag_batch: btn y ${(btnRect.top * screenDpr).round()}..'
          '${(btnRect.bottom * screenDpr).round()} px (tipp=${marks['tipp']}); '
          'dialog (offen=${marks['dialog_offen']}): '
          'y ${(dlgRect.top * screenDpr).round()}..${(dlgRect.bottom * screenDpr).round()} px: '
          '${_read(t, dialog)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `feiertag-banner` (Free): Dashboard am 1. Mai 2026 (Tag der Arbeit,
  // gesetzlicher Feiertag in NRW) -> echtes HolidayBanner oben im Dashboard.
  testWidgets('feiertag_banner_dashboard',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const length = 290; // ~9,67 s (deckt S1 + S2)

    final may1 = DateTime(2026, 5, 1, 9, 0, 0);
    final rec = _Recorder(t, 'feiertag_banner_dashboard', startsAt: may1);
    rec.app = await openAppScreen(
      t,
      const ScreenMotif(),
      _locale,
      clock: rec.clock,
      entries: shortsEntries(null),
    );

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    await frame();
    final banner = find.byType(HolidayBanner);
    expect(banner, findsOneWidget);
    final bannerRect = t.getRect(banner);
    regions['feiertag_banner'] = bannerRect;
    if (_trace) {
      debugPrint('feiertag_banner_dashboard: ${_read(t, banner)} | '
          'banner y ${(bannerRect.top * screenDpr).round()}..'
          '${(bannerRect.bottom * screenDpr).round()} px');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // ── Charge 4 (FEATURE-LISTE.md, Teil 2: 3 Free- + 4 Premium-Sequenzen) ──

  // Video `tagesbericht-detail` (Free): Berichte -> Täglich (04.11.2026) ->
  // Wisch vom Kalender runter auf die Tagesbericht-Karte (Soll, Ist, Saldo).
  testWidgets('tagesbericht_detail',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 96; // S1 (~3,2 s)
    const drag = 20;
    const length = 290;

    final rec = _Recorder(t, 'tagesbericht_detail', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 0), _locale,
        clock: rec.clock);
    await selectReportDay(t, rec.app.container);
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};
    final scrollFinder = find.byType(Scrollable).first;
    final scroll = t.state<ScrollableState>(scrollFinder).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    final rem = (scroll.maxScrollExtent - scroll.pixels).clamp(0.0, 500.0);
    marks['wisch'] = await _dragBy(
        t, rec, frame, _at(0.88, 0.72), -(rem + 40.0),
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    marks['detail_sichtbar'] = rec.frames - 1;

    final targetLabel = find.text(l10n.targetDayLabel);
    expect(targetLabel, findsOneWidget);
    final summaryCard =
        find.ancestor(of: targetLabel, matching: find.byType(Card)).first;
    final cardRect = t.getRect(summaryCard);
    regions['tagesbericht_karte'] = cardRect;
    if (_trace) {
      debugPrint('tagesbericht_detail (sichtbar=${marks['detail_sichtbar']}): '
          'card y ${(cardRect.top * screenDpr).round()}..'
          '${(cardRect.bottom * screenDpr).round()} px: ${_read(t, summaryCard)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `ohne-anmeldung` (Free): Einstellungen als Gast (nicht angemeldet) ->
  // Wisch auf die echte „Offline-Modus“-Karte („lokal auf diesem Gerät“).
  testWidgets('gast_modus_lokal', timeout: const Timeout(Duration(minutes: 30)),
      (t) async {
    const idle = 105; // S1 (~3,5 s)
    const drag = 22;
    const length = 290;

    final rec = _Recorder(t, 'gast_modus_lokal', startsAt: storeNow);
    rec.app = await openAppScreen(
      t,
      const ScreenMotif(page: 2),
      _locale,
      clock: rec.clock,
      signedIn: false,
      isPremium: false,
    );
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};
    final scrollFinder = find
        .descendant(
            of: find.byType(SettingsPage), matching: find.byType(Scrollable))
        .first;
    final scroll = t.state<ScrollableState>(scrollFinder).position;

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Runterwischen bis „Offline-Modus“-Karte mittig in der freien Fläche liegt.
    marks['wisch'] = await _dragBy(t, rec, frame, _at(0.88, 0.72), -720.0,
        frames: drag, hold: 2);
    while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
      await frame();
    }
    final offlineTitle = find.text(l10n.offlineModeTitle);
    expect(offlineTitle, findsOneWidget);
    final offlineCard =
        find.ancestor(of: offlineTitle, matching: find.byType(Card)).first;
    if (t.getRect(offlineCard).bottom >
        screenHeight / screenDpr * (1380 / 1920)) {
      await _dragBy(t, rec, frame, _at(0.88, 0.72), -260.0,
          frames: 16, hold: 2);
      while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
        await frame();
      }
    }
    marks['offline_sichtbar'] = rec.frames - 1;
    final cardRect = t.getRect(offlineCard);
    regions['offline_karte'] = cardRect;
    if (_trace) {
      debugPrint('gast_modus_lokal (sichtbar=${marks['offline_sichtbar']}): '
          'card y ${(cardRect.top * screenDpr).round()}..'
          '${(cardRect.bottom * screenDpr).round()} px: ${_read(t, offlineCard)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `design-sprache` (Free): Einstellungen (Sprache + Design sichtbar) ->
  // echter Tipp auf den Design-Schalter -> App wechselt live in den Dunkelmodus.
  testWidgets('design_sprache_wechsel',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 120; // S1 (~3,4 s) + Beginn S2
    const press = 6;
    const length = 300;

    final rec = _Recorder(t, 'design_sprache_wechsel', startsAt: storeNow);
    rec.app = await openAppScreen(
      t,
      const ScreenMotif(page: 2),
      _locale,
      clock: rec.clock,
      liveTheme: true,
      extraOverrides: [
        themeViewModelProvider.overrideWith(_LiveTheme.new),
      ],
    );
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(SettingsPage), matching: find.byType(Scrollable))
        .first;
    final designText = find.text(l10n.designTitle);
    await t.scrollUntilVisible(designText, 200, scrollable: scrollFinder);
    final designTile =
        find.ancestor(of: designText, matching: find.byType(SwitchListTile));
    await scrollTo(t, designTile, alignment: 0.42);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    final switchFinder =
        find.descendant(of: designTile, matching: find.byType(Switch)).first;
    final switchRect = t.getRect(switchFinder);
    final tileRect = t.getRect(designTile);
    regions['design_knopf'] = switchRect;
    regions['design_zeile'] = tileRect;

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    marks['tipp'] = rec.frames;
    final finger = await t.createGesture();
    await finger.down(switchRect.center, timeStamp: _timeOf(rec.frames));
    for (var i = 0; i < press; i++) {
      await frame();
    }
    await finger.up(timeStamp: _timeOf(rec.frames - 1));

    for (var i = 0; i < 16; i++) {
      await frame();
    }
    marks['dunkel_aktiv'] = rec.frames - 1;
    expect(find.text(l10n.themeDark), findsOneWidget);
    if (_trace) {
      debugPrint(
          'design_sprache_wechsel: switch y ${(switchRect.top * screenDpr).round()}..'
          '${(switchRect.bottom * screenDpr).round()} px; tile y ${(tileRect.top * screenDpr).round()}..'
          '${(tileRect.bottom * screenDpr).round()} px (dunkel=${marks['dunkel_aktiv']})');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `wochenbericht-detail` (Premium): Berichte -> Wöchentlich (KW 45) ->
  // zeigt Wochensumme (40:50:00, +00:50), PDF-Export-Button und Tagesliste.
  testWidgets('wochenbericht_detail',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const length = 290;

    final rec = _Recorder(t, 'wochenbericht_detail', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 1), _locale,
        clock: rec.clock);
    await selectReportDay(t, rec.app.container);
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    await frame();
    final totalLabel = find.text(l10n.totalWorkTimeLabel).first;
    final sumCard =
        find.ancestor(of: totalLabel, matching: find.byType(Card)).first;
    final cardRect = t.getRect(sumCard);
    regions['woche_karte'] = cardRect;
    if (_trace) {
      debugPrint(
          'wochenbericht_detail: card y ${(cardRect.top * screenDpr).round()}..'
          '${(cardRect.bottom * screenDpr).round()} px: ${_read(t, sumCard)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `monats-pdf` (Premium): Berichte -> Monatlich (September 2026 mit
  // positivem Saldo) -> hebt die beiden PDF-Buttons („PDF-Export“ +
  // „Home-Office-PDF“) oben im Monats-Tab hervor.
  testWidgets('monats_pdf_export',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const length = 290;

    final rec = _Recorder(t, 'monats_pdf_export', startsAt: storeNow);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 2), _locale,
        clock: rec.clock);
    rec.app.container
        .read(reportsViewModelProvider.notifier)
        .onMonthChanged(DateTime(2026, 7, 1));
    await settle(t);
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    await frame();
    final pdfBtn = find.text(l10n.exportPdfShortButton).first;
    final hoBtn = find.text(l10n.exportHomeOfficePdfShortButton).first;
    expect(pdfBtn, findsOneWidget);
    expect(hoBtn, findsOneWidget);
    final rowRect =
        t.getRect(pdfBtn).expandToInclude(t.getRect(hoBtn)).inflate(10);
    regions['monats_pdf_zeile'] = Rect.fromLTRB(
      16,
      rowRect.top,
      screenWidth / screenDpr - 16,
      rowRect.bottom,
    );
    if (_trace) {
      final sumCard = find
          .ancestor(
              of: find.text(l10n.totalWorkTimeLabel).first,
              matching: find.byType(Card))
          .first;
      debugPrint(
          'monats_pdf_export: row y ${(rowRect.top * screenDpr).round()}..'
          '${(rowRect.bottom * screenDpr).round()} px; sumCard: ${_read(t, sumCard)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `dauer-ueberstunden` (Premium): Berichte -> Insights mit 6
  // aufeinanderfolgenden Arbeitstagen über dem Soll -> echte Burnout-Warnkarte
  // („Du liegst seit 6 aufeinanderfolgenden Arbeitstagen über deinem Soll…“).
  testWidgets('insights_dauer_ueberstunden',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const idle = 110; // S1 (~3,6 s)
    const drag = 22;
    const length = 310;

    final entries = shortsEntries(null);
    // Letzte 6 Arbeitstage (Di 03.11. bis Di 10.11.2026) über 8 h Soll (8 h 40 m).
    final streakDays = [
      DateTime(2026, 11, 3),
      DateTime(2026, 11, 4),
      DateTime(2026, 11, 5),
      DateTime(2026, 11, 6),
      DateTime(2026, 11, 9),
      DateTime(2026, 11, 10),
    ];
    for (final d in streakDays) {
      final key = storeDayKey(d);
      entries[key] = WorkEntryEntity(
        id: key,
        date: d,
        workStart: DateTime(d.year, d.month, d.day, 7, 50),
        workEnd: DateTime(d.year, d.month, d.day, 17, 0),
        breaks: [
          BreakEntity(
            id: 'l-$key',
            name: storeTextsDe.lunch,
            start: DateTime(d.year, d.month, d.day, 12, 10),
            end: DateTime(d.year, d.month, d.day, 12, 40),
          ),
        ],
        workLocations: [storeTextsDe.office],
      );
    }

    final rec =
        _Recorder(t, 'insights_dauer_ueberstunden', startsAt: shortsAfterLunch);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 4), _locale,
        clock: rec.clock, entries: entries);
    final l10n = l10nOf(t);
    final scrollFinder = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    final scroll = t.state<ScrollableState>(scrollFinder).position;

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    for (var i = 0; i < idle; i++) {
      await frame();
    }

    // Runterwischen bis die Warnkarte (über Wochentags-Analyse) in der Mitte liegt.
    final warnIcon = find.byIcon(Icons.warning_amber_rounded);
    while (warnIcon.evaluate().isEmpty) {
      marks['wisch'] ??= rec.frames;
      await _dragBy(t, rec, frame, _at(0.88, 0.72), -360.0,
          frames: drag, hold: 2);
      while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
        await frame();
      }
      if (scroll.pixels >= scroll.maxScrollExtent - 1) break;
    }
    expect(warnIcon, findsOneWidget,
        reason: 'Burnout-Warnkarte nicht gefunden');
    final warnCard =
        find.ancestor(of: warnIcon, matching: find.byType(Card)).first;
    if (t.getRect(warnCard).bottom > screenHeight / screenDpr * (1350 / 1920)) {
      await _dragBy(t, rec, frame, _at(0.88, 0.72), -240.0,
          frames: 16, hold: 2);
      while (scroll.isScrollingNotifier.value || t.binding.hasScheduledFrame) {
        await frame();
      }
    }
    marks['warnung_sichtbar'] = rec.frames - 1;
    final cardRect = t.getRect(warnCard);
    regions['warnung_karte'] = cardRect;
    if (_trace) {
      debugPrint(
          'insights_dauer_ueberstunden (sichtbar=${marks['warnung_sichtbar']}): '
          'card y ${(cardRect.top * screenDpr).round()}..'
          '${(cardRect.bottom * screenDpr).round()} px: ${_read(t, warnCard)}');
      expect(find.textContaining('6'), findsAtLeastNWidgets(1));
      expect(find.text(l10n.weekdayAnalysisTitle), findsWidgets);
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });

  // Video `wochen-trend` (Premium): Berichte -> Insights (Seitenanfang) ->
  // zeigt die echte „Wochen-Trend“-Karte (+01:02 h vs. 4-Wochen-Durchschnitt).
  testWidgets('insights_wochen_trend',
      timeout: const Timeout(Duration(minutes: 30)), (t) async {
    const length = 320;

    final rec =
        _Recorder(t, 'insights_wochen_trend', startsAt: shortsAfterLunch);
    rec.app = await openAppScreen(t, const ScreenMotif(tab: 4), _locale,
        clock: rec.clock);
    final l10n = l10nOf(t);

    final regions = <String, Rect>{};
    final marks = <String, int>{};

    Future<void> frame() async {
      await rec.record(1);
      expect(find.byType(SnackBar), findsNothing,
          reason: 'Bild ${rec.frames - 1}');
      expect(t.takeException(), isNull, reason: 'Bild ${rec.frames - 1}');
    }

    await frame();
    final titleFinder = find.text(l10n.trendWeekTitle).first;
    final trendCard =
        find.ancestor(of: titleFinder, matching: find.byType(Card)).first;
    final cardRect = t.getRect(trendCard);
    regions['wochen_trend_karte'] = cardRect;
    if (_trace) {
      debugPrint(
          'insights_wochen_trend: card y ${(cardRect.top * screenDpr).round()}..'
          '${(cardRect.bottom * screenDpr).round()} px: ${_read(t, trendCard)}');
    }

    while (rec.frames < length) {
      await frame();
    }
    await rec.finish(marks: marks, regions: regions);
    await rec.app.close();
  });
}

class _OpenWithYesterday extends OpenEntryViewModel {
  _OpenWithYesterday(this._entry);
  final WorkEntryEntity _entry;

  @override
  OpenEntryState build() => OpenEntryState(entries: [_entry], canResume: true);

  @override
  Duration targetFor(WorkEntryEntity entry) => const Duration(hours: 8);
}

class _LiveTheme extends ThemeViewModel {
  @override
  ThemeMode build() => ThemeMode.light;

  @override
  Future<void> setTheme(ThemeMode newMode) async {
    state = newMode;
  }
}

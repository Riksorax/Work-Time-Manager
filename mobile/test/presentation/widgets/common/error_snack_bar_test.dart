import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/theme/app_theme.dart';
import 'package:flutter_work_time/presentation/widgets/common/error_snack_bar.dart';

// #591: Fehler-Snackbars nutzen colorScheme.error/onError statt Colors.red.
// Vorher erbte der Text im dunklen Design die dunkle Snackbar-Textfarbe
// (onInverseSurface) auf Rot und war schwer lesbar.

/// Kontrastverhältnis nach WCAG 2.x.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Argumenttext jedes `SnackBar(...)`-Aufrufs in [source] (Klammern gezählt).
Iterable<String> snackBarCalls(String source) sync* {
  final start = RegExp(r'\bSnackBar\(');
  for (final m in start.allMatches(source)) {
    var depth = 1;
    var i = m.end;
    while (i < source.length && depth > 0) {
      final c = source[i];
      if (c == '(') depth++;
      if (c == ')') depth--;
      i++;
    }
    yield source.substring(m.start, i);
  }
}

void main() {
  test('keine Snackbar in lib/ mit fest kodiertem Rot', () {
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      for (final call in snackBarCalls(f.readAsStringSync())) {
        if (call.contains('Colors.red')) hits.add(f.path);
      }
    }
    expect(hits, isEmpty,
        reason: 'Fehler-Snackbars über errorSnackBar (#591) anlegen');
  });

  for (final (name, theme) in [
    ('hell', AppTheme.lightTheme),
    ('dunkel', AppTheme.darkTheme),
  ]) {
    group('Design $name', () {
      final scheme = theme.colorScheme;

      test('colorScheme.onError auf colorScheme.error mindestens 4,5:1', () {
        expect(contrastRatio(scheme.onError, scheme.error),
            greaterThanOrEqualTo(4.5));
      });

      testWidgets('Hintergrund error, Text onError', (tester) async {
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => ScaffoldMessenger.of(context)
                    .showSnackBar(errorSnackBar(context, 'Fehler')),
                child: const Text('zeigen'),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('zeigen'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 750));

        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.backgroundColor, scheme.error);
        expect(snackBar.duration, const Duration(milliseconds: 4000),
            reason: 'Standarddauer der SnackBar');

        // Tatsächlich gezeichnete Textfarbe (nicht nur der übergebene Stil).
        final text = tester.renderObject<RenderParagraph>(find.text('Fehler'));
        expect(text.text.style?.color, scheme.onError);
        expect(
            contrastRatio(text.text.style!.color!, snackBar.backgroundColor!),
            greaterThanOrEqualTo(4.5));
      });

      testWidgets('eigene Dauer wird übernommen', (tester) async {
        late SnackBar snackBar;
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: Builder(builder: (context) {
            snackBar = errorSnackBar(context, 'Fehler',
                duration: const Duration(seconds: 3));
            return const SizedBox();
          }),
        ));
        expect(snackBar.duration, const Duration(seconds: 3));
      });
    });
  }
}

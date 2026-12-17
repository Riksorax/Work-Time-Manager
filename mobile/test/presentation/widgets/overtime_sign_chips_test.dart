import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_work_time/core/providers/providers.dart';
import 'package:flutter_work_time/l10n/app_localizations.dart';
import 'package:flutter_work_time/presentation/widgets/add_adjustment_modal.dart';
import 'package:flutter_work_time/presentation/widgets/overtime_correction_dialog.dart';

import '../../support/fake_repositories.dart';
import '../../support/offline_fixture.dart';

// Vorzeichen-Chips im Korrektur-Dialog (#536, M4) und im alten Dialog: beide
// Beschriftungen bei 360 dp und Textskalierung 1.3 vollständig, ohne
// Überlauf und ohne Kürzung.

void main() {
  setUpAll(loadMaterialFonts);

  for (final (name, dialog) in [
    ('Korrektur-Dialog', const OvertimeCorrectionDialog() as Widget),
    ('alter Dialog', const AddAdjustmentModal() as Widget),
  ]) {
    for (final (locale, plus, minus) in [
      ('de', 'Überstunden (+)', 'Minusstunden (-)'),
      ('en', 'Overtime (+)', 'Deficit hours (-)'),
    ]) {
      testWidgets('$name, $locale: Chips bei 360 dp und 1.3 vollständig',
          (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(ProviderScope(
          overrides: [
            overtimeRepositoryProvider
                .overrideWithValue(FakeOvertimeRepository()),
          ],
          child: MaterialApp(
            locale: Locale(locale),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(body: Center(child: dialog)),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (final label in [plus, minus]) {
          final finder = find.text(label);
          expect(finder, findsOneWidget, reason: label);
          final para = tester.renderObject<RenderParagraph>(finder);
          expect(para.didExceedMaxLines, isFalse, reason: label);
          // Die ganze Beschriftung passt in die gemessene Breite (nicht
          // abgeschnitten, nicht ausgeblendet).
          final full = TextPainter(
            text: TextSpan(text: label, style: para.text.style),
            textDirection: TextDirection.ltr,
            textScaler: para.textScaler,
          )..layout();
          expect(para.size.width, greaterThanOrEqualTo(full.width - 0.5),
              reason: label);
          expect(para.size.height, lessThanOrEqualTo(full.height + 0.5),
              reason: '$label einzeilig');
        }
      });
    }
  }
}

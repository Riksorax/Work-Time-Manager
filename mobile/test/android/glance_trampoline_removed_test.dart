import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Regressionsschutz für #605: Jetpack Glance kommt nur transitiv über
/// `home_widget` in die App. Seine Trampolin-Activities stürzen ab, wenn sie
/// ohne Ziel-Intent gestartet werden, und werden deshalb aus dem Manifest
/// entfernt. Das ist nur zulässig, solange der native Widget-Code kein Glance
/// nutzt.
///
/// Prüft nur die Quelltexte; ob das zusammengeführte Manifest die Activities
/// wirklich nicht mehr enthält, zeigt der Build
/// (`./gradlew :app:processReleaseManifest`).
void main() {
  const manifestPath = 'android/app/src/main/AndroidManifest.xml';
  const kotlinDir = 'android/app/src/main/kotlin';
  const trampolines = [
    'androidx.glance.appwidget.action.ActionTrampolineActivity',
    'androidx.glance.appwidget.action.InvisibleActionTrampolineActivity',
  ];

  test('Glance-Trampolin-Activities sind per tools:node="remove" entfernt', () {
    final manifest = File(manifestPath).readAsStringSync();
    for (final name in trampolines) {
      final pattern = RegExp(
        '<activity\\s+android:name="${RegExp.escape(name)}"'
        '\\s+tools:node="remove"\\s*/>',
      );
      expect(
        pattern.hasMatch(manifest),
        isTrue,
        reason: '$name muss mit tools:node="remove" im Manifest stehen',
      );
    }
  });

  test('der native Widget-Code nutzt kein Glance', () {
    final files = Directory(kotlinDir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.kt'));
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(
        file.readAsStringSync().contains('androidx.glance'),
        isFalse,
        reason: '${file.path} nutzt Glance; dann die Trampolin-Activities im '
            'Manifest wieder zulassen (#605)',
      );
    }
  });
}

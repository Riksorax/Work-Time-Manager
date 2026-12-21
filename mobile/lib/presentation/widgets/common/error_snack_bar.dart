import 'package:flutter/material.dart';

/// Einheitliche Fehler-Snackbar (#591): Hintergrund `colorScheme.error`,
/// Text `colorScheme.onError`.
///
/// Vorher setzten die Stellen `backgroundColor: Colors.red` und behielten
/// die Standard-Textfarbe der Snackbar (`onInverseSurface`); im dunklen
/// Design ist die dunkel, also dunkler Text auf Rot. Mit den Farben aus dem
/// Theme liegt der Kontrast hell und dunkel über 4,5:1.
SnackBar errorSnackBar(
  BuildContext context,
  String message, {
  Duration duration = const Duration(milliseconds: 4000),
}) {
  final scheme = Theme.of(context).colorScheme;
  return SnackBar(
    content: Text(message, style: TextStyle(color: scheme.onError)),
    backgroundColor: scheme.error,
    duration: duration,
  );
}

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

/// Datum und Uhrzeit eines gemerkten Stands für die Offline-Hinweise (#580),
/// kurz und im Format der Sprache (de `14.12.2026 08:05`, en
/// `12/14/2026 8:05 AM`). Immer mit Jahr, damit ein alter Stand nicht wie ein
/// aktueller aussieht.
String formatOfflineStand(BuildContext context, DateTime at) {
  final locale = Localizations.localeOf(context).toString();
  return DateFormat.yMd(locale).add_jm().format(at.toLocal());
}

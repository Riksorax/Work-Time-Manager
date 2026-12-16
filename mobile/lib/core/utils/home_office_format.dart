import 'package:intl/intl.dart';

/// Formatiert den Home-Office-Anteil (#282) mit einer Nachkommastelle und
/// Prozentzeichen ("33,3 %" in de, "33.3%" in en); `null` ergibt "-".
/// Die Werte selbst kommen vom Backend (#537).
String formatHomeOfficeRatio(double? ratio, String locale) {
  if (ratio == null) return '-';
  return NumberFormat.decimalPercentPattern(locale: locale, decimalDigits: 1)
      .format(ratio);
}

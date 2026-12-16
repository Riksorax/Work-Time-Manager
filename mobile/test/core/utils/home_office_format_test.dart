import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/core/utils/home_office_format.dart';
import 'package:intl/date_symbol_data_local.dart';

/// Anzeige des Home-Office-Anteils (#282) in den PDF-Exporten.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('de', null);
    await initializeDateFormatting('en', null);
  });

  group('formatHomeOfficeRatio', () {
    String norm(String s) => s.replaceAll('\u00a0', ' ');

    test('null -> Strich', () {
      expect(formatHomeOfficeRatio(null, 'de'), '-');
      expect(formatHomeOfficeRatio(null, 'en'), '-');
    });

    test('de: Dezimalkomma und Prozentzeichen', () {
      expect(norm(formatHomeOfficeRatio(1 / 3, 'de')), '33,3 %');
      expect(norm(formatHomeOfficeRatio(0, 'de')), '0,0 %');
      expect(norm(formatHomeOfficeRatio(1, 'de')), '100,0 %');
    });

    test('en: Dezimalpunkt', () {
      expect(norm(formatHomeOfficeRatio(1 / 3, 'en')), '33.3%');
      expect(norm(formatHomeOfficeRatio(1, 'en')), '100.0%');
    });
  });
}

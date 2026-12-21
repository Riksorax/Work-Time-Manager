import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/providers.dart' as core_providers;
import '../../core/utils/logger.dart';

/// Vor einem Berichts-Aufruf: Future, die endet, wenn gerade geänderte
/// Einstellungen beim Server liegen (#597, `SettingsRepository.whenSynced`,
/// höchstens 5 s). `null`, wenn nichts aussteht; dann ohne Pause laden
/// (kein zusätzlicher asynchroner Schritt). Wirft nie: ist das Repository
/// nicht baubar, wird ohne Warten geladen.
Future<void>? settingsSyncWait(Ref ref) {
  try {
    return ref.read(core_providers.settingsRepositoryProvider).whenSynced();
  } catch (e) {
    logger.i('[Settings] Warten auf gespeicherte Einstellungen übersprungen: '
        '${e.runtimeType}');
    return null;
  }
}

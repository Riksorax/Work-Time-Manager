import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Warteschlange der noch nicht beim Server gespeicherten Einstellungs-
/// Änderungen (#597), je Nutzer und Arbeitszeit-Profil.
///
/// - **Persistiert** in den SharedPreferences unter
///   `pending_settings_<uid>[_<profil>]` als JSON-Map Feld → Wert (je Feld nur
///   der letzte Wert). Eine Änderung überlebt so einen Neustart und wird dann
///   nachgeholt. Der Präfix steht in
///   `LocalUserDataRepositoryImpl.userScopedKeyPrefixes` (#581).
/// - **Serialisiert** das Senden je Schlüssel ([run]): ein Lauf zur Zeit;
///   kommt während eines Laufs etwas hinzu, schließt der laufende es mit ein.
///   Der Zustand dafür liegt hier (nicht im Repository), weil
///   `settingsRepositoryProvider` bei Profil- und Nutzerwechseln neue
///   Repository-Instanzen baut.
///
/// Die Instanz kommt aus `settingsSyncQueueProvider` (keepAlive), damit alle
/// Repositories eines Prozesses dieselbe nutzen.
class SettingsSyncQueue {
  SettingsSyncQueue(this._prefs, {this.onSynced, this.onServerStateApplied});

  final SharedPreferences _prefs;

  /// Nach jedem Senden, das der Server übernommen hat (Ereignis
  /// „Einstellungen gespeichert“, `settingsRevisionProvider`).
  final void Function()? onSynced;

  /// Nachdem lokale Werte durch den Serverstand ersetzt wurden, weil der
  /// Server eine Änderung abgelehnt hat (die Einstellungen-Ansicht lädt neu).
  final void Function()? onServerStateApplied;

  static const keyPrefix = 'pending_settings_';

  /// Schlüssel für Nutzer [userId] und Profil [profileId] (`null`/`default`
  /// = Standard-Profil ohne Suffix, Schema wie die übrigen Einstellungen).
  static String keyFor(String userId, String? profileId) {
    final suffix =
        (profileId == null || profileId == 'default') ? '' : '_$profileId';
    return '$keyPrefix$userId$suffix';
  }

  final Map<String, Future<void>> _running = {};

  /// Laufende Nummer jeder Änderung je Schlüssel und Feld (nur im Speicher):
  /// erkennt Änderungen, die während eines Server-Abrufs entstanden und schon
  /// gesendet sind (siehe [changedSince]).
  int _seq = 0;
  final Map<String, Map<String, int>> _touched = {};

  /// Aktueller Stand des Änderungszählers.
  int get sequence => _seq;

  /// Ob [field] unter [key] nach dem Zählerstand [since] geändert wurde.
  bool changedSince(String key, String field, int since) =>
      (_touched[key]?[field] ?? -1) > since;

  /// Ausstehende Felder unter [key]; unlesbarer Inhalt gilt als leer.
  Map<String, Object?> pending(String key) {
    try {
      final raw = _prefs.getString(key);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return Map.of(decoded);
    } catch (_) {
      // Fremdtyp oder kaputtes JSON: nichts nachzuholen.
    }
    return {};
  }

  /// Trägt [fields] ein (je Feld gewinnt der neue Wert).
  Future<void> add(String key, Map<String, Object?> fields) async {
    final seq = ++_seq;
    final touched = _touched.putIfAbsent(key, () => {});
    for (final f in fields.keys) {
      touched[f] = seq;
    }
    await _write(key, {...pending(key), ...fields});
  }

  /// Entfernt die Felder aus [sent], deren Wert sich seit dem Senden nicht
  /// geändert hat. Eine inzwischen neuere Änderung bleibt stehen und wird im
  /// nächsten Lauf gesendet.
  Future<void> removeIfUnchanged(String key, Map<String, Object?> sent) async {
    final current = pending(key);
    var changed = false;
    for (final entry in sent.entries) {
      if (current.containsKey(entry.key) &&
          jsonEncode(current[entry.key]) == jsonEncode(entry.value)) {
        current.remove(entry.key);
        changed = true;
      }
    }
    if (changed) await _write(key, current);
  }

  Future<void> _write(String key, Map<String, Object?> fields) async {
    if (fields.isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, jsonEncode(fields));
    }
  }

  /// Ob für [key] gerade gesendet wird.
  bool isRunning(String key) => _running.containsKey(key);

  /// Führt [once] serialisiert je [key] aus: läuft schon ein Lauf, liefert
  /// [run] dessen Future. [once] liefert `true`, wenn weitergemacht werden
  /// kann (z. B. gespeichert); dann folgt ein weiterer Durchgang, solange
  /// noch etwas aussteht. `false` (z. B. ohne Netz) beendet den Lauf, die
  /// Einträge bleiben für später stehen. [once] darf nicht werfen.
  Future<void> run(String key, Future<bool> Function() once) {
    final running = _running[key];
    if (running != null) return running;
    if (pending(key).isEmpty) return Future.value();
    final future = () async {
      // Erst nach dem Eintragen in [_running] loslegen (eine Mikrotask
      // später), damit `finally` sicher nach der Zuweisung läuft.
      await Future<void>.value();
      try {
        while (pending(key).isNotEmpty) {
          if (!await once()) break;
        }
      } finally {
        _running.remove(key);
      }
    }();
    _running[key] = future;
    return future;
  }
}

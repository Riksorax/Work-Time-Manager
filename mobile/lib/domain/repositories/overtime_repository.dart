import '../entities/overtime_balance.dart';
import '../entities/overtime_correction_result.dart';
import '../entities/overtime_freshness.dart';

/// Das Repository für die Verwaltung des Überstundensaldos.
/// Es entkoppelt die Anwendungslogik von der konkreten Datenspeicherung.
abstract class OvertimeRepository {
  /// Herkunft des zuletzt gelieferten Saldos (#573): angemeldet ohne Netz
  /// [OvertimeFreshness.cached] (zuletzt bekannter Stand) bzw.
  /// [OvertimeFreshness.unknown] (kein gemerkter Stand). Lokale
  /// Implementierungen sind immer [OvertimeFreshness.current].
  OvertimeFreshness get overtimeFreshness => OvertimeFreshness.current;

  /// Ruft den aktuellen Überstundensaldo ab (synchron, aus Cache).
  Duration getOvertime();

  /// Speichert den neuen Überstundensaldo.
  ///
  /// Mit [keepLastUpdated] `true` bleibt das Datum der letzten Aktualisierung
  /// unverändert, auch wenn das Backend es beim Speichern sonst auf "jetzt"
  /// setzt (nachträgliches Beenden eines Vortags, #385/#406). Lokale
  /// Implementierungen schreiben das Datum in dieser Methode ohnehin nie.
  Future<void> saveOvertime(Duration overtime, {bool keepLastUpdated = false});

  /// Ruft das Datum der letzten Überstunden-Aktualisierung ab (synchron, aus Cache).
  DateTime? getLastUpdateDate();

  /// Speichert das Datum der letzten Überstunden-Aktualisierung.
  Future<void> saveLastUpdateDate(DateTime date);

  /// Stellt sicher, dass der Überstundensaldo aus dem Backend geladen ist,
  /// und gibt ihn zurück. Remote-Implementierungen überschreiben diese Methode
  /// mit einem echten async-Abruf; lokale Implementierungen delegieren auf [getOvertime].
  Future<Duration> ensureOvertimeLoaded() async => getOvertime();

  /// Stellt sicher, dass das letzte Update-Datum aus dem Backend geladen ist.
  /// Entspricht [ensureOvertimeLoaded] für das Update-Datum.
  Future<DateTime?> ensureLastUpdateLoaded() async => getLastUpdateDate();

  /// Saldo mit Modus zum lokalen Kalendertag [date] (#536, Plan 1.3/2.3).
  ///
  /// Angemeldet `GET /api/overtime/balance` (stellt ein berechtigtes Profil
  /// im Backend um; wartet deshalb auf eine laufende Datenübernahme nach der
  /// Anmeldung, R6). Kennt die API den Endpunkt nicht (404/405), gilt der
  /// alte Weg als Modus `legacy`. Ohne Netz der zuletzt bekannte Stand
  /// ([overtimeFreshness] `cached`), sonst wird der Fehler weitergereicht.
  /// Gast: vor dem Umstellungstag `legacy` aus dem lokalen Saldo, ab dann
  /// der lokale Ledger (Plan 2.6, F10).
  Future<OvertimeBalance> loadBalance(DateTime date);

  /// Zuletzt bekannter Saldo-Modus ohne Abruf; `null` = noch unbekannt. Ein
  /// umgestelltes Profil bleibt umgestellt (Plan 1.2).
  OvertimeMode? get knownMode;

  /// Korrekturbuchungen des Saldos (#536, M4), absteigend nach Tag, dann
  /// Anlagezeit. Nur im Modus ledger; sonst [OvertimeCorrectionException]
  /// `ledger_inactive`. Angemeldet `GET /api/overtime/corrections`, Gast aus
  /// dem lokalen Ledger.
  Future<List<OvertimeCorrection>> loadCorrections();

  /// „Saldo anpassen“ im Modus ledger (#536, F8): bucht die Differenz zum
  /// Zielwert [target] am lokalen Kalendertag [date] (heute) mit optionaler
  /// [note]. Angemeldet rechnet das Backend die Differenz
  /// (`POST /api/overtime/corrections` mit `targetBalanceMs`), der Gast mit
  /// derselben Regel lokal. Fachliche Fehler als
  /// [OvertimeCorrectionException] mit `code`/`field`.
  Future<OvertimeCorrectionResult> adjustBalanceTo(
      DateTime date, Duration target,
      {String? note});

  /// Löscht die Korrektur [id] (#536, M4). Unbekannt:
  /// [OvertimeCorrectionException] `not_found`.
  Future<void> deleteCorrection(String id);
}

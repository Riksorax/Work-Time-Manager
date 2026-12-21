/// Lokal gespeicherte Daten eines angemeldeten Nutzers (#581).
///
/// Bündelt das Aufräumen nach dem Löschen des Kontos an einer Stelle: alle
/// nutzer- und profilbezogenen Werte des Geräts (Einstellungen je Profil,
/// gemerkter Saldo, Arbeitsort-Verlauf, gemerktes Profil). Gast-Daten und
/// geräteweite Einstellungen bleiben unberührt.
abstract class LocalUserDataRepository {
  /// Entfernt alle lokalen Werte des Nutzers [userId] (alle Profile).
  Future<void> removeUserData(String userId);

  /// Entfernt nur den Offline-Speicher der Arbeitseinträge des Nutzers
  /// [userId] (alle Profile), beim Abmelden (#580, Frage F6). Der gemerkte
  /// Saldo und alle übrigen Werte bleiben.
  Future<void> removeOfflineWorkEntries(String userId);
}

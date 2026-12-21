import 'dart:async';

/// Sperre für den Saldo-Abruf nach einer Anmeldung (#536, Plan R6).
///
/// `GET /api/overtime/balance` stellt ein berechtigtes Profil im Backend um;
/// der Startwert ist dann der gespeicherte alte Saldo. Überträgt
/// `DataSyncService` danach noch den Gast-Saldo per altem `PUT`, wendet das
/// Backend ihn nicht mehr an. Deshalb hält die Anmeldung (und der manuelle
/// Abgleich) den Abruf an, bis die Übernahme fertig ist: [hold] liefert eine
/// Freigabe, `FirebaseOvertimeRepositoryImpl.loadBalance` wartet über
/// [whenOpen]. Eine Instanz je Prozess (`overtimeBalanceGateProvider`).
class OvertimeBalanceGate {
  int _holds = 0;
  Completer<void>? _open;

  /// Ob gerade eine Sperre gehalten wird.
  bool get isHeld => _holds > 0;

  /// Sperrt den Abruf, bis die zurückgegebene Freigabe aufgerufen wird.
  /// Mehrfach aufrufbar; jede Freigabe wirkt einmal.
  void Function() hold() {
    if (_holds == 0) _open = Completer<void>();
    _holds++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      _holds--;
      if (_holds == 0) {
        final open = _open;
        _open = null;
        if (open != null && !open.isCompleted) open.complete();
      }
    };
  }

  /// Wartet, bis keine Sperre mehr gehalten wird (sofort, wenn keine da ist).
  Future<void> whenOpen() async {
    while (_holds > 0) {
      final open = _open;
      if (open == null) return;
      await open.future;
    }
  }
}

import 'dart:async';

import 'package:http/http.dart' as http;

import '../utils/network_error.dart';

/// Gemeinsamer Erreichbarkeits-Hinweis für die Backend-API (#580, Plan 4.4;
/// auch #597).
///
/// Merkt sich, ob der letzte API-Aufruf an einem vorübergehenden
/// Netzwerkfehler ([isTransientNetworkError]) gescheitert ist. Der erste
/// Aufruf, auf den danach wieder eine HTTP-Antwort kommt (egal mit welchem
/// Status: der Server ist erreichbar), meldet [restored]. Darauf laden
/// Dashboard und Berichte im Offline-Zustand neu und die Einstellungen senden
/// ihre Warteschlange. Keine neue Abhängigkeit: `connectivity_plus` wüsste
/// nur „Netz da“, nicht „API erreichbar“.
class ApiReachability {
  final _restored = StreamController<void>.broadcast();
  bool _unreachable = false;

  /// Ob der letzte Aufruf an einem Netzwerkfehler scheiterte.
  bool get isUnreachable => _unreachable;

  /// Ereignis „API wieder erreichbar“ (asynchron zugestellt).
  Stream<void> get restored => _restored.stream;

  /// Eine HTTP-Antwort kam an.
  void reportResponse() {
    if (!_unreachable) return;
    _unreachable = false;
    if (!_restored.isClosed) _restored.add(null);
  }

  /// Ein Aufruf scheiterte; zählt nur bei einem Netzwerkfehler.
  void reportError(Object error) {
    if (isTransientNetworkError(error)) _unreachable = true;
  }

  void dispose() => _restored.close();
}

/// HTTP-Client, der jede Antwort bzw. jeden Fehler an [ApiReachability]
/// meldet und sonst nur durchreicht.
class ReachabilityClient extends http.BaseClient {
  ReachabilityClient(this._inner, this._reachability);

  final http.Client _inner;
  final ApiReachability _reachability;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final http.StreamedResponse response;
    try {
      response = await _inner.send(request);
    } catch (e) {
      _reachability.reportError(e);
      rethrow;
    }
    _reachability.reportResponse();
    return response;
  }

  @override
  void close() => _inner.close();
}

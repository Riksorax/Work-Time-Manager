import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/providers.dart';
import '../../../core/providers/today_provider.dart';

/// Wartezeit vor dem [attempt]-ten automatischen Neuladen im Offline-Zustand
/// (#580, Plan 4.4): 15 s, 30 s, 60 s, … höchstens 5 min.
Duration offlineReloadDelay(int attempt) {
  const first = Duration(seconds: 15);
  const max = Duration(minutes: 5);
  final factor = 1 << (attempt < 0 ? 0 : (attempt > 10 ? 10 : attempt));
  final delay = first * factor;
  return delay > max ? max : delay;
}

/// Lädt eine Seite im Offline-Zustand von selbst neu (#580, Plan 4.4), ohne
/// neue Abhängigkeit. Auslöser, solange [offline] gilt und nicht gerade
/// geladen wird ([loading]):
///
/// - Rückkehr in die App (`AppLifecycleState.resumed`),
/// - das Erreichbarkeits-Signal der API (`apiReachabilityProvider`: erster
///   erfolgreicher Aufruf nach einem Netzwerkfehler, z. B. aus einer anderen
///   Ansicht),
/// - ein Backoff-Timer ([offlineReloadDelay]), nur solange das Widget im Baum
///   ist (die Seite also sichtbar) und die App im Vordergrund,
/// - mit [reloadOnDayChange] der Tageswechsel (`todayProvider`); das
///   Dashboard lädt dabei schon selbst neu.
///
/// Endet der Offline-Zustand, beginnt der Backoff beim nächsten Mal wieder
/// bei 15 s.
class OfflineAutoReload extends ConsumerStatefulWidget {
  const OfflineAutoReload({
    super.key,
    required this.offline,
    required this.loading,
    required this.onReload,
    this.reloadOnDayChange = false,
    required this.child,
  });

  final bool offline;
  final bool loading;
  final Future<void> Function() onReload;
  final bool reloadOnDayChange;
  final Widget child;

  @override
  ConsumerState<OfflineAutoReload> createState() => _OfflineAutoReloadState();
}

class _OfflineAutoReloadState extends ConsumerState<OfflineAutoReload>
    with WidgetsBindingObserver {
  Timer? _timer;
  int _attempt = 0;
  bool _foreground = true;
  StreamSubscription<void>? _restored;

  bool get _canReload => widget.offline && !widget.loading;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restored =
        ref.read(apiReachabilityProvider).restored.listen((_) => _reload());
    _schedule();
  }

  @override
  void didUpdateWidget(OfflineAutoReload oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.offline) {
      _attempt = 0;
      _cancel();
    } else if (widget.loading) {
      _cancel();
    } else {
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _reload();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _cancel();
    }
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void _schedule() {
    if (!_canReload || !_foreground || _timer != null) return;
    _timer = Timer(offlineReloadDelay(_attempt), () {
      _timer = null;
      _attempt++;
      _reload();
    });
  }

  void _reload() {
    if (!mounted || !_canReload) return;
    _cancel();
    // Danach den nächsten Versuch planen (gilt noch offline). Nicht allein
    // auf `didUpdateWidget` verlassen: ändert sich der Zustand nicht sichtbar,
    // baut die Seite nicht neu.
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      // Die ViewModels fangen ihre Ladefehler selbst ab.
      await widget.onReload();
    } finally {
      if (mounted) _schedule();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _restored?.cancel();
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.reloadOnDayChange) {
      ref.listen<DateTime>(todayProvider, (previous, next) {
        if (previous != null && previous != next) _reload();
      });
    }
    return widget.child;
  }
}

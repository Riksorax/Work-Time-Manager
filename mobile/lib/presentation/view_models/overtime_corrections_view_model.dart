import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/clock_provider.dart';
import '../../core/providers/providers.dart' as core_providers;
import '../../core/utils/api_errors.dart';
import '../../core/utils/logger.dart';
import '../../domain/entities/overtime_correction_result.dart';
import 'dashboard_view_model.dart';
import 'settings_view_model.dart';

/// Korrekturbuchungen des Gleitzeit-Saldos im Modus ledger (#536, M4, F8):
/// Liste für die Einstellungen, „Saldo anpassen“ als Zielwert und Löschen.
///
/// Läuft über das [OvertimeRepository] des Hybrid-Layers (angemeldet die
/// API, Gast der lokale Ledger). Nach einer Buchung übernehmen Einstellungen
/// und Dashboard den Saldo der Antwort, nach dem Löschen laden beide neu.
/// Fachliche Fehler kommen als [OvertimeCorrectionException] beim Aufrufer
/// an (Anzeige im Dialog bzw. als Snackbar); `ledger_inactive` lädt vorher
/// den Saldo der Einstellungen neu (Modus hat sich geändert, ab dann gilt
/// wieder der alte Dialog).
class OvertimeCorrectionsViewModel
    extends Notifier<AsyncValue<List<OvertimeCorrection>>> {
  @override
  AsyncValue<List<OvertimeCorrection>> build() {
    // Profil- oder Kontowechsel baut das Repository neu und damit die Liste.
    ref.watch(core_providers.overtimeRepositoryProvider);
    Future.microtask(load);
    return const AsyncValue.loading();
  }

  /// Lädt die Liste. Ein Fehler beim Neuladen lässt eine schon angezeigte
  /// Liste stehen; ohne Liste zeigt die Oberfläche den Fehler.
  Future<void> load() async {
    final repo = ref.read(core_providers.overtimeRepositoryProvider);
    try {
      final list = await repo.loadCorrections();
      if (!ref.mounted) return;
      state = AsyncValue.data(list);
    } catch (e, st) {
      if (!ref.mounted) return;
      if (isExpectedLoadFailure(e) || e is OvertimeCorrectionException) {
        logger.i('[OvertimeCorrections] Liste nicht geladen (${_label(e)})');
      } else {
        logger.e('[OvertimeCorrections] Liste nicht geladen (${_label(e)})',
            stackTrace: st);
      }
      if (state.hasValue) return;
      state = AsyncValue.error(e, st);
    }
  }

  /// „Saldo anpassen“: bucht die Differenz zum Zielwert [target] mit dem
  /// heutigen lokalen Kalendertag (F8, kein Datumsfeld). Der Client rechnet
  /// die Differenz nicht selbst (angemeldet das Backend, Gast der lokale
  /// Ledger).
  Future<OvertimeCorrectionResult> adjustTo(Duration target,
      {String? note}) async {
    final repo = ref.read(core_providers.overtimeRepositoryProvider);
    final now = ref.read(clockProvider)();
    final OvertimeCorrectionResult result;
    try {
      result = await repo.adjustBalanceTo(
          DateTime(now.year, now.month, now.day), target,
          note: note);
    } on OvertimeCorrectionException catch (e) {
      if (e.code == OvertimeCorrectionException.ledgerInactive) {
        await _modeChanged();
      }
      rethrow;
    }
    if (!ref.mounted) return result;
    ref
        .read(dashboardViewModelProvider.notifier)
        .applyLedgerBalance(result.balance);
    await ref
        .read(settingsViewModelProvider.notifier)
        .applyLedgerBalance(result.balance);
    if (!result.unchanged && ref.mounted) await load();
    return result;
  }

  /// Löscht die Korrektur [id]; danach laden Liste, Einstellungen und
  /// Dashboard den Saldo neu. `not_found` (schon gelöscht, z. B. auf einem
  /// anderen Gerät) lädt die Liste neu und wird weitergereicht.
  Future<void> delete(String id) async {
    final repo = ref.read(core_providers.overtimeRepositoryProvider);
    try {
      await repo.deleteCorrection(id);
    } on OvertimeCorrectionException catch (e) {
      if (e.code == OvertimeCorrectionException.ledgerInactive) {
        await _modeChanged();
      } else if (e.code == OvertimeCorrectionException.notFound) {
        await load();
      }
      rethrow;
    }
    if (!ref.mounted) return;
    await Future.wait([
      load(),
      ref.read(settingsViewModelProvider.notifier).reloadOvertimeBalance(),
      ref.read(dashboardViewModelProvider.notifier).reloadLedgerBalance(),
    ]);
  }

  Future<void> _modeChanged() async {
    if (!ref.mounted) return;
    logger.i('[OvertimeCorrections] ledger_inactive, Saldo wird neu geladen');
    await ref.read(settingsViewModelProvider.notifier).reloadOvertimeBalance();
  }

  static String _label(Object e) =>
      e is OvertimeCorrectionException ? e.toString() : errorLabel(e);
}

/// `autoDispose`: die Liste lädt bei jedem Öffnen der Einstellungen neu
/// (Buchungen anderer Geräte).
final overtimeCorrectionsViewModelProvider = NotifierProvider.autoDispose<
    OvertimeCorrectionsViewModel,
    AsyncValue<List<OvertimeCorrection>>>(OvertimeCorrectionsViewModel.new);

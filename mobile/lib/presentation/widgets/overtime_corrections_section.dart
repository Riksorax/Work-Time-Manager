import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/utils/network_error.dart';
import '../../domain/entities/overtime_correction_result.dart';
import '../../l10n/app_localizations.dart';
import '../utils/duration_hm.dart';
import '../utils/user_error_message.dart';
import '../view_models/overtime_corrections_view_model.dart';
import 'common/error_snack_bar.dart';
import 'common/load_failure_notice.dart';

/// Liste der Korrekturbuchungen in den Einstellungen (#536, M4, F8), nur im
/// Modus ledger: Datum, Betrag (`+HH:MM`/`-HH:MM`) und Notiz, Löschen mit
/// Bestätigung, leerer Zustand mit kurzem Text. Den Verlauf (Monatsenden)
/// zeigt sie bewusst nicht.
class OvertimeCorrectionsSection extends ConsumerWidget {
  const OvertimeCorrectionsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final value = ref.watch(overtimeCorrectionsViewModelProvider);

    final Widget body = value.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(12),
        child: Center(
          child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      ),
      error: (e, _) {
        // Modus hat sich geändert: die Einstellungen laden den Saldo neu und
        // blenden die Liste aus.
        if (e is OvertimeCorrectionException &&
            e.code == OvertimeCorrectionException.ledgerInactive) {
          return const SizedBox.shrink();
        }
        return LoadFailureNotice(
          compact: true,
          offline: isTransientNetworkError(e),
          message: l10n.correctionsLoadFailed,
          onRetry: () =>
              ref.read(overtimeCorrectionsViewModelProvider.notifier).load(),
        );
      },
      data: (list) {
        if (list.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              l10n.correctionsEmpty,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          );
        }
        return Column(
          children: [
            for (final c in list) _CorrectionTile(correction: c),
          ],
        );
      },
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.correctionsTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          body,
        ],
      ),
    );
  }
}

String _formatDay(BuildContext context, DateTime day) =>
    DateFormat.yMd(Localizations.localeOf(context).toString()).format(day);

class _CorrectionTile extends ConsumerWidget {
  const _CorrectionTile({required this.correction});

  final OvertimeCorrection correction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final amount = formatSignedDurationHm(correction.amount);
    final day = _formatDay(context, correction.date);
    final note = correction.note;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        amount,
        style: theme.textTheme.titleMedium?.copyWith(
          // Wie die Gleitzeit-Bilanz darüber: Vorzeichen zusätzlich als Text.
          color: correction.amount.isNegative
              ? theme.colorScheme.error
              : theme.colorScheme.primary,
        ),
      ),
      subtitle: Text(note == null ? day : '$day · $note'),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: l10n.correctionDeleteTooltip,
        onPressed: () => _confirmDelete(context, ref, amount, day),
      ),
    );
  }

  Future<void> _confirmDelete(
      BuildContext context, WidgetRef ref, String amount, String day) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(overtimeCorrectionsViewModelProvider.notifier);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.correctionDeleteTitle),
        content: Text(l10n.correctionDeleteMessage(amount, day)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.deleteAction),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    void showError(String message) =>
        messenger.showSnackBar(errorSnackBar(messenger.context, message));

    try {
      await notifier.delete(correction.id);
      messenger.showSnackBar(SnackBar(content: Text(l10n.correctionDeleted)));
    } on OvertimeCorrectionException catch (e, st) {
      switch (e.code) {
        case OvertimeCorrectionException.notFound:
          showError(l10n.correctionErrorNotFound);
        case OvertimeCorrectionException.ledgerInactive:
          showError(l10n.correctionErrorLedgerInactive);
        default:
          logUserFacingError(
              '[OvertimeCorrection] Löschen fehlgeschlagen ($e)', e, st);
          showError(l10n.correctionDeleteFailed);
      }
    } catch (e, st) {
      logUserFacingError('[OvertimeCorrection] Löschen fehlgeschlagen', e, st);
      showError(
          userErrorMessage(l10n, e, general: l10n.correctionDeleteFailed));
    }
  }
}

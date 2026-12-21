import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/overtime_correction_result.dart';
import '../../l10n/app_localizations.dart';
import '../utils/user_error_message.dart';
import '../view_models/overtime_corrections_view_model.dart';
import 'common/error_snack_bar.dart';

/// Höchstlänge der Notiz (Backend `OvertimeCorrectionRequest`).
const overtimeCorrectionNoteMaxLength = 200;

/// „Saldo anpassen“ im Modus ledger (#536, M4, F8): Zielwert wie im alten
/// Dialog (Vorzeichen, Stunden, Minuten) plus optionale Notiz; gebucht wird
/// die Differenz mit dem heutigen Datum (kein Datumsfeld), gerechnet vom
/// Backend bzw. vom Gast-Ledger.
///
/// Validierungsfehler (`invalid_amount`, `invalid_note`) stehen am Feld,
/// `before_start`, `too_many_corrections` und `concurrent_update` im Dialog;
/// der Dialog bleibt dann offen. `ledger_inactive`, Netz- und sonstige
/// Fehler schließen ihn mit einer Fehler-Snackbar (#591).
class OvertimeCorrectionDialog extends ConsumerStatefulWidget {
  const OvertimeCorrectionDialog({super.key});

  @override
  ConsumerState<OvertimeCorrectionDialog> createState() =>
      _OvertimeCorrectionDialogState();
}

class _OvertimeCorrectionDialogState
    extends ConsumerState<OvertimeCorrectionDialog> {
  final _hoursController = TextEditingController();
  final _minutesController = TextEditingController();
  final _noteController = TextEditingController();
  bool _isNegative = false;
  bool _saving = false;
  String? _amountError;
  String? _noteError;
  String? _formError;

  @override
  void dispose() {
    _hoursController.dispose();
    _minutesController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Duration _enteredTarget() {
    final hours = int.tryParse(_hoursController.text) ?? 0;
    final minutes = int.tryParse(_minutesController.text) ?? 0;
    final total = hours * 60 + minutes;
    return Duration(minutes: _isNegative ? -total : total);
  }

  Future<void> _submit(Duration target) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _saving = true;
      _amountError = null;
      _noteError = null;
      _formError = null;
    });

    void closeWithError(String message) {
      navigator.pop();
      messenger.showSnackBar(errorSnackBar(messenger.context, message));
    }

    try {
      final result = await ref
          .read(overtimeCorrectionsViewModelProvider.notifier)
          .adjustTo(target, note: _noteController.text);
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(SnackBar(
          content: Text(result.unchanged
              ? l10n.correctionUnchanged
              : l10n.correctionBooked)));
      return;
    } on OvertimeCorrectionException catch (e, st) {
      if (!mounted) return;
      switch (e.code) {
        case OvertimeCorrectionException.invalidAmount:
          setState(() => _amountError = l10n.correctionErrorAmount);
        case OvertimeCorrectionException.invalidNote:
          setState(() => _noteError = l10n.correctionErrorNote);
        case OvertimeCorrectionException.beforeStart:
          setState(() => _formError = l10n.correctionErrorBeforeStart);
        case OvertimeCorrectionException.tooManyCorrections:
          setState(() => _formError = l10n.correctionErrorTooMany);
        case OvertimeCorrectionException.concurrentUpdate:
          setState(() => _formError = l10n.correctionErrorConcurrent);
        case OvertimeCorrectionException.ledgerInactive:
          closeWithError(l10n.correctionErrorLedgerInactive);
          return;
        default:
          logUserFacingError(
              '[OvertimeCorrection] Buchen fehlgeschlagen ($e)', e, st);
          closeWithError(l10n.correctionSaveFailed);
          return;
      }
    } catch (e, st) {
      logUserFacingError('[OvertimeCorrection] Buchen fehlgeschlagen', e, st);
      if (!mounted) return;
      closeWithError(
          userErrorMessage(l10n, e, general: l10n.correctionSaveFailed));
      return;
    }
    if (mounted) setState(() => _saving = false);
  }

  void _digitsOnly(TextEditingController controller, String value, {int? max}) {
    if (value.isEmpty) return;
    var cleaned = value.replaceAll(RegExp(r'[^0-9]'), '');
    final parsed = int.tryParse(cleaned);
    if (max != null && parsed != null && parsed > max) cleaned = '$max';
    if (cleaned != value) {
      controller.text = cleaned;
      controller.selection =
          TextSelection.fromPosition(TextPosition(offset: cleaned.length));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // Hält die Liste am Leben, solange der Dialog bucht (autoDispose).
    ref.watch(overtimeCorrectionsViewModelProvider);
    return AlertDialog(
      title: Text(l10n.adjustOvertimeTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.correctionDialogDescription, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            // Wrap statt Row/Expanded (#536, M4): im schmalen Dialog würden
            // die Beschriftungen sonst abgeschnitten (360 dp, Textskalierung).
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text(l10n.overtimePositiveChip),
                  selected: !_isNegative,
                  onSelected: (selected) {
                    if (selected) setState(() => _isNegative = false);
                  },
                ),
                ChoiceChip(
                  label: Text(l10n.overtimeNegativeChip),
                  selected: _isNegative,
                  onSelected: (selected) {
                    if (selected) setState(() => _isNegative = true);
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('correctionHours'),
              controller: _hoursController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: l10n.hoursLabel,
                border: const OutlineInputBorder(),
                helperText: l10n.hoursHelperText,
                errorText: _amountError,
                errorMaxLines: 3,
              ),
              onChanged: (v) => _digitsOnly(_hoursController, v),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('correctionMinutes'),
              controller: _minutesController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: l10n.minutesLabel,
                border: const OutlineInputBorder(),
                helperText: l10n.minutesHelperText,
              ),
              onChanged: (v) => _digitsOnly(_minutesController, v, max: 59),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('correctionNote'),
              controller: _noteController,
              maxLength: overtimeCorrectionNoteMaxLength,
              maxLines: 2,
              minLines: 1,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: l10n.correctionNoteLabel,
                border: const OutlineInputBorder(),
                errorText: _noteError,
                errorMaxLines: 3,
              ),
            ),
            if (_formError != null) ...[
              const SizedBox(height: 8),
              Text(
                _formError!,
                key: const Key('correctionFormError'),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.error),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => _submit(Duration.zero),
          child: Text(l10n.resetToZeroAction),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _saving ? null : () => _submit(_enteredTarget()),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

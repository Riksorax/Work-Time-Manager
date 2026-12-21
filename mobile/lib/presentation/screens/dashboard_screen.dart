import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/clock_provider.dart';
import '../../core/providers/providers.dart' show workLocationHistoryProvider;
import '../../core/utils/time_format.dart';
import '../../domain/entities/break_entity.dart';
import '../../domain/entities/overtime_freshness.dart';
import '../../domain/entities/work_entry_entity.dart';
import '../../domain/services/break_calculator_service.dart';
import '../../domain/utils/break_duration.dart';
import '../../l10n/app_localizations.dart';
import '../utils/break_duration_formatter.dart';
import '../utils/break_name_localizer.dart';
import '../view_models/assistant_query_view_model.dart';
import '../view_models/dashboard_view_model.dart';
import '../view_models/settings_view_model.dart';
import '../view_models/timer_action_view_model.dart';
import '../widgets/assistant_query_sheet.dart';
import '../state/dashboard_state.dart';
import '../widgets/common/dashboard_save_feedback.dart';
import '../widgets/common/load_failure_notice.dart';
import '../widgets/common/offline_auto_reload.dart';
import '../utils/offline_stand.dart';
import '../widgets/common/overtime_freshness_hint.dart';
import '../widgets/common/responsive_center.dart';
import '../widgets/edit_break_modal.dart';
import '../widgets/holiday_banner.dart';
import '../widgets/open_entry_banner.dart';
import '../widgets/dashboard_work_locations.dart';
import '../widgets/work_locations_sheet.dart';
import '../widgets/work_profile_switcher.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(duration.inHours);
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return "$hours:$minutes:$seconds";
  }

  String _formatOvertime(Duration overtime) {
    final isNegative = overtime.isNegative;
    final absoluteOvertime = isNegative ? -overtime : overtime;
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(absoluteOvertime.inHours);
    final minutes = twoDigits(absoluteOvertime.inMinutes.remainder(60));
    final sign = isNegative ? '-' : '+';
    return '$sign$hours:$minutes';
  }

  /// Öffnet das Bottom Sheet „Arbeitsorte“ (#526) und speichert eine
  /// geänderte Liste über das ViewModel (Fehler wie bei den übrigen
  /// Schreibaktionen als Snackbar).
  Future<void> _editWorkLocations(
      BuildContext context, WidgetRef ref, List<String> current) async {
    final history = ref.read(workLocationHistoryProvider);
    final viewModel = ref.read(dashboardViewModelProvider.notifier);
    final result = await showWorkLocationsSheet(
      context,
      locations: current,
      suggestions: (selected, filter) =>
          history.suggestions(selected, filter: filter),
    );
    if (result == null || !context.mounted) return;
    if (listEquals(result, current)) return;
    reportDashboardSave(context, viewModel.setWorkLocations(result));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dashboardState = ref.watch(dashboardViewModelProvider);
    final dashboardViewModel = ref.read(dashboardViewModelProvider.notifier);
    // Timer-Aktion von außen (Notification-Button, Shortcut, #274) ist
    // fehlgeschlagen: Snackbar wie bei einem fehlgeschlagenen Tap, einmalig.
    // Auch ein Hinweis, der vor dem ersten Frame dieses Screens anstand.
    if (ref.watch(timerActionFailurePendingProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        if (!ref.read(timerActionFailurePendingProvider)) return;
        ref.read(timerActionFailurePendingProvider.notifier).state = false;
        reportDashboardSave(context, Future.value(false));
      });
    }
    // Sprachabfrage von außen (#287): Antwort als Bottom Sheet, einmalig.
    // Auch eine Abfrage, die vor dem ersten Frame dieses Screens anstand.
    if (ref.watch(assistantQueryPendingProvider) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final query = ref.read(assistantQueryPendingProvider);
        if (query == null) return;
        ref.read(assistantQueryPendingProvider.notifier).state = null;
        showAssistantQuerySheet(context, query);
      });
    }
    final workEntry = dashboardState.workEntry;
    // Eine Schreibaktion läuft (#413): Schreib-Eingaben sind deaktiviert, der
    // VM-Guard verwirft weitere Aufrufe ohnehin still.
    // Heutiger Tag nicht ladbar (#573): Hinweis oben, alle Eingaben gesperrt
    // wie während einer Schreibaktion, statt erst beim Tippen zu scheitern.
    final loadFailure = dashboardState.loadFailure;
    final loadFailed = loadFailure != DashboardLoadFailure.none;
    // Ohne Netz aus dem Offline-Speicher (#580): Werte zeigen, Eingaben
    // bleiben gesperrt (loadFailed).
    final showsCachedEntry = dashboardState.showsCachedEntry;
    final isSaving = dashboardState.isSaving || loadFailed;
    final settings = ref.watch(settingsViewModelProvider).value?.settings;
    final use24HourFormat = settings?.use24HourFormat ?? true;
    // Dashboard-Anzeige (#526): wirkt nur hier, nicht im Bearbeiten-Dialog
    // oder in den Berichten. Bis die Einstellungen geladen sind, gelten die
    // Standardwerte (Orte aus, Home-Office an = Zustand vor #526).
    final isWork = workEntry.type == WorkEntryType.work;
    final showWorkLocation =
        isWork && (settings?.showWorkLocationOnDashboard ?? false);
    final showHomeOffice =
        isWork && (settings?.showHomeOfficeOnDashboard ?? true);

    final workEntryWithAutoBreaks = workEntry.workStart != null &&
            workEntry.workEnd != null &&
            workEntry.type == WorkEntryType.work
        ? BreakCalculatorService.calculateAndApplyBreaks(workEntry)
        : workEntry;

    final isTimerRunning =
        workEntry.workStart != null && workEntry.workEnd == null;
    final isBreakRunning =
        workEntry.breaks.isNotEmpty && workEntry.breaks.last.end == null;

    final l10n = AppLocalizations.of(context);
    final totalOvertime = dashboardState.totalOvertime ?? Duration.zero;
    final netDuration =
        dashboardState.actualWorkDuration ?? dashboardState.elapsedTime;

    final totalBreakDuration =
        workEntryWithAutoBreaks.breaks.fold(Duration.zero, (prev, b) {
      final end = b.end ?? DateTime.now();
      return prev + end.difference(b.start);
    });

    final grossDuration = dashboardState.grossWorkDuration ??
        (workEntry.workStart != null && workEntry.workEnd != null
            ? workEntry.workEnd!.difference(workEntry.workStart!)
            : (netDuration + totalBreakDuration));

    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context).dashboardTitle),
        actions: const [WorkProfileSwitcher()],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth > 900;
          final double contentWidth = isWide ? 1200.0 : 800.0;

          final timerDisplay = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Ohne geladenen Tag ist die Zeit unbekannt: „—“ statt
              // 00:00:00 (ein laufender Eintrag sähe sonst verloren aus).
              if (loadFailed && !showsCachedEntry)
                Center(
                  child: UnknownOvertimeValue(
                      style: Theme.of(context).textTheme.displayLarge),
                )
              else ...[
                Text(
                  _formatDuration(netDuration),
                  style: Theme.of(context).textTheme.displayLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.grossAttendance(_formatDuration(grossDuration)),
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          );

          final overtimeStats = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Ohne Netz: zuletzt bekannter Saldo mit Hinweis, unbekannt als
              // Strich (#573).
              if ((loadFailed ||
                      dashboardState.overtimeFreshness ==
                          OvertimeFreshness.unknown) &&
                  dashboardState.totalOvertime == null)
                _buildUnknownOvertime(context, l10n.overtimeTotalLabel)
              else
                _buildOvertime(context, totalOvertime, l10n.overtimeTotalLabel),
              OvertimeFreshnessHint(
                  freshness: dashboardState.overtimeFreshness,
                  fetchedAt: dashboardState.overtimeFetchedAt),
              const SizedBox(height: 16),
              _buildOvertime(context, dashboardState.dailyOvertime,
                  l10n.overtimeTodayLabel),
              // Voraussichtlichen Feierabend nur anzeigen, wenn Arbeit noch läuft
              if (workEntry.workEnd == null) ...[
                _buildExpectedEndTime(
                    context, dashboardState.expectedEndTime, use24HourFormat),
                _buildExpectedEndTimeWithBalance(context,
                    dashboardState.expectedEndTotalZero, use24HourFormat),
              ],
            ],
          );

          final timerControls = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TimeInputField(
                label: l10n.startTimeLabel,
                initialValue: workEntry.workStart,
                enabled: !isSaving,
                use24HourFormat: use24HourFormat,
                onTimeSelected: (time) => reportDashboardSave(
                    context, dashboardViewModel.setManualStartTime(time)),
              ),
              const SizedBox(height: 16),
              _TimeInputField(
                label: l10n.endTimeLabel,
                initialValue: workEntry.workEnd,
                enabled: workEntry.workStart != null && !isSaving,
                use24HourFormat: use24HourFormat,
                onTimeSelected: (time) => reportDashboardSave(
                    context, dashboardViewModel.setManualEndTime(time)),
                onClear: workEntry.workEnd != null && !isSaving
                    ? () => reportDashboardSave(
                        context, dashboardViewModel.clearEndTime())
                    : null,
              ),
              // Arbeitsorte (#526): Button bzw. Orte-Zeile, nur bei Typ
              // Arbeit und eingeschalteter Einstellung.
              if (showWorkLocation) ...[
                const SizedBox(height: 12),
                DashboardWorkLocations(
                  locations: workEntry.locations,
                  onTap: isSaving
                      ? null
                      : () =>
                          _editWorkLocations(context, ref, workEntry.locations),
                ),
              ],
              // Home-Office-Schalter (#277), nur bei Typ Arbeit und
              // eingeschalteter Einstellung (#526); während einer laufenden
              // Aktion gesperrt wie die übrigen Eingaben.
              if (showHomeOffice)
                Semantics(
                  container: true,
                  hint: l10n.homeOfficeToggleDashboardSemantics,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.home_outlined),
                    title: Text(l10n.homeOfficeToggleLabel),
                    value: workEntry.isHomeOffice,
                    onChanged: isSaving
                        ? null
                        : (value) => reportDashboardSave(
                            context, dashboardViewModel.setHomeOffice(value)),
                  ),
                ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: isSaving
                    ? null
                    : () {
                        // Wenn Arbeit bereits beendet wurde, zeige
                        // Bestätigungsdialog
                        if (workEntry.workStart != null &&
                            workEntry.workEnd != null) {
                          _showRestartDialog(context, dashboardViewModel);
                        } else {
                          reportDashboardSave(
                              context, dashboardViewModel.startOrStopTimer());
                        }
                      },
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                child: Text(isTimerRunning
                    ? l10n.stopTimeTracking
                    : l10n.startTimeTracking),
              ),
            ],
          );

          final breaksSection = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildBreaksSection(context, ref, workEntryWithAutoBreaks.breaks,
                  use24HourFormat),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: isSaving
                    ? null
                    : () => reportDashboardSave(
                        context, dashboardViewModel.startOrStopBreak()),
                child: Text(isBreakRunning ? l10n.stopBreak : l10n.addBreak),
              ),
            ],
          );

          // Offline lädt das Dashboard von selbst neu (#580, Plan 4.4); den
          // Tageswechsel behandelt das ViewModel selbst.
          return OfflineAutoReload(
            offline: loadFailure == DashboardLoadFailure.offline,
            loading: dashboardState.isLoading,
            onReload: () =>
                ref.read(dashboardViewModelProvider.notifier).retryLoad(),
            child: ResponsiveCenter(
              maxContentWidth: contentWidth,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16.0),
                child: isWide
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (loadFailed)
                            _loadNotice(context, ref, loadFailure),
                          const HolidayBanner(),
                          const OpenEntryBanner(),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    timerDisplay,
                                    const SizedBox(height: 32),
                                    overtimeStats,
                                  ],
                                ),
                              ),
                              const SizedBox(width: 32),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    timerControls,
                                    const SizedBox(height: 32),
                                    breaksSection,
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (loadFailed)
                            _loadNotice(context, ref, loadFailure),
                          const HolidayBanner(),
                          const OpenEntryBanner(),
                          timerDisplay,
                          const SizedBox(height: 24),
                          overtimeStats,
                          const SizedBox(height: 24),
                          timerControls,
                          const SizedBox(height: 24),
                          breaksSection,
                          const SizedBox(height: 24),
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Kompakter Hinweis, wenn der heutige Tag nicht ladbar ist (#573).
  Widget _loadNotice(
      BuildContext context, WidgetRef ref, DashboardLoadFailure failure) {
    final l10n = AppLocalizations.of(context);
    final offline = failure == DashboardLoadFailure.offline;
    final state = ref.read(dashboardViewModelProvider);
    final cachedAt = state.showsCachedEntry ? state.entriesFetchedAt : null;
    return LoadFailureNotice(
      key: const ValueKey('dashboardLoadFailure'),
      compact: true,
      offline: offline,
      message: cachedAt != null
          ? l10n
              .dashboardOfflineCachedText(formatOfflineStand(context, cachedAt))
          : (offline ? l10n.dashboardOfflineText : l10n.dashboardLoadErrorText),
      onRetry: () => ref.read(dashboardViewModelProvider.notifier).retryLoad(),
    );
  }

  Widget _buildUnknownOvertime(BuildContext context, String title) {
    return Column(
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        UnknownOvertimeValue(style: Theme.of(context).textTheme.headlineMedium),
      ],
    );
  }

  Widget _buildOvertime(
      BuildContext context, Duration? overtime, String title) {
    if (overtime == null) {
      return const SizedBox.shrink();
    }
    final formattedOvertime = _formatOvertime(overtime);
    final overtimeColor = overtime.isNegative ? Colors.red : Colors.green;

    return Column(
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          formattedOvertime,
          style: Theme.of(context)
              .textTheme
              .headlineMedium
              ?.copyWith(color: overtimeColor),
        ),
      ],
    );
  }

  /// Auswahlwert `format` der ARB-Texte `expectedEndTime*` (#583).
  static String _clockFormatKey(bool use24HourFormat) =>
      use24HourFormat ? 'h24' : 'h12';

  Widget _buildExpectedEndTime(
      BuildContext context, DateTime? expectedEndTime, bool use24HourFormat) {
    if (expectedEndTime == null) {
      return const SizedBox.shrink();
    }

    final formattedTime =
        formatTime(expectedEndTime, use24HourFormat: use24HourFormat);

    return Padding(
      padding: const EdgeInsets.only(top: 4.0),
      child: Text(
        // Ob ein Zusatz wie "Uhr" dazugehoert, entscheidet der ARB-Text der
        // Sprache (#583): nur Deutsch im 24-Stunden-Format.
        AppLocalizations.of(context)
            .expectedEndTime(formattedTime, _clockFormatKey(use24HourFormat)),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Colors.grey[600],
              fontStyle: FontStyle.italic,
            ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildExpectedEndTimeWithBalance(BuildContext context,
      DateTime? expectedEndTimeWithBalance, bool use24HourFormat) {
    if (expectedEndTimeWithBalance == null) {
      return const SizedBox.shrink();
    }

    final formattedTimeWithBalance = formatTime(expectedEndTimeWithBalance,
        use24HourFormat: use24HourFormat);

    return Padding(
      padding: const EdgeInsets.only(top: 2.0),
      child: Text(
        AppLocalizations.of(context).expectedEndTimeWithBalance(
            formattedTimeWithBalance, _clockFormatKey(use24HourFormat)),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Colors.grey[500],
              fontStyle: FontStyle.italic,
              fontSize: 11,
            ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildBreaksSection(BuildContext context, WidgetRef ref,
      List<BreakEntity> breaks, bool use24HourFormat) {
    final dashboardViewModel = ref.read(dashboardViewModelProvider.notifier);
    final state = ref.watch(dashboardViewModelProvider);
    final isSaving =
        state.isSaving || state.loadFailure != DashboardLoadFailure.none;
    final l10n = AppLocalizations.of(context);
    // Läuft eine Pause, baut der 1-s-Timer des Dashboards die Liste neu auf: die Dauer zählt mit.
    final now = ref.read(clockProvider)();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.breaksTitle,
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        if (breaks.isEmpty) Center(child: Text(l10n.noBreaksYet)),
        ...breaks.map((b) => Card(
              margin: const EdgeInsets.symmetric(vertical: 4),
              child: ListTile(
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        localizedBreakName(b.name, l10n),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (b.isAutomatic)
                      Padding(
                        padding: const EdgeInsets.only(left: 8.0),
                        child: Tooltip(
                          message: l10n.automaticBreakTooltip,
                          child: Chip(
                            label: Text(l10n.automaticChipLabel),
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .secondary
                                .withAlpha(77),
                            labelStyle: TextStyle(
                                fontSize: 10,
                                color:
                                    Theme.of(context).colorScheme.onSecondary),
                          ),
                        ),
                      ),
                  ],
                ),
                subtitle: Text(
                    '${formatTime(b.start, use24HourFormat: use24HourFormat)} - '
                    '${b.end != null ? formatTime(b.end!, use24HourFormat: use24HourFormat) : l10n.breakInProgress}'
                    ' · ${formatBreakDuration(breakDuration(b, now), l10n)}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit),
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (context) => EditBreakModal(breakEntity: b),
                        );
                      },
                    ),
                    IconButton(
                      icon: Icon(Icons.delete, color: Colors.red.shade700),
                      onPressed: isSaving
                          ? null
                          : () => reportDashboardSave(
                              context, dashboardViewModel.deleteBreak(b.id)),
                    ),
                  ],
                ),
              ),
            )),
      ],
    );
  }

  void _showRestartDialog(BuildContext context, DashboardViewModel viewModel) {
    final l10n = AppLocalizations.of(context);
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.restartSessionTitle),
        content: Text(l10n.restartSessionBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              reportDashboardSave(
                  context, viewModel.startNewSessionKeepBreaks());
            },
            child: Text(l10n.keepBreaksAction),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              reportDashboardSave(context, viewModel.startNewSession());
            },
            child: Text(l10n.restartCompletelyAction),
          ),
        ],
      ),
    );
  }
}

class _TimeInputField extends StatefulWidget {
  final String label;
  final DateTime? initialValue;
  final ValueChanged<TimeOfDay>? onTimeSelected;
  final VoidCallback? onClear;
  final bool enabled;
  final bool use24HourFormat;

  const _TimeInputField({
    required this.label,
    this.initialValue,
    this.onTimeSelected,
    this.onClear,
    this.enabled = true,
    this.use24HourFormat = true,
  });

  @override
  State<_TimeInputField> createState() => _TimeInputFieldState();
}

class _TimeInputFieldState extends State<_TimeInputField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
    _updateText();
  }

  @override
  void didUpdateWidget(covariant _TimeInputField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue ||
        widget.use24HourFormat != oldWidget.use24HourFormat) {
      _updateText();
    }
  }

  void _updateText() {
    if (widget.initialValue != null) {
      _controller.text = formatTime(widget.initialValue!,
          use24HourFormat: widget.use24HourFormat);
    } else {
      _controller.text = '';
    }
  }

  Future<void> _selectTime() async {
    if (!widget.enabled || widget.onTimeSelected == null) return;

    final initialTime = widget.initialValue != null
        ? TimeOfDay.fromDateTime(widget.initialValue!)
        : TimeOfDay.now();

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: initialTime,
    );

    if (pickedTime != null) {
      widget.onTimeSelected!(pickedTime);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      readOnly: true,
      enabled: widget.enabled,
      decoration: InputDecoration(
        labelText: widget.label,
        border: const OutlineInputBorder(),
        suffixIcon: widget.initialValue != null && widget.onClear != null
            ? IconButton(
                icon: const Icon(Icons.clear),
                onPressed: widget.onClear,
                tooltip: AppLocalizations.of(context)
                    .removeFieldTooltip(widget.label),
              )
            : (widget.enabled ? const Icon(Icons.access_time) : null),
      ),
      onTap: _selectTime,
    );
  }
}

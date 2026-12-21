import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_work_time/core/utils/logger.dart';
import 'package:flutter_work_time/core/utils/time_format.dart';
import 'package:intl/intl.dart';
import '../../core/providers/clock_provider.dart';
import '../../core/providers/providers.dart'
    show
        activeWorkProfileIdProvider,
        analyticsRepositoryProvider,
        apiClientProvider,
        pdfReportServiceProvider,
        workProfilesProvider;
import '../../core/providers/subscription_provider.dart';
import '../../core/providers/today_provider.dart';
import '../../core/services/pdf_report_service.dart';
import '../../core/utils/api_errors.dart';
import '../../domain/entities/overtime_freshness.dart';
import '../../domain/entities/work_profile_entity.dart';

import '../../domain/entities/work_entry_extensions.dart';
import '../../domain/utils/date_utils.dart';
import '../../domain/utils/entry_day.dart';
import '../../domain/utils/german_holidays.dart';
import '../../domain/utils/iso_week.dart';
import '../../domain/utils/open_entry_report_utils.dart';
import '../../domain/utils/weekday_labels.dart';
import '../../l10n/app_localizations.dart';
import '../utils/holiday_name_localizer.dart';
import '../utils/user_error_message.dart';
import '../widgets/common/paywall_launcher.dart';
import '../widgets/common/responsive_center.dart';
import '../widgets/premium_blur_gate.dart';
import '../state/monthly_report_state.dart';
import '../state/reports_state.dart';
import '../state/weekly_report_state.dart';
import '../state/yearly_report_state.dart';
import '../view_models/insights_view_model.dart';
import '../view_models/leave_balance_view_model.dart';
import '../view_models/reports_view_model.dart';
import '../view_models/settings_view_model.dart';
import '../view_models/yearly_report_view_model.dart';
import '../view_models/auth_view_model.dart';
import '../widgets/common/error_snack_bar.dart';
import '../widgets/common/load_failure_notice.dart';
import '../widgets/common/offline_auto_reload.dart';
import '../utils/offline_stand.dart';
import '../widgets/common/loading_indicator.dart';
import '../widgets/common/overtime_freshness_hint.dart';
import '../widgets/common/sheet_insets.dart';
import '../widgets/edit_work_entry_modal.dart';
import '../widgets/quick_entry_dialog.dart';
import '../widgets/report_action_row.dart';
import '../widgets/report_export_menu.dart';
import '../widgets/trend_section.dart';
import '../widgets/yearly_comparison_card.dart';
import '../state/insights_state.dart';
import '../widgets/batch_quick_entry_dialog.dart';
import '../widgets/weekly_reflection_dialog.dart';
import '../widgets/work_profile_switcher.dart';
import '../../domain/entities/work_entry_entity.dart';
import 'login_page.dart';

// Provider für den gewünschten Tab-Index nach Login
final pendingReportTabIndexProvider =
    NotifierProvider<PendingTabIndexNotifier, int?>(
        PendingTabIndexNotifier.new);

class PendingTabIndexNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  set state(int? value) => super.state = value;
}

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});

  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(reportsViewModelProvider.notifier).loadCurrentMonthData();

      final pendingTabIndex = ref.read(pendingReportTabIndexProvider);
      if (pendingTabIndex != null) {
        _tabController.index = pendingTabIndex;
        ref.read(pendingReportTabIndexProvider.notifier).state = null;
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showEditWorkEntryModal(WorkEntryEntity entry, BuildContext context) {
    final entryWithCalculatedBreaks = ref
        .read(reportsViewModelProvider.notifier)
        .applyBreakCalculation(entry);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) =>
          EditWorkEntryModal(workEntry: entryWithCalculatedBreaks),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Reagiert auch dann auf einen Tab-Wechsel-Wunsch (z.B. Klick auf eine
    // Kalenderwoche im Monatsbericht oder einen Monat im Jahresbericht, siehe
    // #258), wenn ReportsPage schon gemountet ist - anders als der einmalige
    // Check in initState(), der nur den allerersten Frame abdeckt.
    ref.listen<int?>(pendingReportTabIndexProvider, (previous, next) {
      if (next != null) {
        _tabController.animateTo(next);
        ref.read(pendingReportTabIndexProvider.notifier).state = null;
      }
    });

    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navReports),
        actions: const [WorkProfileSwitcher()],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: l10n.tabDaily),
            Tab(text: l10n.tabWeekly),
            Tab(text: l10n.tabMonthly),
            Tab(text: l10n.tabYearly),
            const Tab(text: 'Insights'),
          ],
        ),
      ),
      // Offline laden die Berichte von selbst neu (#580, Plan 4.4), solange
      // die Seite sichtbar ist.
      body: Consumer(
        builder: (context, ref, child) {
          final (failure, loading) = ref.watch(reportsViewModelProvider
              .select((s) => (s.loadFailure, s.isLoading)));
          return OfflineAutoReload(
            offline: failure == ReportsLoadFailure.offline,
            loading: loading,
            reloadOnDayChange: true,
            onReload: () => ref.read(reportsViewModelProvider.notifier).retry(),
            child: child!,
          );
        },
        child: TabBarView(
          controller: _tabController,
          children: [
            DailyReportView(
                onEntryTap: (entry) => _showEditWorkEntryModal(entry, context)),
            const WeeklyReportView(),
            const MonthlyReportView(),
            const YearlyReportView(),
            const InsightsView(),
          ],
        ),
      ),
    );
  }
}

class DailyReportView extends ConsumerWidget {
  final Function(WorkEntryEntity) onEntryTap;
  const DailyReportView({required this.onEntryTap, super.key});

  String _formatDuration(Duration duration) {
    final bool isNegative = duration.isNegative;
    final Duration absDuration = duration.abs();
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(absDuration.inHours);
    final minutes = twoDigits(absDuration.inMinutes.remainder(60));
    final sign = isNegative ? '-' : '+';
    return '$sign$hours:$minutes';
  }

  Future<void> _confirmDelete(
      BuildContext context, WidgetRef ref, WorkEntryEntity entry) async {
    final l10n = AppLocalizations.of(context);
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(l10n.deleteEntryTitle),
          content: Text(l10n.deleteEntryConfirm),
          actions: <Widget>[
            TextButton(
              child: Text(l10n.cancel),
              onPressed: () {
                Navigator.of(dialogContext).pop(false);
              },
            ),
            TextButton(
              child: Text(l10n.deleteAction),
              onPressed: () {
                Navigator.of(dialogContext).pop(true);
              },
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      await ref
          .read(reportsViewModelProvider.notifier)
          .deleteWorkEntry(entry.id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reportsState = ref.watch(reportsViewModelProvider);
    final reportsNotifier = ref.read(reportsViewModelProvider.notifier);
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();

    final settingsValue = ref.watch(settingsViewModelProvider);

    return settingsValue.when(
      data: (settingsState) {
        if (reportsState.isLoading) {
          return const LoadingIndicator();
        }

        final dailyReport = reportsState.dailyReportState;
        final DateTime selectedDay =
            reportsState.selectedDay ?? ref.read<DateTime>(todayProvider);

        // Soll, Ist und Saldo des Tages kommen aus dem Tagesbericht des
        // ViewModels (angemeldet vom Backend, sonst kanonisch lokal, #535).
        // Soll 0 = Tag ohne Soll (Zusatztag an einem freien Wochentag).
        final dailyTarget = dailyReport.target;
        final isExtraDay =
            dailyTarget == Duration.zero && dailyReport.entries.isNotEmpty;
        final DateTime selectedMonth =
            reportsState.selectedMonth ?? ref.read<DateTime>(todayProvider);

        final Set<int> daysWithEntriesInMonth = reportsState
            .monthlyReportState.dailyWork.keys
            .where((date) =>
                date.year == selectedMonth.year &&
                date.month == selectedMonth.month)
            .map((date) => date.day)
            .toSet();

        final DateTime now = ref.read(clockProvider)();
        Duration totalWorked = dailyReport.worked;
        Duration dayOvertime = dailyReport.overtime;
        // Ausnahme Live-Anzeige (#404): Läuft heute ein Eintrag, kennt der
        // Tagesbericht ihn nur mit Netto 0 (Backend: kein Ende). Dann zählt der
        // Tag wie bisher live bis jetzt; das ist keine neue Rechenregel, sondern
        // die bestehende Anzeige des laufenden Tages.
        if (dailyReport.entries.any((e) => isOpenToday(e, now))) {
          totalWorked = Duration.zero;
          Duration totalManualAdjustment = Duration.zero;
          for (final e in dailyReport.entries) {
            final dE = reportsNotifier.applyBreakCalculation(e);
            // Urlaub, Krankheit und Feiertage erfüllen das Soll automatisch.
            if (dE.type == WorkEntryType.work) {
              totalWorked += reportNetDuration(dE, now: now);
            }
            if (dE.manualOvertime != null) {
              totalManualAdjustment += dE.manualOvertime!;
            }
          }
          final hasSpecialEntry =
              dailyReport.entries.any((e) => e.type != WorkEntryType.work);
          if (hasSpecialEntry && totalWorked == Duration.zero) {
            totalWorked = dailyTarget;
          }
          dayOvertime = totalWorked - dailyTarget + totalManualAdjustment;
        }

        // --- Widgets Construction ---

        final calendarWidget = Column(
          children: [
            _Calendar(
              selectedDate: selectedDay,
              onDateSelected: (date) => reportsNotifier.selectDate(date),
              onPreviousMonthTapped: () {
                final currentMonth = reportsState.selectedMonth ??
                    ref.read<DateTime>(todayProvider);
                reportsNotifier.onMonthChanged(
                    DateTime(currentMonth.year, currentMonth.month - 1, 1));
              },
              onNextMonthTapped: () {
                final currentMonth = reportsState.selectedMonth ??
                    ref.read<DateTime>(todayProvider);
                reportsNotifier.onMonthChanged(
                    DateTime(currentMonth.year, currentMonth.month + 1, 1));
              },
              daysWithEntries: daysWithEntriesInMonth,
              homeOfficeDays: reportsState.homeOfficeDays
                  .where((date) =>
                      date.year == selectedMonth.year &&
                      date.month == selectedMonth.month)
                  .map((date) => date.day)
                  .toSet(),
            ),
          ],
        );

        // Ohne Netz aus dem Offline-Speicher (#580): Einträge nur lesen,
        // Kennzahlen rechnet angemeldet nur das Backend („—“).
        final readOnly = reportsState.showsCachedEntries;
        Widget kpiValue(String text, {TextStyle? style}) => readOnly
            ? UnknownOvertimeValue(style: style)
            : Text(text, style: style);

        final dailyDetails = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.dailyReportTitle(
                  DateFormat.yMMMMd(locale).format(selectedDay)),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            if (dailyReport.entries.isEmpty)
              Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(l10n.noDataForDay),
                    if (!readOnly)
                      Padding(
                        padding: const EdgeInsets.only(top: 16.0),
                        child: Column(
                          children: [
                            SizedBox(
                              width: 280,
                              child: ElevatedButton.icon(
                                onPressed: () {
                                  final newEntry = WorkEntryEntity(
                                    id: DateFormat('yyyy-MM-dd')
                                        .format(selectedDay),
                                    date: selectedDay,
                                    workStart: null,
                                    workEnd: null,
                                    breaks: [],
                                    isManuallyEntered: true,
                                    description: null,
                                    manualOvertime: null,
                                  );
                                  onEntryTap(newEntry);
                                },
                                icon: const Icon(Icons.add),
                                label: Text(l10n.addEntryAction),
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: 280,
                              child: ElevatedButton.icon(
                                onPressed: () async {
                                  if (reportsState.selectedDates.isNotEmpty) {
                                    await _handleBatchQuickEntry(context, ref,
                                        reportsState, reportsNotifier);
                                  } else {
                                    await _handleQuickEntry(
                                        context, ref, selectedDay);
                                  }
                                },
                                icon: const Icon(Icons.flash_on),
                                label: reportsState.selectedDates.isNotEmpty
                                    ? Text(l10n.quickEntryTitleBatch(
                                        reportsState.selectedDates.length))
                                    : Text(l10n.quickEntryButton),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Theme.of(context)
                                      .colorScheme
                                      .secondaryContainer,
                                  foregroundColor: Theme.of(context)
                                      .colorScheme
                                      .onSecondaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              )
            else ...[
              // Batch-Button auch wenn aktueller Tag bereits Einträge hat
              if (!readOnly && reportsState.selectedDates.isNotEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12.0),
                    child: SizedBox(
                      width: 280,
                      child: ElevatedButton.icon(
                        onPressed: () async {
                          await _handleBatchQuickEntry(
                              context, ref, reportsState, reportsNotifier);
                        },
                        icon: const Icon(Icons.flash_on),
                        label: Text(l10n.quickEntryTitleBatch(
                            reportsState.selectedDates.length)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.secondaryContainer,
                          foregroundColor: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                    ),
                  ),
                ),
              Card(
                margin: const EdgeInsets.only(bottom: 12.0),
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                              isExtraDay
                                  ? l10n.targetExtraDayLabel
                                  : l10n.targetDayLabel,
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          kpiValue(
                            isExtraDay
                                ? '-' // Deutliche Kennzeichnung: kein Tages-Soll
                                : '${dailyTarget.inHours.toString().padLeft(2, '0')}:${dailyTarget.inMinutes.remainder(60).toString().padLeft(2, '0')}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(l10n.actualDayLabel),
                          kpiValue(
                            '${totalWorked.inHours.toString().padLeft(2, '0')}:${totalWorked.inMinutes.remainder(60).toString().padLeft(2, '0')}',
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(l10n.balanceDayLabel,
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          kpiValue(
                            _formatDuration(dayOvertime),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: (dayOvertime.isNegative
                                  ? Colors.red
                                  : Colors.green),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              ...dailyReport.entries.map((entry) {
                final displayEntry = ref
                    .read(reportsViewModelProvider.notifier)
                    .applyBreakCalculation(entry);
                final Duration workedDuration =
                    reportNetDuration(displayEntry, now: now);
                final bool isIncomplete = isOpenBeforeToday(displayEntry, now);

                final isSpecialType = displayEntry.type != WorkEntryType.work;

                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 4.0),
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            // Flexible: auf 320 px lief der Titel neben den
                            // beiden Icon-Buttons knapp über (#531).
                            Flexible(
                              child: Text(
                                isSpecialType
                                    ? _getWorkEntryTypeLabel(
                                        l10n, displayEntry.type)
                                    : isIncomplete
                                        ? l10n.reportsEntryIncompleteTitle
                                        : l10n.workTimeLabel(workedDuration
                                            .toString()
                                            .split('.')
                                            .first),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            if (!readOnly)
                              Row(
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.edit),
                                    onPressed: () => onEntryTap(entry),
                                  ),
                                  IconButton(
                                    icon: Icon(Icons.delete,
                                        color: Colors.red.shade700),
                                    onPressed: () =>
                                        _confirmDelete(context, ref, entry),
                                  ),
                                ],
                              )
                          ],
                        ),
                        if (!isSpecialType && displayEntry.isHomeOffice)
                          Padding(
                            padding: const EdgeInsets.only(top: 8.0),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Chip(
                                avatar:
                                    const Icon(Icons.home_outlined, size: 18),
                                label: Text(l10n.homeOfficeChipLabel),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          ),
                        // Arbeitsorte (#526), immer sichtbar (unabhängig von der
                        // Dashboard-Einstellung), nur bei Typ Arbeit.
                        if (!isSpecialType && displayEntry.locations.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8.0),
                            child: Semantics(
                              container: true,
                              label: l10n.workLocationListLabel(
                                  displayEntry.locations.join(', ')),
                              excludeSemantics: true,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(Icons.place_outlined,
                                      size: 18,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      displayEntry.locations.join(', '),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (!isSpecialType ||
                            displayEntry.workStart != null ||
                            displayEntry.workEnd != null) ...[
                          const SizedBox(height: 8),
                          Text(l10n.startValueLabel(displayEntry.workStart !=
                                  null
                              ? formatTime(displayEntry.workStart!,
                                  use24HourFormat:
                                      settingsState.settings.use24HourFormat)
                              : '-')),
                          Text(l10n.endValueLabel(displayEntry.workEnd != null
                              ? formatTime(displayEntry.workEnd!,
                                  use24HourFormat:
                                      settingsState.settings.use24HourFormat)
                              : (isSpecialType ? '-' : l10n.breakInProgress))),
                          if (!isSpecialType)
                            Text(l10n.breakValueLabel(displayEntry
                                .totalBreakDuration
                                .toString()
                                .split('.')
                                .first)),
                        ],
                        if (displayEntry.manualOvertime != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8.0),
                            child: Text(l10n.manualAdjustmentLabel(displayEntry
                                .manualOvertime
                                .toString()
                                .split('.')
                                .first)),
                          ),
                        if (isIncomplete)
                          const Padding(
                            padding: EdgeInsets.only(top: 8.0),
                            child: _IncompleteEntryHint(),
                          )
                        else if (!readOnly)
                          Padding(
                            padding: const EdgeInsets.only(top: 8.0),
                            child: Text(
                              l10n.overtimeValueLabel(_formatDuration(
                                  displayEntry.calculateOvertime(dailyTarget))),
                              style: TextStyle(
                                  color: (displayEntry
                                          .calculateOvertime(dailyTarget)
                                          .isNegative
                                      ? Colors.red
                                      : Colors.green),
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ],
        );

        // Ohne ladbare Einträge (#573): Kalender bleibt, statt Nullwerten
        // ein Hinweis mit „Erneut versuchen“.
        // Mit Offline-Speicher (#580): Hinweis mit Stand, darunter die
        // gemerkten Einträge des Tages.
        final cachedAt = readOnly ? reportsState.entriesFetchedAt : null;
        final Widget detailsWidget = reportsState.loadFailure ==
                ReportsLoadFailure.none
            ? dailyDetails
            : cachedAt != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LoadFailureNotice(
                        key: const ValueKey('reportsCachedNotice'),
                        compact: true,
                        offline: true,
                        message: l10n.reportsOfflineCachedText(
                            formatOfflineStand(context, cachedAt)),
                        onRetry: () => reportsNotifier.retry(),
                      ),
                      dailyDetails,
                    ],
                  )
                : _ReportsLoadFailureNotice(failure: reportsState.loadFailure);

        return ResponsiveCenter(
          maxContentWidth: 1200, // Increased for side-by-side view
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth > 900) {
                // Side-by-side layout for desktop/wide tablets
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 400,
                      child: SingleChildScrollView(
                        child: calendarWidget,
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.only(top: 8.0, bottom: 24.0),
                        child: detailsWidget,
                      ),
                    ),
                  ],
                );
              } else {
                // Vertical layout for mobile
                return ListView(
                  children: [
                    calendarWidget,
                    Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: detailsWidget,
                    ),
                  ],
                );
              }
            },
          ),
        );
      },
      loading: () => const LoadingIndicator(),
      error: (_, __) => const _SettingsLoadError(),
    );
  }
}

class WeeklyReportView extends ConsumerWidget {
  const WeeklyReportView({super.key});

  String _formatDuration(Duration duration) {
    final bool isNegative = duration.isNegative;
    final Duration absDuration = duration.abs();
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(absDuration.inHours);
    final minutes = twoDigits(absDuration.inMinutes.remainder(60));
    final sign = isNegative ? '-' : '+';
    return '$sign$hours:$minutes';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authStateProvider);
    final user = authState.asData?.value;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();

    // 1. Nicht eingeloggt: Nur Anmelde-Aufforderung
    if (user == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(l10n.loginRequiredWeekly),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                ref.read(pendingReportTabIndexProvider.notifier).state = 1;
                Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (context) => const LoginPage(returnToIndex: 1)),
                );
              },
              child: Text(l10n.loginButton),
            ),
          ],
        ),
      );
    }

    // 2. Eingeloggt: Prüfe Premium-Status
    final isPremium = ref.watch(isPremiumProvider);

    if (!isPremium) {
      return PremiumBlurGate(
        featureTitle: l10n.weeklyReportsFeatureTitle,
        featureText: l10n.weeklyReportsFeatureText,
        onUpgrade: kIsWeb
            ? null
            : () {
                if (context.mounted) showPaywall(context);
              },
        child: const _WeeklyReportPlaceholder(),
      );
    }

    // 3. Eingeloggt & Premium: Zeige Bericht
    final reportsState = ref.watch(reportsViewModelProvider);
    final reportsNotifier = ref.read(reportsViewModelProvider.notifier);

    final settingsValue = ref.watch(settingsViewModelProvider);

    return settingsValue.when(
        data: (_) {
          if (reportsState.isLoading) {
            return const LoadingIndicator();
          }
          if (reportsState.loadFailure != ReportsLoadFailure.none) {
            return _ReportsLoadFailureView(failure: reportsState.loadFailure);
          }

          final weeklyReport = reportsState.weeklyReportState;
          final selectedDay =
              reportsState.selectedDay ?? ref.read<DateTime>(todayProvider);
          final startOfWeek = DateTime(selectedDay.year, selectedDay.month,
              selectedDay.day - selectedDay.weekday + 1);
          final endOfWeek = addCalendarDays(startOfWeek, 6);
          final weekNumber = isoWeekNumber(startOfWeek);
          // Überstunden und Arbeitszeit kommen aus dem Wochenbericht des
          // ViewModels (angemeldet vom Backend), die Oberfläche rechnet
          // nicht selbst (#535).
          final Duration weeklyOvertime = weeklyReport.overtime;

          return ResponsiveCenter(
              child: SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () => reportsNotifier
                          .selectDate(shiftWeekStart(startOfWeek, -1)),
                      tooltip: l10n.previousWeekTooltip,
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            l10n.weeklyReportTitle,
                            style: Theme.of(context).textTheme.titleLarge,
                            textAlign: TextAlign.center,
                          ),
                          Text(
                            '${DateFormat.MMMd(locale).format(startOfWeek)} - ${DateFormat.MMMd(locale).format(endOfWeek)}',
                            style: Theme.of(context).textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            l10n.weekNumberLabel(weekNumber),
                            style: Theme.of(context).textTheme.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () => reportsNotifier
                          .selectDate(shiftWeekStart(startOfWeek, 1)),
                      tooltip: l10n.nextWeekTooltip,
                    ),
                  ],
                ),
                ReportActionRow(actions: [
                  ReportAction(
                    icon: Icons.rate_review_outlined,
                    label: l10n.weeklyReflectionButton,
                    onPressed: () => showDialog(
                      context: context,
                      builder: (_) =>
                          WeeklyReflectionDialog(startOfWeek: startOfWeek),
                    ),
                  ),
                  ReportAction(
                    icon: Icons.picture_as_pdf_outlined,
                    label: l10n.exportPdfShortButton,
                    fullLabel: l10n.exportAsPdfButton,
                    onPressed: () => _exportWeeklyReportPdf(
                      context: context,
                      service: ref.read(pdfReportServiceProvider),
                      startOfWeek: startOfWeek,
                      endOfWeek: endOfWeek,
                      weekNumber: weekNumber,
                      weeklyReport: weeklyReport,
                      dailyLocations: reportsState.workLocationDays,
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                if (weeklyReport.workDays == 0)
                  Center(child: Text(l10n.noDataForWeek))
                else
                  Column(
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(l10n.totalWorkTimeLabel,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold)),
                                  Text(
                                      weeklyReport.totalNetWorkDuration
                                          .toString()
                                          .split('.')
                                          .first,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold)),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(l10n.totalBreaksLabel),
                                  Text(weeklyReport.totalBreakDuration
                                      .toString()
                                      .split('.')
                                      .first),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(l10n.workdaysCountLabel),
                                  Text('${weeklyReport.workDays}'),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(l10n.avgWorkPerDayLabel),
                                  Text(weeklyReport.averageWorkDuration
                                      .toString()
                                      .split('.')
                                      .first),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(l10n.overtimeColonLabel,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold)),
                                  Text(
                                    _formatDuration(weeklyOvertime),
                                    style: TextStyle(
                                        color: weeklyOvertime.isNegative
                                            ? Colors.red
                                            : Colors.green,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(l10n.dailyWorkTimeLabel,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      // Netto je Tag (#551); Summe = Gesamte Arbeitszeit.
                      ...weeklyReport.dailyNetWork.entries.map((entry) {
                        final date = entry.key;
                        final duration = entry.value;
                        return GestureDetector(
                          onTap: () {
                            reportsNotifier.selectDate(date);
                            _showDayEntriesBottomSheet(context, ref, date);
                          },
                          child: Card(
                            child: ListTile(
                              title: Text(DateFormat.EEEE(locale).format(date)),
                              subtitle:
                                  Text(DateFormat.yMMMd(locale).format(date)),
                              trailing: Text(_formatDayNet(duration)),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
              ],
            ),
          ));
        },
        loading: () => const LoadingIndicator(),
        error: (_, __) => const _SettingsLoadError());
  }
}

/// Netto eines Berichtstags (#551) wie die Web-Zeilen: ≤ 0 (z. B. ein noch
/// offener Eintrag mit abgeschlossener Pause) als „—“, sonst `h:mm:ss`. Der
/// Wert zählt in „Gesamte Arbeitszeit“ trotzdem mit (Backend-Regel).
String _formatDayNet(Duration net) =>
    net > Duration.zero ? net.toString().split('.').first : '—';

void _showDayEntriesBottomSheet(
    BuildContext context, WidgetRef ref, DateTime date) {
  ref.read(reportsViewModelProvider.notifier).selectDate(date);
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => DayEntriesBottomSheet(date: date),
  );
}

/// Sucht innerhalb von [month] den ersten Tag, dessen Kalenderwoche
/// [weekNumber] entspricht (siehe #258 - Klick auf Kalenderwoche im
/// Monatsbericht → Wochenbericht).
DateTime? _firstDateInMonthForWeek(DateTime month, int weekNumber) {
  final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
  for (var day = 1; day <= daysInMonth; day++) {
    final date = DateTime(month.year, month.month, day);
    if (isoWeekNumber(date) == weekNumber) return date;
  }
  return null;
}

/// Navigiert vom Monatsbericht zum Wochenbericht der angetippten
/// Kalenderwoche (#258).
void _navigateToWeek(WidgetRef ref,
    {required DateTime month, required int weekNumber}) {
  final date = _firstDateInMonthForWeek(month, weekNumber) ?? month;
  ref.read(reportsViewModelProvider.notifier).selectDate(date);
  ref.read(pendingReportTabIndexProvider.notifier).state = 1;
}

/// Navigiert vom Jahresbericht zum Monatsbericht des angetippten Monats
/// (#258).
void _navigateToMonth(WidgetRef ref, {required int year, required int month}) {
  ref
      .read(reportsViewModelProvider.notifier)
      .onMonthChanged(DateTime(year, month, 1));
  ref.read(pendingReportTabIndexProvider.notifier).state = 2;
}

final _pdfReportService = PdfReportService();

/// Fehler eines PDF-Exports (#582): ins Log ohne Ausnahmetext (erwartbare
/// Netzwerkfehler nur `logger.i`), dem Nutzer eine verständliche Meldung
/// („Keine Verbindung …“ bzw. `pdfExportFailed`) statt des Fehlertexts.
void _showPdfExportError(ScaffoldMessengerState messenger,
    AppLocalizations l10n, String what, Object error, StackTrace stackTrace,
    {required bool show}) {
  logUserFacingError('[PDF-Export] $what fehlgeschlagen', error, stackTrace);
  if (!show) return;
  messenger.showSnackBar(
    errorSnackBar(messenger.context,
        userErrorMessage(l10n, error, general: l10n.pdfExportFailed)),
  );
}

Future<void> _exportWeeklyReportPdf({
  required BuildContext context,
  required PdfReportService service,
  required DateTime startOfWeek,
  required DateTime endOfWeek,
  required int weekNumber,
  required WeeklyReportState weeklyReport,
  Map<DateTime, List<String>> dailyLocations = const {},
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  try {
    await service.exportWeeklyReport(
      l10n: l10n,
      locale: locale,
      startOfWeek: startOfWeek,
      endOfWeek: endOfWeek,
      weekNumber: weekNumber,
      workDays: weeklyReport.workDays,
      // Dieselben Werte wie die Anzeige (#535): netto und Überstunden aus dem
      // Wochenbericht.
      totalWorkDuration: weeklyReport.totalNetWorkDuration,
      totalBreakDuration: weeklyReport.totalBreakDuration,
      averageWorkDuration: weeklyReport.averageWorkDuration,
      overtime: weeklyReport.overtime,
      // Netto je Tag wie die Anzeige (#551).
      dailyWork: weeklyReport.dailyNetWork,
      // Arbeitsorte der geladenen Einträge (#526), nur Anzeige.
      dailyLocations: dailyLocations,
    );
  } catch (e, st) {
    _showPdfExportError(messenger, l10n, 'Wochenbericht', e, st,
        show: context.mounted);
  }
}

Future<void> _exportMonthlyReportPdf({
  required BuildContext context,
  required PdfReportService service,
  required DateTime month,
  required MonthlyReportState monthlyReport,
  Map<DateTime, List<String>> dailyLocations = const {},
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  try {
    await service.exportMonthlyReport(
      l10n: l10n,
      locale: locale,
      month: month,
      workDays: monthlyReport.workDays,
      // Dieselben Werte wie die Anzeige (#535): netto und Überstunden aus dem
      // Monatsbericht.
      totalWorkDuration: monthlyReport.totalNetWorkDuration,
      totalBreakDuration: monthlyReport.totalBreakDuration,
      averageWorkDuration: monthlyReport.averageWorkDuration,
      avgWorkDurationPerWeek: monthlyReport.avgWorkDurationPerWeek,
      monthlyOvertime: monthlyReport.overtime,
      totalOvertime: monthlyReport.totalOvertime,
      // Netto je Woche und Tag wie die Anzeige (#551).
      weeklyWork: monthlyReport.weeklyNetWork,
      dailyWork: monthlyReport.dailyNetWork,
      // Arbeitsorte der geladenen Einträge (#526), nur Anzeige.
      dailyLocations: dailyLocations,
    );
  } catch (e, st) {
    _showPdfExportError(messenger, l10n, 'Monatsbericht', e, st,
        show: context.mounted);
  }
}

/// Exportiert den Jahresbericht als PDF (siehe #256 - fehlte bisher im
/// Gegensatz zu Wochen-/Monatsbericht).
Future<void> _exportYearlyReportPdf({
  required BuildContext context,
  required YearlyReportState yearlyReport,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  try {
    await _pdfReportService.exportYearlyReport(
      l10n: l10n,
      year: yearlyReport.year,
      totalWorkDays: yearlyReport.totalWorkDays,
      totalVacationDays: yearlyReport.totalVacationDays,
      totalSickDays: yearlyReport.totalSickDays,
      totalHolidayDays: yearlyReport.totalHolidayDays,
      totalNetWorkDuration: yearlyReport.totalNetWorkDuration,
      totalOvertime: yearlyReport.totalOvertime,
      months: [
        for (final m in yearlyReport.months)
          (
            DateFormat.MMMM(locale)
                .format(DateTime(yearlyReport.year, m.month)),
            m.netWorkDuration,
            m.overtime,
            m.workDays,
          ),
      ],
    );
  } catch (e, st) {
    _showPdfExportError(messenger, l10n, 'Jahresbericht', e, st,
        show: context.mounted);
  }
}

/// Exportiert die Home-Office-Auswertung eines Monats als PDF (siehe #282).
/// Die Werte kommen aus `analyticsRepositoryProvider` (#537, #598) vom
/// Backend (`months[]` und `homeOfficeDates` des Monats).
Future<void> _exportHomeOfficeMonthPdf({
  required BuildContext context,
  required WidgetRef ref,
  required DateTime month,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  final repository = ref.read(analyticsRepositoryProvider);
  final service = ref.read(pdfReportServiceProvider);
  try {
    final result = await repository.homeOfficeMonth(month.year, month.month);
    await service.exportHomeOfficeReport(
      l10n: l10n,
      locale: locale,
      periodLabel: DateFormat.yMMMM(locale).format(month),
      fileSuffix: DateFormat('yyyy-MM').format(month),
      homeOfficeDays: result.counts.homeOfficeDays,
      officeDays: result.counts.officeDays,
      totalWorkDays: result.counts.totalDays,
      ratio: result.counts.ratio,
      homeOfficeDates: result.dates,
    );
  } catch (e, st) {
    _showPdfExportError(messenger, l10n, 'Home-Office-Auswertung', e, st,
        show: context.mounted);
  }
}

/// Exportiert die Home-Office-Auswertung eines Jahres als PDF (siehe #282).
/// Ein Aufruf ans Backend (#537).
Future<void> _exportHomeOfficeYearPdf({
  required BuildContext context,
  required WidgetRef ref,
  required int year,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  final repository = ref.read(analyticsRepositoryProvider);
  final service = ref.read(pdfReportServiceProvider);
  try {
    final report = await repository.homeOfficeYear(year);
    await service.exportHomeOfficeReport(
      l10n: l10n,
      locale: locale,
      periodLabel: '$year',
      fileSuffix: '$year',
      homeOfficeDays: report.total.homeOfficeDays,
      officeDays: report.total.officeDays,
      totalWorkDays: report.total.totalDays,
      ratio: report.total.ratio,
      perMonth: [
        for (var m = 1; m <= 12; m++)
          (
            DateFormat.MMMM(locale).format(DateTime(year, m)),
            report.month(m).homeOfficeDays,
            report.month(m).officeDays,
            report.month(m).ratio,
          ),
      ],
    );
  } catch (e, st) {
    _showPdfExportError(messenger, l10n, 'Home-Office-Auswertung', e, st,
        show: context.mounted);
  }
}

/// Exportiert die Urlaubs- und Krankheitsauswertung eines Jahres als PDF
/// (#284). Lädt die Werte frisch vom Backend (gewähltes Jahr, aktives
/// Profil); die App rechnet nichts nach. Scheitert das Laden, gibt es kein
/// PDF, sondern die Snackbar `pdfExportFailed`. „Heute“ (Erstellungsdatum,
/// laufendes Jahr) kommt aus `todayProvider`.
Future<void> _exportLeaveReportPdf({
  required BuildContext context,
  required WidgetRef ref,
  required int year,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  final api = ref.read(apiClientProvider);
  final profileId = ref.read(activeWorkProfileIdProvider);
  final today = ref.read(todayProvider);
  final service = ref.read(pdfReportServiceProvider);
  try {
    final profileName = await _exportProfileName(ref, profileId);
    final report = await api.getYearlyLeaveReport(year, profileId: profileId);
    await service.exportLeaveReport(
      l10n: l10n,
      locale: locale,
      report: report,
      isCurrentYear: year == today.year,
      createdOn: today,
      profileName: profileName,
    );
  } catch (e, st) {
    // Verbindungsabbruch/abgemeldet ist kein App-Fehler (#506, #522).
    _showPdfExportError(messenger, l10n, 'Urlaubsauswertung', e, st,
        show: context.mounted);
  }
}

const _profileNameTimeout = Duration(seconds: 3);

/// Name des aktiven Arbeitszeit-Profils für die PDF-Kopfzeile, `null` beim
/// Standard-Profil. Ist die Profil-Liste nicht (rechtzeitig) ladbar, entfällt
/// die Zeile; das PDF entsteht trotzdem. Das Zeitlimit ist nötig, weil
/// Riverpod einen fehlgeschlagenen Provider mehrfach neu versucht und `.future`
/// so lange wartet.
Future<String?> _exportProfileName(WidgetRef ref, String? profileId) async {
  if (profileId == null || profileId == WorkProfileEntity.defaultProfileId) {
    return null;
  }
  // Hält den (autoDispose-)Provider während des Wartens am Leben.
  final sub = ref.listenManual(workProfilesProvider, (_, __) {});
  try {
    final profiles = ref.read(workProfilesProvider).value ??
        await ref
            .read(workProfilesProvider.future)
            .timeout(_profileNameTimeout);
    for (final p in profiles) {
      if (p.id == profileId) return p.name;
    }
    return null;
  } catch (e) {
    logger.i('[PDF-Export] Profilname nicht ladbar: ${errorLabel(e)}');
    return null;
  } finally {
    sub.close();
  }
}

class MonthlyReportView extends ConsumerWidget {
  const MonthlyReportView({super.key});

  String _formatDuration(Duration duration) {
    final bool isNegative = duration.isNegative;
    final Duration absDuration = duration.abs();
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(absDuration.inHours);
    final minutes = twoDigits(absDuration.inMinutes.remainder(60));
    final sign = isNegative ? '-' : '+';
    return '$sign$hours:$minutes';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authStateProvider);
    final user = authState.asData?.value;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();

    // 1. Nicht eingeloggt: Nur Anmelde-Aufforderung
    if (user == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(l10n.loginRequiredMonthly),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                ref.read(pendingReportTabIndexProvider.notifier).state = 2;
                Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (context) => const LoginPage(returnToIndex: 1)),
                );
              },
              child: Text(l10n.loginButton),
            ),
          ],
        ),
      );
    }

    // 2. Eingeloggt: Prüfe Premium-Status
    final isPremium = ref.watch(isPremiumProvider);

    if (!isPremium) {
      return PremiumBlurGate(
        featureTitle: l10n.monthlyReportsFeatureTitle,
        featureText: l10n.monthlyReportsFeatureText,
        onUpgrade: kIsWeb
            ? null
            : () {
                if (context.mounted) showPaywall(context);
              },
        child: const _MonthlyReportPlaceholder(),
      );
    }

    // 3. Eingeloggt & Premium: Zeige Bericht
    final reportsState = ref.watch(reportsViewModelProvider);
    final reportsNotifier = ref.read(reportsViewModelProvider.notifier);

    if (reportsState.isLoading) {
      return const LoadingIndicator();
    }

    final monthlyReport = reportsState.monthlyReportState;
    final overtimeFreshness = reportsState.overtimeFreshness;
    final unknownTotal = overtimeFreshness == OvertimeFreshness.unknown;
    // „Gesamt-Überstunden“ = Gleitzeit-Saldo; ohne Netz der zuletzt bekannte
    // Stand mit Hinweis, unbekannt als Strich (#573).
    final totalOvertimeStyle = TextStyle(
        color:
            monthlyReport.totalOvertime.isNegative ? Colors.red : Colors.green,
        fontWeight: FontWeight.bold);
    final Widget totalOvertimeValue = unknownTotal
        ? const UnknownOvertimeValue(
            style: TextStyle(fontWeight: FontWeight.bold))
        : Text(_formatDuration(monthlyReport.totalOvertime),
            style: totalOvertimeStyle);
    final totalOvertimeRow = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(l10n.totalOvertimeColonLabel,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            totalOvertimeValue,
          ],
        ),
        OvertimeFreshnessHint(
            freshness: overtimeFreshness, alignment: MainAxisAlignment.end),
      ],
    );
    final selectedMonth =
        reportsState.selectedMonth ?? ref.read<DateTime>(todayProvider);
    final month = DateFormat.yMMMM(locale)
        .format(DateTime(selectedMonth.year, selectedMonth.month));

    final settingsValue = ref.watch(settingsViewModelProvider);
    return settingsValue.when(
      data: (_) {
        if (reportsState.loadFailure != ReportsLoadFailure.none) {
          // Ohne Einträge ist nur der Gleitzeit-Saldo bekannt (#573).
          return _ReportsLoadFailureView(
            failure: reportsState.loadFailure,
            footer: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: totalOvertimeRow,
              ),
            ),
          );
        }
        // Überstunden und Arbeitszeit kommen aus dem Monatsbericht des
        // ViewModels (angemeldet vom Backend), die Oberfläche rechnet nicht
        // selbst (#535).
        final Duration monthlyOvertime = monthlyReport.overtime;

        // Baue children explizit in einer Liste auf, um Verschachtelungs-/Parserprobleme zu vermeiden
        final List<Widget> monthChildren = [];

        // Header-Row (Monatsnavigation)
        monthChildren.add(Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left),
              onPressed: () => reportsNotifier.onMonthChanged(
                  DateTime(selectedMonth.year, selectedMonth.month - 1, 1)),
              tooltip: l10n.previousMonthTooltip,
            ),
            Expanded(
              child: Text(
                month,
                style: Theme.of(context).textTheme.titleLarge,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              onPressed: () => reportsNotifier.onMonthChanged(
                  DateTime(selectedMonth.year, selectedMonth.month + 1, 1)),
              tooltip: l10n.nextMonthTooltip,
            ),
          ],
        ));

        // Aktionszeile wie im Wochen-Tab: beide Buttons nebeneinander (#535).
        monthChildren.add(ReportActionRow(actions: [
          ReportAction(
            icon: Icons.picture_as_pdf_outlined,
            label: l10n.exportPdfShortButton,
            fullLabel: l10n.exportAsPdfButton,
            onPressed: () => _exportMonthlyReportPdf(
              context: context,
              service: ref.read(pdfReportServiceProvider),
              month: DateTime(selectedMonth.year, selectedMonth.month),
              monthlyReport: monthlyReport,
              dailyLocations: reportsState.workLocationDays,
            ),
          ),
          ReportAction(
            icon: Icons.home_work_outlined,
            label: l10n.exportHomeOfficePdfShortButton,
            fullLabel: l10n.exportHomeOfficePdfButton,
            onPressed: () => _exportHomeOfficeMonthPdf(
              context: context,
              ref: ref,
              month: DateTime(selectedMonth.year, selectedMonth.month),
            ),
          ),
        ]));

        monthChildren.add(const SizedBox(height: 8));

        if (monthlyReport.workDays == 0) {
          monthChildren.add(Center(child: Text(l10n.noDataForMonth)));
        } else {
          // Statistikkarte
          monthChildren.add(Card(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10n.totalWorkTimeLabel,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text(
                          monthlyReport.totalNetWorkDuration
                              .toString()
                              .split('.')
                              .first,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10n.totalBreaksLabel),
                      Text(monthlyReport.totalBreakDuration
                          .toString()
                          .split('.')
                          .first),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10n.workdaysCountLabel),
                      Text('${monthlyReport.workDays}'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10n.avgWorkPerDayLabel),
                      Text(monthlyReport.averageWorkDuration
                          .toString()
                          .split('.')
                          .first),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Flexible: auf 320 px lief die englische Zeile
                      // „Avg. work time per week:“ knapp über (#531).
                      Flexible(child: Text(l10n.avgWorkPerWeekLabel)),
                      Text(monthlyReport.avgWorkDurationPerWeek
                          .toString()
                          .split('.')
                          .first),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10n.monthlyOvertimeLabel,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text(_formatDuration(monthlyOvertime),
                          style: TextStyle(
                              color: monthlyOvertime.isNegative
                                  ? Colors.red
                                  : Colors.green,
                              fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  totalOvertimeRow,
                ],
              ),
            ),
          ));

          monthChildren.add(const SizedBox(height: 24));
          monthChildren.add(Text(l10n.weekOverviewTitle,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)));
          monthChildren.add(const SizedBox(height: 8));

          // Wochenzeilen netto (#551), nur Tage des Monats.
          for (final entry in monthlyReport.weeklyNetWork.entries) {
            final weekNumber = entry.key;
            final duration = entry.value;
            monthChildren.add(Card(
              margin: const EdgeInsets.symmetric(vertical: 4.0),
              child: ListTile(
                title: Text(l10n.calendarWeekLabel(weekNumber)),
                trailing: Text(duration.toString().split('.').first),
                onTap: () => _navigateToWeek(ref,
                    month: selectedMonth, weekNumber: weekNumber),
              ),
            ));
          }

          monthChildren.add(const SizedBox(height: 24));
          monthChildren.add(Text(l10n.dayOverviewTitle,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)));
          monthChildren.add(const SizedBox(height: 8));

          // Tageszeilen netto (#551); Summe = Gesamte Arbeitszeit.
          for (final entry in monthlyReport.dailyNetWork.entries) {
            final date = entry.key;
            final duration = entry.value;
            monthChildren.add(
              GestureDetector(
                onTap: () {
                  _showDayEntriesBottomSheet(context, ref, date);
                },
                child: Card(
                  margin: const EdgeInsets.symmetric(vertical: 4.0),
                  child: ListTile(
                    title: Text(DateFormat.EEEE(locale).format(date)),
                    subtitle: Text(DateFormat.yMMMd(locale).format(date)),
                    trailing: Text(_formatDayNet(duration)),
                  ),
                ),
              ),
            );
          }
        }

        return ResponsiveCenter(
          child: ListView(
            padding: const EdgeInsets.all(16.0),
            children: monthChildren,
          ),
        );
      },
      loading: () => const LoadingIndicator(),
      error: (_, __) => const _SettingsLoadError(),
    );
  }
}

/// Jahresbericht (Premium, siehe #136): Monatsvergleich, Gesamtüberstunden
/// sowie Urlaubs-/Kranktage über ein Kalenderjahr.
class YearlyReportView extends ConsumerStatefulWidget {
  const YearlyReportView({super.key});

  @override
  ConsumerState<YearlyReportView> createState() => _YearlyReportViewState();
}

class _YearlyReportViewState extends ConsumerState<YearlyReportView> {
  // TabBarView baut alle Tabs sofort auf - der Ladevorgang wird daher nicht
  // in initState() ausgelöst, sondern erst wenn der Bericht tatsächlich
  // sichtbar wäre (eingeloggt + Premium). Vermeidet unnötige
  // Firestore-/API-Reads für Nutzer ohne Zugriff auf diesen Tab und lädt
  // auch nach, falls ein Premium-Upgrade erst während der Session passiert.
  bool _loadTriggered = false;

  void _loadIfNeeded() {
    if (_loadTriggered) return;
    _loadTriggered = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(yearlyReportViewModelProvider.notifier)
          .loadYear(ref.read(todayProvider).year);
    });
  }

  String _formatDuration(Duration duration) {
    final bool isNegative = duration.isNegative;
    final Duration absDuration = duration.abs();
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(absDuration.inHours);
    final minutes = twoDigits(absDuration.inMinutes.remainder(60));
    final sign = isNegative ? '-' : '+';
    return '$sign$hours:$minutes';
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authStateProvider);
    final user = authState.asData?.value;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();

    // 1. Nicht eingeloggt: Nur Anmelde-Aufforderung
    if (user == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(l10n.loginRequiredYearly),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                ref.read(pendingReportTabIndexProvider.notifier).state = 3;
                Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (context) => const LoginPage(returnToIndex: 1)),
                );
              },
              child: Text(l10n.loginButton),
            ),
          ],
        ),
      );
    }

    // 2. Eingeloggt: Prüfe Premium-Status
    final isPremium = ref.watch(isPremiumProvider);

    if (!isPremium) {
      return PremiumBlurGate(
        featureTitle: l10n.yearlyReportsFeatureTitle,
        featureText: l10n.yearlyReportsFeatureText,
        onUpgrade: kIsWeb
            ? null
            : () {
                if (context.mounted) showPaywall(context);
              },
        child: const _MonthlyReportPlaceholder(),
      );
    }

    // 3. Eingeloggt & Premium: Zeige Bericht
    _loadIfNeeded();
    final yearlyState = ref.watch(yearlyReportViewModelProvider);
    final yearlyNotifier = ref.read(yearlyReportViewModelProvider.notifier);

    if (yearlyState.isLoading) {
      return const LoadingIndicator();
    }

    final monthNames = List.generate(
        12, (i) => DateFormat.MMMM(locale).format(DateTime(2024, i + 1)));

    // Jahresvergleich mit dem Vorjahr (#530): eigene Karte mit eigenem Lade-,
    // Fehler- und Leerzustand; der Tab ist schon hinter Anmeldung + Premium.
    const comparisonCard =
        YearlyComparisonCard(key: ValueKey('yearlyComparisonCard'));

    return ResponsiveCenter(
      child: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          // Jahresnavigation
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: () => yearlyNotifier.loadYear(yearlyState.year - 1),
                tooltip: l10n.previousYearTooltip,
              ),
              Expanded(
                child: Text(
                  '${yearlyState.year}',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: () => yearlyNotifier.loadYear(yearlyState.year + 1),
                tooltip: l10n.nextYearTooltip,
              ),
            ],
          ),
          if (!yearlyState.hasError)
            // Drei PDF-Auswertungen (#284): ein Button mit Menü statt einer
            // umbrechenden Button-Zeile.
            Align(
              alignment: Alignment.centerRight,
              child: ReportExportMenu(
                key: const ValueKey('yearlyExportMenu'),
                label: l10n.exportPdfShortButton,
                tooltip: l10n.exportPdfMenuTooltip,
                items: [
                  ReportExportMenuItem(
                    icon: Icons.picture_as_pdf_outlined,
                    label: l10n.exportYearlyReportPdfButton,
                    onSelected: () => _exportYearlyReportPdf(
                      context: context,
                      yearlyReport: yearlyState,
                    ),
                  ),
                  ReportExportMenuItem(
                    icon: Icons.home_work_outlined,
                    label: l10n.exportHomeOfficePdfButton,
                    onSelected: () => _exportHomeOfficeYearPdf(
                      context: context,
                      ref: ref,
                      year: yearlyState.year,
                    ),
                  ),
                  ReportExportMenuItem(
                    icon: Icons.event_busy_outlined,
                    label: l10n.exportLeaveReportPdfButton,
                    onSelected: () => _exportLeaveReportPdf(
                      context: context,
                      ref: ref,
                      year: yearlyState.year,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          if (yearlyState.hasError) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Icon(Icons.error_outline,
                        color: Theme.of(context).colorScheme.error),
                    const SizedBox(height: 8),
                    Text(l10n.yearlyReportLoadError,
                        textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () =>
                          yearlyNotifier.loadYear(yearlyState.year),
                      icon: const Icon(Icons.refresh),
                      label: Text(l10n.retryButton),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            comparisonCard,
          ] else if (yearlyState.totalWorkDays == 0 &&
              yearlyState.totalVacationDays == 0 &&
              yearlyState.totalSickDays == 0) ...[
            Center(child: Text(l10n.noDataForYear)),
            const SizedBox(height: 16),
            comparisonCard,
          ] else ...[
            // Statistikkarte
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(l10n.totalWorkTimeLabel,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        Text(
                            yearlyState.totalNetWorkDuration
                                .toString()
                                .split('.')
                                .first,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(l10n.workdaysCountLabel),
                        Text('${yearlyState.totalWorkDays}'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(l10n.vacationDaysLabel),
                        Text('${yearlyState.totalVacationDays}'),
                      ],
                    ),
                    YearlyLeaveRows(year: yearlyState.year),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(l10n.sickDaysLabel),
                        Text('${yearlyState.totalSickDays}'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(l10n.holidaysLabel),
                        Text('${yearlyState.totalHolidayDays}'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(l10n.totalOvertimeColonLabel,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        Text(
                          _formatDuration(yearlyState.totalOvertime),
                          style: TextStyle(
                              color: yearlyState.totalOvertime.isNegative
                                  ? Colors.red
                                  : Colors.green,
                              fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            comparisonCard,
            const SizedBox(height: 24),
            Text(l10n.monthOverviewTitle,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            const SizedBox(height: 8),
            for (final monthSummary in yearlyState.months)
              // Die Monatswerte des Backends (#530) enthalten keine Urlaubs-/
              // Kranktage je Monat; ein Monat nur mit Abwesenheit hat dort
              // aber Arbeitszeit (Tagessoll) und bleibt so sichtbar.
              if (monthSummary.workDays > 0 ||
                  monthSummary.vacationDays > 0 ||
                  monthSummary.sickDays > 0 ||
                  monthSummary.holidayDays > 0 ||
                  monthSummary.netWorkDuration != Duration.zero ||
                  monthSummary.overtime != Duration.zero)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 4.0),
                  child: ListTile(
                    title: Text(monthNames[monthSummary.month - 1]),
                    subtitle: Text(l10n.workdaysCountInline(
                        monthSummary.workDays,
                        monthSummary.netWorkDuration
                            .toString()
                            .split('.')
                            .first)),
                    trailing: Text(
                      _formatDuration(monthSummary.overtime),
                      style: TextStyle(
                          color: monthSummary.overtime.isNegative
                              ? Colors.red
                              : Colors.green),
                    ),
                    onTap: () => _navigateToMonth(ref,
                        year: yearlyState.year, month: monthSummary.month),
                  ),
                ),
          ],
        ],
      ),
    );
  }
}

/// Zeigt automatisch erkannte Muster in der Arbeitszeit: Wochentags-Analyse,
/// Burnout-Indikator und Produktivitäts-Heatmap nach Startzeit (siehe #134).
class InsightsView extends ConsumerStatefulWidget {
  const InsightsView({super.key});

  @override
  ConsumerState<InsightsView> createState() => _InsightsViewState();
}

class _InsightsViewState extends ConsumerState<InsightsView> {
  // Siehe _YearlyReportViewState: TabBarView baut alle Tabs sofort auf, der
  // Ladevorgang wird daher erst ausgelöst, wenn der Tab tatsächlich sichtbar
  // wäre (eingeloggt + Premium). `ensureLoaded` lädt nur einmal je Aufbau des
  // ViewModels; nach einem Login-/Profilwechsel (#537) fordert die sichtbare
  // Ansicht so neu an.
  void _loadIfNeeded() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(insightsViewModelProvider.notifier).ensureLoaded();
    });
  }

  String _formatSignedDuration(Duration duration) {
    final isNegative = duration.isNegative;
    final abs = duration.abs();
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(abs.inHours);
    final minutes = twoDigits(abs.inMinutes.remainder(60));
    return '${isNegative ? '-' : '+'}$hours:$minutes';
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authStateProvider);
    final user = authState.asData?.value;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();

    if (user == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(l10n.loginRequiredInsights),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                ref.read(pendingReportTabIndexProvider.notifier).state = 4;
                Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (context) => const LoginPage(returnToIndex: 1)),
                );
              },
              child: Text(l10n.loginButton),
            ),
          ],
        ),
      );
    }

    final isPremium = ref.watch(isPremiumProvider);

    if (!isPremium) {
      return PremiumBlurGate(
        featureTitle: l10n.insightsFeatureTitle,
        featureText: l10n.insightsFeatureText,
        onUpgrade: kIsWeb
            ? null
            : () {
                if (context.mounted) showPaywall(context);
              },
        child: const _MonthlyReportPlaceholder(),
      );
    }

    _loadIfNeeded();
    final insightsState = ref.watch(insightsViewModelProvider);

    // Trend (#531) steht oben, vor den vorhandenen Insights, und hat eigene
    // Lade-/Fehler-/Leerzustände; die Insights darunter unverändert.
    return ResponsiveCenter(
      child: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          const TrendSection(),
          const SizedBox(height: 24),
          if (insightsState.isLoading)
            const Padding(
              padding: EdgeInsets.all(24.0),
              child: LoadingIndicator(),
            )
          else if (insightsState.loadFailure != ReportsLoadFailure.none)
            // Ladefehler (#537): Hinweis mit „Erneut versuchen“ statt leerer
            // Werte, kein Offline-Ersatz.
            LoadFailureNotice(
              key: const ValueKey('insightsLoadFailure'),
              offline: insightsState.loadFailure == ReportsLoadFailure.offline,
              message: insightsState.loadFailure == ReportsLoadFailure.offline
                  ? l10n.reportsOfflineText
                  : l10n.reportsLoadErrorText,
              onRetry: () =>
                  ref.read(insightsViewModelProvider.notifier).retry(),
            )
          else if (insightsState.hasNoData)
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Text(
                l10n.notEnoughDataInsights,
                textAlign: TextAlign.center,
              ),
            )
          else
            ..._insightSections(context, l10n, locale, insightsState),
        ],
      ),
    );
  }

  List<Widget> _insightSections(BuildContext context, AppLocalizations l10n,
      String locale, InsightsState insightsState) {
    return [
      if (insightsState.burnoutStatus.isWarning)
        Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded,
                    color: Theme.of(context).colorScheme.onErrorContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.burnoutWarning(
                        '${insightsState.burnoutStatus.currentStreak}'),
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer),
                  ),
                ),
              ],
            ),
          ),
        ),
      if (insightsState.burnoutStatus.isWarning) const SizedBox(height: 16),
      if (insightsState.weekdayAverages.isNotEmpty) ...[
        _InsightSectionHeader(
          title: l10n.weekdayAnalysisTitle,
          explanation: l10n.weekdayAnalysisExplanation,
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              for (final weekdayAverage in insightsState.weekdayAverages)
                ListTile(
                  title:
                      Text(weekdayShortLabel(weekdayAverage.weekday, locale)),
                  subtitle: Text(l10n.avgWorkTimeWithCount(
                      weekdayAverage.averageWorkDuration
                          .toString()
                          .split('.')
                          .first,
                      weekdayAverage.sampleCount)),
                  trailing: Text(
                    _formatSignedDuration(
                        weekdayAverage.deviationFromOverallAverage),
                    style: TextStyle(
                      color:
                          weekdayAverage.deviationFromOverallAverage.isNegative
                              ? Colors.blue
                              : Colors.orange,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
      if (insightsState.heatmap.isNotEmpty) ...[
        _InsightSectionHeader(
          title: l10n.productivityHeatmapTitle,
          explanation: l10n.productivityHeatmapExplanation,
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              for (final bucket in insightsState.heatmap)
                ListTile(
                  title: Text(l10n.startHourLabel(
                      bucket.startHour.toString().padLeft(2, '0'))),
                  subtitle: Text(l10n.sampleCountLabel(bucket.sampleCount)),
                  trailing: Text(
                    _formatSignedDuration(bucket.averageOvertime),
                    style: TextStyle(
                      color: bucket.averageOvertime.isNegative
                          ? Colors.red
                          : Colors.green,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ];
  }
}

/// Überschrift einer Insights-Sektion mit Info-Icon, das per Tooltip erklärt,
/// was die Zahlen darunter bedeuten und wie sie zustande kommen (siehe #259 -
/// Insights waren bisher ohne jede Erläuterung).
class _InsightSectionHeader extends StatelessWidget {
  final String title;
  final String explanation;

  const _InsightSectionHeader({required this.title, required this.explanation});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // Flexible: lange Titel brechen um statt überzulaufen (#531).
        Flexible(
          child: Text(title,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        ),
        const SizedBox(width: 4),
        Tooltip(
          message: explanation,
          triggerMode: TooltipTriggerMode.tap,
          showDuration: const Duration(seconds: 8),
          child: Icon(Icons.info_outline,
              size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _Calendar extends ConsumerStatefulWidget {
  final DateTime selectedDate;
  final ValueChanged<DateTime> onDateSelected;
  final VoidCallback? onPreviousMonthTapped;
  final VoidCallback? onNextMonthTapped;
  final Set<int>? daysWithEntries;

  /// Tage des angezeigten Monats mit Home-Office-Markierung (#277).
  final Set<int> homeOfficeDays;

  const _Calendar({
    required this.selectedDate,
    required this.onDateSelected,
    this.onPreviousMonthTapped,
    this.onNextMonthTapped,
    this.daysWithEntries,
    this.homeOfficeDays = const {},
  });

  @override
  ConsumerState<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends ConsumerState<_Calendar> {
  DateTime? _dragStartDate; // Tracks where drag started
  DateTime? _dragEndDate; // Tracks current drag position
  bool _isDragging = false;
  final GlobalKey _gridKey = GlobalKey();

  int _getDaysInMonth(int year, int month) {
    return DateTime(year, month + 1, 0).day;
  }

  int _getFirstDayOffset(int year, int month) {
    int weekday = DateTime(year, month, 1).weekday;
    return weekday - 1;
  }

  /// Prüft, ob ein bestimmtes Datum ein konfigurierter Arbeitstag ist.
  /// Wochentag: 1 = Montag, 7 = Sonntag (siehe #217).
  bool _isWorkday(DateTime date, List<int> workdays) {
    return workdays.contains(date.weekday);
  }

  void _selectDateRange(
      DateTime startDate, DateTime endDate, List<int> workdays) {
    final reportsNotifier = ref.read(reportsViewModelProvider.notifier);

    // Clear previous selection and select all workdays in range
    reportsNotifier.clearDateSelection();

    for (final day in datesInRange(startDate, endDate)) {
      if (_isWorkday(day, workdays)) {
        reportsNotifier.addDateToSelection(day);
      }
    }
  }

  /// Berechnet das Datum anhand einer globalen Bildschirm-Position innerhalb des Kalender-Grids.
  DateTime? _getDateFromGlobalPosition(Offset globalPosition) {
    final RenderBox? renderBox =
        _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return null;

    final localPosition = renderBox.globalToLocal(globalPosition);
    final gridSize = renderBox.size;

    // Außerhalb des Grids → kein Datum
    if (localPosition.dx < 0 ||
        localPosition.dy < 0 ||
        localPosition.dx > gridSize.width ||
        localPosition.dy > gridSize.height) {
      return null;
    }

    // crossAxisCount: 7, childAspectRatio: 1.0 → quadratische Zellen
    final cellWidth = gridSize.width / 7;
    final col = (localPosition.dx / cellWidth).floor().clamp(0, 6);
    final row = (localPosition.dy / cellWidth).floor();

    final gridIndex = row * 7 + col;
    final firstDayOffset = _getFirstDayOffset(
      widget.selectedDate.year,
      widget.selectedDate.month,
    );

    if (gridIndex < firstDayOffset) return null;

    final day = gridIndex - firstDayOffset + 1;
    final daysInMonth = _getDaysInMonth(
      widget.selectedDate.year,
      widget.selectedDate.month,
    );

    if (day < 1 || day > daysInMonth) return null;

    return DateTime(widget.selectedDate.year, widget.selectedDate.month, day);
  }

  void _startDragAt(Offset globalPosition, List<int> workdays) {
    final date = _getDateFromGlobalPosition(globalPosition);
    if (date == null || !_isWorkday(date, workdays)) return;

    final reportsNotifier = ref.read(reportsViewModelProvider.notifier);
    setState(() {
      _dragStartDate = date;
      _dragEndDate = date;
      _isDragging = true;
    });
    reportsNotifier.clearDateSelection();
    reportsNotifier.addDateToSelection(date);
  }

  void _updateDragAt(Offset globalPosition, List<int> workdays) {
    if (!_isDragging || _dragStartDate == null) return;
    final date = _getDateFromGlobalPosition(globalPosition);
    if (date == null) return;
    if (!DateUtils.isSameDay(date, _dragEndDate)) {
      setState(() => _dragEndDate = date);
      _selectDateRange(_dragStartDate!, date, workdays);
    }
  }

  void _endDrag(List<int> workdays) {
    if (_dragStartDate != null && _dragEndDate != null) {
      _selectDateRange(_dragStartDate!, _dragEndDate!, workdays);
    }
    setState(() {
      _dragStartDate = null;
      _dragEndDate = null;
      _isDragging = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reportsState = ref.watch(reportsViewModelProvider);
    final reportsNotifier = ref.read(reportsViewModelProvider.notifier);
    final settingsState = ref.watch(settingsViewModelProvider);
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();

    // Hole die konfigurierten Arbeitstage aus den Settings (default Mo-Fr)
    final workdays = settingsState.whenData((s) => s.settings.workdays).value ??
        const [1, 2, 3, 4, 5];

    // Feiertage des angezeigten Monats/Jahres für das gewählte Bundesland (#222).
    // Rein visuelle Markierung - es werden keine WorkEntryType.holiday-Einträge erzeugt.
    // Namen zusätzlich zur Datumsmarkierung, damit im Kalender ersichtlich ist,
    // um welchen Feiertag es sich handelt (siehe #253).
    final bundesland =
        settingsState.whenData((s) => s.settings.bundesland).value;
    final Map<DateTime, GermanHoliday> holidayIds = bundesland != null
        ? getGermanHolidayIds(widget.selectedDate.year, bundesland)
        : const <DateTime, GermanHoliday>{};
    final Set<DateTime> holidays = holidayIds.keys.toSet();

    return Card(
      margin: const EdgeInsets.all(8.0),
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: widget.onPreviousMonthTapped,
                  tooltip: l10n.previousMonthTooltip,
                ),
                Expanded(
                  child: Text(
                    DateFormat.yMMMM(locale).format(widget.selectedDate),
                    style: Theme.of(context).textTheme.titleMedium,
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: widget.onNextMonthTapped,
                  tooltip: l10n.nextMonthTooltip,
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Range Selection Hint
            if (reportsState.selectedDates.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      l10n.selectedDaysCount(reportsState.selectedDates.length),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    TextButton(
                      onPressed: () => reportsNotifier.clearDateSelection(),
                      child: Text(l10n.resetAction),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 8.0),
                child: Text(
                  l10n.dragSelectHint,
                  style: TextStyle(
                    color: Theme.of(context).textTheme.bodySmall?.color,
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            Row(
              children: List.generate(7, (index) {
                final day =
                    DateFormat.E(locale).format(DateTime(2023, 1, 2 + index));
                final fullDay = DateFormat.EEEE(locale)
                    .format(DateTime(2023, 1, 2 + index));
                return Expanded(
                  child: Semantics(
                    label: fullDay,
                    excludeSemantics: true,
                    child: Center(
                      child: Text(day),
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 10),
            // Grid-level Gesture-Handling für Mehrfachauswahl per Drag.
            // Mobile: Long-Press + Ziehen → onLongPressStart/MoveUpdate/End
            // Web/Desktop: Mausklick + Ziehen → Listener.onPointerDown/Move/Up
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onLongPressStart: (details) {
                if (!_isDragging) {
                  _startDragAt(details.globalPosition, workdays);
                }
              },
              onLongPressMoveUpdate: (details) {
                _updateDragAt(details.globalPosition, workdays);
              },
              onLongPressEnd: (_) => _endDrag(workdays),
              onLongPressCancel: () => _endDrag(workdays),
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (event) {
                  // Nur für Maus: Drag sofort starten (kein Long-Press nötig)
                  if (event.kind == PointerDeviceKind.mouse &&
                      event.buttons == 1) {
                    _startDragAt(event.position, workdays);
                  }
                },
                onPointerMove: (event) {
                  if (event.kind == PointerDeviceKind.mouse && _isDragging) {
                    _updateDragAt(event.position, workdays);
                  }
                },
                onPointerUp: (event) {
                  if (event.kind == PointerDeviceKind.mouse && _isDragging) {
                    _endDrag(workdays);
                  }
                },
                child: GridView.builder(
                  key: _gridKey,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 7),
                  itemCount: _getDaysInMonth(
                          widget.selectedDate.year, widget.selectedDate.month) +
                      _getFirstDayOffset(
                          widget.selectedDate.year, widget.selectedDate.month),
                  itemBuilder: (context, index) {
                    final firstDayOffset = _getFirstDayOffset(
                        widget.selectedDate.year, widget.selectedDate.month);
                    if (index < firstDayOffset) {
                      return const SizedBox.shrink();
                    }

                    final day = index - firstDayOffset + 1;
                    final date = DateTime(widget.selectedDate.year,
                        widget.selectedDate.month, day);
                    final isSelected =
                        DateUtils.isSameDay(date, widget.selectedDate);
                    final isMultiSelected = reportsState.selectedDates
                        .contains(DateTime(date.year, date.month, date.day));
                    final hasEntry =
                        widget.daysWithEntries?.contains(day) ?? false;
                    final isWorkday = _isWorkday(date, workdays);
                    final isHoliday = holidays
                        .contains(DateTime(date.year, date.month, date.day));
                    final holidayName =
                        holidayIds[DateTime(date.year, date.month, date.day)]
                            ?.localizedName(l10n);

                    Widget dayWidget = Center(
                      child: Text(
                        '$day',
                        style: TextStyle(
                          color: isSelected || isMultiSelected
                              ? Colors.white
                              : (isHoliday
                                  ? Colors.red
                                  : (isWorkday
                                      ? Theme.of(context)
                                          .textTheme
                                          .bodyLarge
                                          ?.color
                                      : Colors.grey)),
                          fontWeight: isHoliday ? FontWeight.bold : null,
                        ),
                      ),
                    );

                    // Name des Feiertags per Tooltip (Long-Press/Hover) sichtbar
                    // machen - vorher war nur die rote Markierung ohne
                    // Erklärung, welcher Feiertag es ist (siehe #253).
                    if (holidayName != null) {
                      dayWidget = Tooltip(
                        message: holidayName,
                        child: dayWidget,
                      );
                    }

                    if (hasEntry) {
                      dayWidget = Stack(
                        alignment: Alignment.center,
                        children: [
                          dayWidget,
                          Positioned(
                            bottom: 4,
                            child: Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: isSelected || isMultiSelected
                                    ? Colors.white70
                                    : Theme.of(context).colorScheme.secondary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ],
                      );
                    }

                    final isHomeOffice = widget.homeOfficeDays.contains(day);
                    if (isHomeOffice) {
                      // Haus-Icon statt nur Farbe (#277); Semantics-Suffix unten.
                      dayWidget = Stack(
                        alignment: Alignment.center,
                        children: [
                          dayWidget,
                          Positioned(
                            top: 2,
                            right: 2,
                            child: Icon(
                              Icons.home,
                              key: const ValueKey('homeOfficeDayIcon'),
                              size: 12,
                              color: isSelected || isMultiSelected
                                  ? Colors.white70
                                  : Theme.of(context).colorScheme.secondary,
                            ),
                          ),
                        ],
                      );
                    }

                    final semanticLabel =
                        '${DateFormat('EEEE, d. MMMM yyyy', locale).format(date)}${holidayName != null ? l10n.holidaySemanticSuffix(holidayName) : ''}${isHomeOffice ? l10n.homeOfficeSemanticSuffix : ''}';
                    return Semantics(
                      label: semanticLabel,
                      button: true,
                      selected: isSelected || isMultiSelected,
                      excludeSemantics: true,
                      child: GestureDetector(
                        onTap: () => widget.onDateSelected(date),
                        child: Container(
                          margin: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: isMultiSelected
                                ? Theme.of(context).colorScheme.secondary
                                : isSelected
                                    ? Theme.of(context).primaryColor
                                    : Colors.transparent,
                            shape: BoxShape.circle,
                            border: isMultiSelected
                                ? Border.all(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    width: 2,
                                  )
                                : null,
                          ),
                          child: dayWidget,
                        ),
                      ),
                    );
                  },
                ),
              ),
            )
          ],
        ),
      ),
    );
  }
}

class DayEntriesBottomSheet extends ConsumerStatefulWidget {
  final DateTime date;
  const DayEntriesBottomSheet({super.key, required this.date});

  @override
  ConsumerState<DayEntriesBottomSheet> createState() =>
      _DayEntriesBottomSheetState();
}

class _DayEntriesBottomSheetState extends ConsumerState<DayEntriesBottomSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final currentSelectedDayInViewModel =
            ref.read(reportsViewModelProvider).selectedDay;
        if (currentSelectedDayInViewModel == null ||
            !DateUtils.isSameDay(currentSelectedDayInViewModel, widget.date)) {
          ref.read(reportsViewModelProvider.notifier).selectDate(widget.date);
        }
      }
    });
  }

  void _openEdit(WorkEntryEntity entry) {
    final entryWithCalculatedBreaks = ref
        .read(reportsViewModelProvider.notifier)
        .applyBreakCalculation(entry);

    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) =>
          EditWorkEntryModal(workEntry: entryWithCalculatedBreaks),
    );
  }

  Future<void> _confirmDelete(BuildContext btmSheetItemContext, WidgetRef ref,
      WorkEntryEntity entry) async {
    final l10n = AppLocalizations.of(btmSheetItemContext);
    final bool? confirmed = await showDialog<bool>(
      context: btmSheetItemContext,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(l10n.deleteEntryTitle),
          content: Text(l10n.deleteEntryConfirm),
          actions: <Widget>[
            TextButton(
              child: Text(l10n.cancel),
              onPressed: () {
                if (Navigator.of(dialogContext).canPop()) {
                  Navigator.of(dialogContext).pop(false);
                }
              },
            ),
            TextButton(
              child: Text(l10n.deleteAction),
              onPressed: () {
                if (Navigator.of(dialogContext).canPop()) {
                  Navigator.of(dialogContext).pop(true);
                }
              },
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      await ref
          .read(reportsViewModelProvider.notifier)
          .deleteWorkEntry(entry.id);
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final reportsState = ref.watch(reportsViewModelProvider);
    final use24HourFormat =
        ref.watch(settingsViewModelProvider).value?.settings.use24HourFormat ??
            true;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();

    if (reportsState.isLoading &&
        (reportsState.selectedDay == null ||
            !DateUtils.isSameDay(reportsState.selectedDay, widget.date))) {
      return const Padding(
        padding: EdgeInsets.all(24.0),
        child: Center(child: LoadingIndicator()),
      );
    }

    final List<WorkEntryEntity> entriesForSheetDate = reportsState
        .dailyReportState.entries
        .where((entry) => DateUtils.isSameDay(entryDay(entry), widget.date))
        .toList();

    // Nur oben absichern: unten scrollt die Liste bis zur Kante und hält ihren
    // letzten Eintrag selbst von der Navigationsleiste frei (Edge-to-Edge, #468).
    final bottomInset = bottomSheetBottomInset(context);
    return SafeArea(
      bottom: false,
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.3,
        maxChildSize: 0.95,
        builder: (context, controller) {
          return Container(
            padding: const EdgeInsets.all(16.0),
            decoration: BoxDecoration(
              color: Theme.of(context).canvasColor,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade400,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Text(
                  l10n.entriesForDayTitle(
                      DateFormat.yMMMMd(locale).format(widget.date)),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                if (entriesForSheetDate.isEmpty)
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(l10n.noEntriesForDay),
                          Padding(
                            padding: const EdgeInsets.only(top: 16.0),
                            child: Column(
                              children: [
                                SizedBox(
                                  width: 280,
                                  child: ElevatedButton.icon(
                                    onPressed: () {
                                      final newEntry = WorkEntryEntity(
                                        id: DateFormat('yyyy-MM-dd')
                                            .format(widget.date),
                                        date: widget.date,
                                        workStart: null,
                                        workEnd: null,
                                        breaks: [],
                                        isManuallyEntered: true,
                                        description: null,
                                        manualOvertime: null,
                                      );
                                      _openEdit(newEntry);
                                    },
                                    icon: const Icon(Icons.add),
                                    label: Text(l10n.addEntryAction),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: 280,
                                  child: ElevatedButton.icon(
                                    onPressed: () => _handleQuickEntry(
                                        context, ref, widget.date),
                                    icon: const Icon(Icons.flash_on),
                                    label: Text(l10n.quickEntryButton),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Theme.of(context)
                                          .colorScheme
                                          .secondaryContainer,
                                      foregroundColor: Theme.of(context)
                                          .colorScheme
                                          .onSecondaryContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: ListView.builder(
                      controller: controller,
                      padding: EdgeInsets.only(bottom: bottomInset),
                      itemCount: entriesForSheetDate.length,
                      itemBuilder: (ctx, index) {
                        final entry = entriesForSheetDate[index];
                        final displayEntry = ref
                            .read(reportsViewModelProvider.notifier)
                            .applyBreakCalculation(entry);

                        final isSpecialType =
                            displayEntry.type != WorkEntryType.work;

                        final DateTime? start = displayEntry.workStart;
                        final DateTime now = ref.read(clockProvider)();
                        final Duration worked =
                            reportNetDuration(displayEntry, now: now);
                        final bool isIncomplete =
                            isOpenBeforeToday(displayEntry, now);

                        return Card(
                          margin: const EdgeInsets.symmetric(vertical: 6),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            title: Text(isSpecialType
                                ? _getWorkEntryTypeLabel(
                                    l10n, displayEntry.type)
                                : isIncomplete
                                    ? l10n.reportsEntryIncompleteTitle
                                    : l10n.workTimeLabel(
                                        worked.toString().split('.').first)),
                            subtitle: (isSpecialType &&
                                    displayEntry.workStart == null &&
                                    displayEntry.workEnd == null)
                                ? null
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(l10n.startValueLabel(start != null
                                          ? formatTime(start,
                                              use24HourFormat: use24HourFormat)
                                          : '-')),
                                      Text(l10n.endValueLabel(displayEntry
                                                  .workEnd !=
                                              null
                                          ? formatTime(displayEntry.workEnd!,
                                              use24HourFormat: use24HourFormat)
                                          : (isSpecialType
                                              ? '-'
                                              : l10n.breakInProgress))),
                                      if (!isSpecialType)
                                        Text(l10n.breakValueLabel(displayEntry
                                            .totalBreakDuration
                                            .toString()
                                            .split('.')
                                            .first)),
                                      if (displayEntry.manualOvertime != null)
                                        Text(l10n.manualAdjustmentLabel(
                                            displayEntry.manualOvertime
                                                .toString()
                                                .split('.')
                                                .first)),
                                      if (isIncomplete)
                                        const _IncompleteEntryHint(),
                                    ],
                                  ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit),
                                  onPressed: () => _openEdit(entry),
                                ),
                                IconButton(
                                  icon: Icon(Icons.delete,
                                      color: Colors.red.shade700),
                                  onPressed: () =>
                                      _confirmDelete(ctx, ref, entry),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

Future<void> _handleQuickEntry(
    BuildContext context, WidgetRef ref, DateTime date) async {
  final settingsState = ref.read(settingsViewModelProvider).asData?.value;
  Duration? dailyTarget;

  // Ohne Arbeitstage kein Tagessoll als Vorschlag (sonst Division durch 0).
  if (settingsState != null && settingsState.settings.workdays.isNotEmpty) {
    dailyTarget = Duration(
      minutes: ((settingsState.settings.weeklyTargetHours /
                  settingsState.settings.workdays.length) *
              60)
          .round(),
    );
  }

  final WorkEntryEntity? newEntry = await showDialog<WorkEntryEntity>(
    context: context,
    builder: (BuildContext context) {
      return QuickEntryDialog(
        date: date,
        dailyTarget: dailyTarget,
      );
    },
  );

  if (newEntry != null) {
    await ref.read(reportsViewModelProvider.notifier).saveWorkEntry(newEntry);
  }
}

String _getWorkEntryTypeLabel(AppLocalizations l10n, WorkEntryType type) {
  switch (type) {
    case WorkEntryType.vacation:
      return l10n.workEntryTypeVacationPlain;
    case WorkEntryType.sick:
      return l10n.workEntryTypeSickPlain;
    case WorkEntryType.holiday:
      return l10n.workEntryTypeHolidayPlain;
    case WorkEntryType.work:
      return l10n.workEntryTypeWorkPlain;
  }
}

Future<void> _handleBatchQuickEntry(
  BuildContext context,
  WidgetRef ref,
  ReportsState reportsState,
  ReportsViewModel reportsNotifier,
) async {
  final settingsState = ref.read(settingsViewModelProvider).asData?.value;
  Duration? dailyTarget;
  // Ohne Arbeitstage kein Tagessoll als Vorschlag (sonst Division durch 0).
  if (settingsState != null && settingsState.settings.workdays.isNotEmpty) {
    dailyTarget = Duration(
      minutes: ((settingsState.settings.weeklyTargetHours /
                  settingsState.settings.workdays.length) *
              60)
          .round(),
    );
  }

  final result = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (BuildContext dialogContext) {
      return BatchQuickEntryDialog(
        dates: List<DateTime>.from(reportsState.selectedDates)..sort(),
        dailyTarget: dailyTarget,
      );
    },
  );

  if (result != null) {
    final count = reportsState.selectedDates.length;
    await reportsNotifier.saveBatchWorkEntries(
      List<DateTime>.from(reportsState.selectedDates),
      result['type'] as WorkEntryType,
      result['startTime'] as TimeOfDay?,
      result['endTime'] as TimeOfDay?,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(AppLocalizations.of(context).batchEntriesCreated(count)),
        ),
      );
    }
  }
}

// ---------------------------------------------------------------------------
// Platzhalter-Widgets für den Blur-Effekt (nicht-Premium-Nutzer)
// ---------------------------------------------------------------------------

/// Hinweis auf einer Eintragskarte: offener Eintrag vor heute, zählt nicht in
/// die Auswertung (#404). Das Icon ist rein dekorativ (kein Semantics-Label),
/// der Text trägt die Aussage für TalkBack; er bricht bei großer Schrift um.
class _IncompleteEntryHint extends StatelessWidget {
  const _IncompleteEntryHint();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 4.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              l10n.reportsEntryIncompleteHint,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _WeeklyReportPlaceholder extends StatelessWidget {
  const _WeeklyReportPlaceholder();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Navigations-Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Icon(Icons.chevron_left),
              Column(
                children: [
                  Text(
                    AppLocalizations.of(context).weeklyReportTitle,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Container(
                    width: 160,
                    height: 14,
                    margin: const EdgeInsets.only(top: 4),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
          const SizedBox(height: 16),
          // Summary-Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: List.generate(
                  4,
                  (i) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 120,
                          height: 12,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        Container(
                          width: 60,
                          height: 12,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          // Tages-Einträge
          ...List.generate(
            4,
            (i) => Card(
              child: ListTile(
                title: Container(
                  width: 80,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                trailing: Container(
                  width: 48,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthlyReportPlaceholder extends StatelessWidget {
  const _MonthlyReportPlaceholder();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Navigations-Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Icon(Icons.chevron_left),
              Column(
                children: [
                  Text(
                    AppLocalizations.of(context).monthlyReportTitle,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Container(
                    width: 140,
                    height: 14,
                    margin: const EdgeInsets.only(top: 4),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
          const SizedBox(height: 16),
          // Summary-Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: List.generate(
                  5,
                  (i) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 130,
                          height: 12,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        Container(
                          width: 60,
                          height: 12,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          // Tages-Einträge
          ...List.generate(
            4,
            (i) => Card(
              child: ListTile(
                title: Container(
                  width: 80,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                trailing: Container(
                  width: 48,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Zeilen "Urlaubsanspruch"/"Resturlaub" im Jahresreport (siehe #278).
/// Der Resturlaub wird nur für das laufende Jahr berechnet; für andere Jahre
/// erscheint ein Hinweis.
class YearlyLeaveRows extends ConsumerWidget {
  final int year;

  const YearlyLeaveRows({super.key, required this.year});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final currentYear = ref.watch(todayProvider.select((d) => d.year));

    if (year != currentYear) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(l10n.leavePastYearNote,
            style: Theme.of(context).textTheme.bodySmall),
      );
    }

    final balance = ref.watch(leaveBalanceViewModelProvider).balance;
    if (balance == null) return const SizedBox.shrink();

    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [Text(label), Text(value)],
          ),
        );

    return Column(
      children: [
        row(l10n.vacationEntitlementLabel, '${balance.entitlement}'),
        row(l10n.remainingVacationTitle, '${balance.remaining}'),
      ],
    );
  }
}

/// Unerwarteter Ladefehler der Einstellungen in den Berichten (#573): eine
/// verständliche Meldung mit „Erneut versuchen“ statt des Ausnahmetexts.
class _SettingsLoadError extends ConsumerWidget {
  const _SettingsLoadError();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: LoadFailureNotice(
          message: AppLocalizations.of(context).errorLoadingSettings,
          onRetry: () => ref.read(settingsViewModelProvider.notifier).reload(),
        ),
      ),
    );
  }
}

/// Hinweis, wenn die Einträge des Monats nicht ladbar sind (#573): „Keine
/// Verbindung“ bzw. eine allgemeine Meldung, „Erneut versuchen“ lädt neu.
class _ReportsLoadFailureNotice extends ConsumerWidget {
  const _ReportsLoadFailureNotice({required this.failure});

  final ReportsLoadFailure failure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final offline = failure == ReportsLoadFailure.offline;
    return LoadFailureNotice(
      offline: offline,
      message: offline ? l10n.reportsOfflineText : l10n.reportsLoadErrorText,
      onRetry: () => ref.read(reportsViewModelProvider.notifier).retry(),
    );
  }
}

/// Wochen- und Monats-Tab ohne ladbare Einträge (#573): Hinweis statt
/// Nullwerten, optional darunter [footer].
class _ReportsLoadFailureView extends StatelessWidget {
  const _ReportsLoadFailureView({required this.failure, this.footer});

  final ReportsLoadFailure failure;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return ResponsiveCenter(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ReportsLoadFailureNotice(failure: failure),
          if (footer != null) ...[
            const SizedBox(height: 16),
            footer!,
          ],
        ],
      ),
    );
  }
}

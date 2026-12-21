import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/entities/overtime_freshness.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers/app_lock_provider.dart';
import '../../core/providers/providers.dart' as core_providers;
import '../../core/providers/subscription_provider.dart';
import '../../core/services/app_lock_service.dart';
import '../../core/utils/logger.dart';
import '../../domain/entities/bundesland.dart';
import '../../domain/entities/settings_entity.dart';
import '../../domain/utils/weekday_labels.dart';
import '../../l10n/app_localizations.dart';
import '../utils/user_error_message.dart';
import '../view_models/auth_view_model.dart';
import '../view_models/dashboard_view_model.dart' as dashboard_vm;
import '../view_models/data_sync_view_model.dart';
import '../view_models/settings_view_model.dart';
import '../view_models/theme_view_model.dart';
import '../widgets/add_adjustment_modal.dart';
import '../widgets/edit_language_dialog.dart';
import '../widgets/edit_target_hours_modal.dart';
import '../widgets/edit_timezone_modal.dart';
import '../widgets/edit_vacation_days_modal.dart';
import '../widgets/edit_workdays_modal.dart';
import '../widgets/leave_balance_card.dart';
import '../widgets/notification_settings_dialog.dart';
import '../widgets/overtime_correction_dialog.dart';
import '../widgets/overtime_corrections_section.dart';
import '../widgets/pin_setup_dialog.dart';
import '../widgets/common/error_snack_bar.dart';
import '../widgets/common/load_failure_notice.dart';
import '../widgets/common/overtime_freshness_hint.dart';
import '../widgets/common/responsive_center.dart';
import '../widgets/work_profile_switcher.dart';
import 'app_info_page.dart';
import 'login_page.dart';
import 'voice_commands_page.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsValue = ref.watch(settingsViewModelProvider);
    final themeNotifier = ref.read(themeViewModelProvider.notifier);
    final authState = ref.watch(authStateProvider);
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.settingsTitle),
        actions: const [WorkProfileSwitcher()],
      ),
      body: settingsValue.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        // Unerwarteter Ladefehler (#573): verständliche Meldung mit „Erneut
        // versuchen“ statt des Ausnahmetexts (ohne Netz bleibt der Zustand
        // `data`, siehe SettingsViewModel).
        error: (_, __) => Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: LoadFailureNotice(
              message: l10n.errorLoadingSettings,
              onRetry: () =>
                  ref.read(settingsViewModelProvider.notifier).reload(),
            ),
          ),
        ),
        data: (settingsState) {
          final settings = settingsState.settings;

          final topSection = [
            const SizedBox(height: 16),
            _buildProfileSection(context, ref),
            const SizedBox(height: 8),
            _buildAuthButton(context, ref),
            const SizedBox(height: 8),
            _buildSubscriptionSection(context, ref),
            const SizedBox(height: 16),
          ];

          final leftColumnChildren = [
            ...topSection,
            const Divider(height: 1),
            ListTile(
              title: Text(l10n.weeklyTargetHoursTitle),
              subtitle: Text(
                l10n.weeklyTargetHoursValue(
                    settings.weeklyTargetHours.toStringAsFixed(1)),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                showEditTargetHoursModal(
                  context,
                  settings.weeklyTargetHours,
                );
              },
            ),
            ListTile(
              title: Text(l10n.workdaysTitle),
              subtitle: Text(formatWorkdays(settings.workdays,
                  Localizations.localeOf(context).toString())),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                showEditWorkdaysModal(
                  context,
                  settings.workdays,
                );
              },
            ),
            ListTile(
              title: Text(l10n.vacationEntitlementTitle),
              subtitle: Text(
                  l10n.vacationEntitlementValue(settings.vacationDaysPerYear)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                showEditVacationDaysModal(
                    context, settings.vacationDaysPerYear);
              },
            ),
            const LeaveBalanceCard(),
            ListTile(
              title: Text(l10n.dailyTargetHoursTitle),
              subtitle: Text(
                l10n.dailyTargetHoursValue(settings.workdays.isNotEmpty
                    ? (settings.weeklyTargetHours / settings.workdays.length)
                        .toStringAsFixed(1)
                    : '0.0'),
              ),
            ),
            ListTile(
              title: Text(l10n.timezoneTitle),
              subtitle:
                  Text(settings.timezoneOverride ?? l10n.systemDefaultTimezone),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                showEditTimezoneModal(context, settings.timezoneOverride);
              },
            ),
            ListTile(
              title: Text(l10n.languageSettingTitle),
              subtitle: Text(
                settings.locale == 'en'
                    ? l10n.languageEnglish
                    : l10n.languageGerman,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                showEditLanguageDialog(context, settings.locale);
              },
            ),
            const Divider(height: 1),
            const SizedBox(height: 16),
            _buildOvertimeBalance(
                context,
                settingsState.overtimeBalance,
                settingsState.lastOvertimeUpdate,
                settingsState.overtimeFreshness),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: ElevatedButton(
                // Modus ledger (#536, M4): Zielwert als Korrekturbuchung,
                // legacy: der alte Dialog setzt den Saldo.
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (context) => settingsState.overtimeAdjustable
                        ? const AddAdjustmentModal()
                        : const OvertimeCorrectionDialog(),
                  );
                },
                child: Text(l10n.adjustOvertimeButton),
              ),
            ),
            const SizedBox(height: 16),
            if (!settingsState.overtimeAdjustable) ...[
              const OvertimeCorrectionsSection(),
              const SizedBox(height: 16),
            ],
            _buildDataSyncSection(context, ref, authState),
            const SizedBox(height: 16),
          ];

          final rightColumnChildren = [
            const Divider(height: 1),
            SwitchListTile(
              title: Text(l10n.designTitle),
              subtitle: Text(Theme.of(context).brightness == Brightness.dark
                  ? l10n.themeDark
                  : l10n.themeLight),
              value: Theme.of(context).brightness == Brightness.dark,
              onChanged: (isDark) {
                themeNotifier
                    .setTheme(isDark ? ThemeMode.dark : ThemeMode.light);
              },
            ),
            const Divider(height: 1),
            SwitchListTile(
              title: Text(l10n.timeFormat24Title),
              subtitle: Text(settingsState.settings.use24HourFormat
                  ? l10n.timeFormatExample24
                  : l10n.timeFormatExample12),
              value: settingsState.settings.use24HourFormat,
              onChanged: (use24Hour) {
                ref
                    .read(settingsViewModelProvider.notifier)
                    .updateUse24HourFormat(use24Hour);
              },
            ),
            const Divider(height: 1),
            // Dashboard-Anzeige (#526): wirkt nur aufs Dashboard.
            _DashboardDisplaySection(settings: settings),
            const Divider(height: 1),
            ListTile(
              title: Text(l10n.bundeslandTitle),
              subtitle: Text(
                settings.bundesland?.displayName ?? l10n.bundeslandNotSelected,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                _showBundeslandPicker(context, ref, settings.bundesland);
              },
            ),
            const Divider(height: 1),
            ListTile(
              title: Text(l10n.notificationsTitle),
              subtitle: settingsState.settings.notificationsEnabled
                  ? Text(l10n.notificationsEnabledAt(
                      settingsState.settings.notificationTime))
                  : Text(l10n.disabledLabel),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                NotificationSettingsDialog.show(
                    context, settingsState.settings);
              },
            ),
            if (!kIsWeb) ...[
              const Divider(height: 1),
              const _AppLockSection(),
              // Hilfe zu den Sprachbefehlen (#584): Google Assistant gibt es
              // nur in der Android-App.
              const Divider(height: 1),
              ListTile(
                title: Text(l10n.voiceCommandsTitle),
                subtitle: Text(l10n.voiceCommandsSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (context) => const VoiceCommandsPage()),
                  );
                },
              ),
            ],
            const Divider(height: 1),
            ListTile(
              title: Text(l10n.aboutAppTitle),
              subtitle: Text(l10n.aboutAppSubtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const AppInfoPage()),
                );
              },
            ),
          ];

          return ResponsiveCenter(
            maxContentWidth: 1200,
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth > 900) {
                  return SingleChildScrollView(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: leftColumnChildren,
                          ),
                        ),
                        const SizedBox(width: 32),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Invisible spacer to match left column's top section
                              Visibility(
                                maintainSize: true,
                                maintainAnimation: true,
                                maintainState: true,
                                visible: false,
                                child: Column(
                                  children: topSection,
                                ),
                              ),
                              ...rightColumnChildren,
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                } else {
                  return ListView(
                    children: [
                      ...leftColumnChildren,
                      ...rightColumnChildren,
                    ],
                  );
                }
              },
            ),
          );
        },
      ),
    );
  }

  void _showBundeslandPicker(
      BuildContext context, WidgetRef ref, Bundesland? current) {
    final l10n = AppLocalizations.of(context);
    showDialog(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(l10n.bundeslandPickerTitle),
        children: [
          SimpleDialogOption(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              ref
                  .read(settingsViewModelProvider.notifier)
                  .updateBundesland(null);
            },
            child: Row(
              children: [
                if (current == null)
                  const Icon(Icons.check, size: 18)
                else
                  const SizedBox(width: 18),
                const SizedBox(width: 8),
                Text(l10n.noSelectionOption),
              ],
            ),
          ),
          for (final bundesland in Bundesland.values)
            SimpleDialogOption(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                ref
                    .read(settingsViewModelProvider.notifier)
                    .updateBundesland(bundesland);
              },
              child: Row(
                children: [
                  if (current == bundesland)
                    const Icon(Icons.check, size: 18)
                  else
                    const SizedBox(width: 18),
                  const SizedBox(width: 8),
                  Text(bundesland.displayName),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Abo-Verwaltung für Premium-Nutzer (siehe #220): zeigt Laufzeit/
  /// Verlängerungsstatus aus RevenueCat an und verlinkt auf die store-eigene
  /// Verwaltungsseite (`getManagementURL()`), statt eine eigene Kündigungs-
  /// /Verlängerungslogik nachzubauen.
  Widget _buildSubscriptionSection(BuildContext context, WidgetRef ref) {
    final isPremium = ref.watch(isPremiumProvider);
    if (!isPremium) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final entitlement = ref.watch(activeEntitlementProvider);
    final expirationDateString = entitlement?.expirationDate;
    final expirationDate = expirationDateString != null
        ? DateTime.tryParse(expirationDateString)
        : null;
    final willRenew = entitlement?.willRenew ?? false;

    String? statusText;
    if (expirationDate != null) {
      final formattedDate = DateFormat('dd.MM.yyyy').format(expirationDate);
      statusText = willRenew
          ? l10n.subscriptionRenewsOn(formattedDate)
          : l10n.subscriptionExpiresOn(formattedDate);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.subscriptions, color: Colors.orange),
                  const SizedBox(width: 12),
                  Text(l10n.mySubscriptionTitle,
                      style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
              if (statusText != null) ...[
                const SizedBox(height: 8),
                Text(statusText, style: const TextStyle(fontSize: 14)),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => _openSubscriptionManagement(context),
                icon: const Icon(Icons.open_in_new),
                label: Text(l10n.manageSubscriptionButton),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Löscht den Account und zeigt einen Fehler an, statt ihn unbehandelt in
  /// `PlatformDispatcher.onError` laufen zu lassen (dort gälte er als fataler
  /// Absturz, #511).
  Future<void> _deleteAccount(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final deleteAccount = ref.read(deleteAccountProvider);
    try {
      await deleteAccount();
    } catch (e) {
      // Die Datenquelle hat den Fehler bereits gemeldet (`logger.e`).
      logger.i('Account-Löschung fehlgeschlagen: ${e.runtimeType}');
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.deleteAccountFailed)),
      );
    }
  }

  Future<void> _openSubscriptionManagement(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final urlString = await getSubscriptionManagementUrl();
    if (urlString == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.subscriptionManagementUnavailable),
        ),
      );
      return;
    }

    final url = Uri.parse(urlString);
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } else {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.subscriptionLinkFailed)),
      );
    }
  }

  Widget _buildDataSyncSection(
      BuildContext context, WidgetRef ref, AsyncValue authState) {
    final isLoggedIn = authState.asData?.value != null;
    final l10n = AppLocalizations.of(context);

    if (!isLoggedIn) {
      // Zeige Hinweis, dass Daten lokal gespeichert werden
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.cloud_off,
                        color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 12),
                    Text(
                      l10n.offlineModeTitle,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.offlineModeDescription,
                  style: const TextStyle(fontSize: 14),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Zeige Sync-Button für eingeloggte Benutzer
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: ElevatedButton.icon(
        onPressed: () => _performSync(context, ref),
        icon: const Icon(Icons.cloud_sync),
        label: Text(l10n.syncToCloudButton),
      ),
    );
  }

  Future<void> _performSync(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);

    // Zeige Loading-Dialog
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(l10n.syncingData),
          ],
        ),
      ),
    );

    try {
      final result = await ref.read(dataSyncViewModelProvider).syncAll();

      // Schließe Loading-Dialog
      if (context.mounted) {
        Navigator.of(context).pop();
      }

      if (result.errors.isEmpty) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              l10n.syncSuccessMessage(result.workEntriesSynced,
                  result.overtimeSynced ? l10n.yesLabel : l10n.noLabel),
            ),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 4),
          ),
        );

        // Aktualisiere Dashboard nach Sync
        ref.invalidate(dashboard_vm.dashboardViewModelProvider);
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              // Ohne Fehlertexte (#582); die Fehler loggt DataSyncService.
              l10n.syncErrorsMessage(result.workEntriesSynced),
            ),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } catch (e, stackTrace) {
      logUserFacingError(
          '[SettingsPage] Synchronisierung fehlgeschlagen', e, stackTrace);
      // Schließe Loading-Dialog bei Fehler
      if (context.mounted) {
        Navigator.of(context).pop();
      }

      messenger.showSnackBar(
        // Verständliche Meldung statt des Ausnahmetexts (#582).
        errorSnackBar(messenger.context,
            userErrorMessage(l10n, e, general: l10n.syncFailedMessage)),
      );
    }
  }

  /// Gleitzeit-Saldo; [overtimeBalance] `null` = unbekannt (ohne Netz und
  /// ohne gemerkten Stand, #573): Strich statt „+00:00“, darunter der Hinweis.
  Widget _buildOvertimeBalance(BuildContext context, Duration? overtimeBalance,
      DateTime? lastUpdate, OvertimeFreshness freshness) {
    final l10n = AppLocalizations.of(context);
    final Widget value;
    if (overtimeBalance == null) {
      value = UnknownOvertimeValue(
          style: Theme.of(context).textTheme.headlineMedium);
    } else {
      final bool isNegative = overtimeBalance.isNegative;
      final Duration absDuration = overtimeBalance.abs();

      String twoDigits(int n) => n.toString().padLeft(2, '0');
      final hours = twoDigits(absDuration.inHours);
      final minutes = twoDigits(absDuration.inMinutes.remainder(60));
      final sign = isNegative ? '-' : '+';
      value = Text(
        '$sign$hours:$minutes',
        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              color: isNegative ? Colors.red : Colors.green,
            ),
      );
    }

    return Column(
      children: [
        Text(
          l10n.overtimeBalanceTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        value,
        OvertimeFreshnessHint(
            freshness: overtimeBalance == null
                ? OvertimeFreshness.unknown
                : freshness),
        if (lastUpdate != null && lastUpdate.isAfter(DateTime(2000))) ...[
          const SizedBox(height: 4),
          Text(
            l10n.lastManualChange(DateFormat('dd.MM.yyyy').format(lastUpdate)),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.grey[600],
                  fontStyle: FontStyle.italic,
                ),
          ),
        ],
      ],
    );
  }

  Widget _buildProfileSection(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final authState = ref.watch(authStateProvider);
    final isPremium = ref.watch(isPremiumProvider);
    final l10n = AppLocalizations.of(context);

    return authState.when(
      data: (user) {
        if (user == null) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 30,
                  backgroundColor: Colors.grey,
                  child: Icon(Icons.person, size: 30, color: Colors.white),
                ),
                const SizedBox(width: 16),
                Text(l10n.notLoggedIn, style: theme.textTheme.titleLarge),
              ],
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Row(
            children: [
              _ProfileAvatar(
                photoUrl: user.photoURL,
                fallback: Text(user.displayName?.isNotEmpty == true
                    ? user.displayName![0].toUpperCase()
                    : '?'),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.displayName ?? l10n.defaultUserName,
                      style: theme.textTheme.titleLarge,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (user.email != null)
                      Text(
                        user.email!,
                        style: theme.textTheme.bodyMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (isPremium) ...[
                      const SizedBox(height: 4),
                      const _PremiumBadge(),
                    ],
                  ],
                ),
              ),
              IconButton(
                icon:
                    Icon(Icons.delete_forever, color: theme.colorScheme.error),
                tooltip: l10n.deleteAccountTooltip,
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: Text(l10n.deleteAccountTitle),
                      content: Text(l10n.deleteAccountWarning),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: Text(l10n.cancel),
                        ),
                        FilledButton(
                          onPressed: () {
                            Navigator.of(dialogContext).pop();
                            _deleteAccount(context, ref);
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: theme.colorScheme.error,
                          ),
                          child: Text(l10n.deleteAccountConfirm),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16.0),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, __) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Row(
          children: [
            const CircleAvatar(
              radius: 30,
              backgroundColor: Colors.red,
              child: Icon(Icons.error, size: 30, color: Colors.white),
            ),
            const SizedBox(width: 16),
            Text(l10n.loadErrorGeneric, style: theme.textTheme.titleLarge),
          ],
        ),
      ),
    );
  }

  Widget _buildAuthButton(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authStateProvider);
    final l10n = AppLocalizations.of(context);

    return authState.when(
      data: (user) {
        if (user == null) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: FilledButton.icon(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (context) => const LoginPage(returnToIndex: 2)),
                );
              },
              icon: const Icon(Icons.login),
              label: Text(l10n.loginButton),
            ),
          );
        } else {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: OutlinedButton.icon(
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(l10n.logoutButton),
                    content: Text(l10n.logoutConfirmBody),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(l10n.cancel),
                      ),
                      FilledButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          ref.read(signOutProvider)();
                          // Invalidiere Repositories und Dashboard nach Abmeldung
                          ref.invalidate(core_providers.workRepositoryProvider);
                          ref.invalidate(
                              core_providers.overtimeRepositoryProvider);
                          ref.invalidate(
                              dashboard_vm.dashboardViewModelProvider);
                        },
                        child: Text(l10n.logoutButton),
                      ),
                    ],
                  ),
                );
              },
              icon: const Icon(Icons.logout),
              label: Text(l10n.logoutButton),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red,
              ),
            ),
          );
        }
      },
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
    );
  }
}

/// Abschnitt „Dashboard-Anzeige“ (#526): Arbeitsort und Home-Office im
/// Dashboard ein-/ausblenden. Je Profil, angemeldet mit dem Server
/// synchronisiert, im Gast-Modus lokal. Ausschalten löscht nichts; im
/// Bearbeiten-Dialog und in den Berichten bleibt beides sichtbar.
class _DashboardDisplaySection extends ConsumerWidget {
  const _DashboardDisplaySection({required this.settings});

  final SettingsEntity settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final viewModel = ref.read(settingsViewModelProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Semantics(
            header: true,
            child: Text(
              l10n.dashboardDisplaySectionTitle,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: theme.colorScheme.primary),
            ),
          ),
        ),
        SwitchListTile(
          title: Text(l10n.showWorkLocationOnDashboardLabel),
          value: settings.showWorkLocationOnDashboard,
          onChanged: viewModel.updateShowWorkLocationOnDashboard,
        ),
        SwitchListTile(
          title: Text(l10n.showHomeOfficeOnDashboardLabel),
          value: settings.showHomeOfficeOnDashboard,
          onChanged: viewModel.updateShowHomeOfficeOnDashboard,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            l10n.dashboardDisplayHint,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// PIN-/Biometrie-Sperre der App (siehe #223). Eigenes
/// [ConsumerStatefulWidget], da der Aktivierungsstatus direkt aus
/// [AppLockService] (sicherer Speicher) kommt und nicht über
/// [settingsViewModelProvider] läuft (rein lokale, geräteweite Einstellung
/// ohne Firestore-Sync).
class _AppLockSection extends ConsumerStatefulWidget {
  const _AppLockSection();

  @override
  ConsumerState<_AppLockSection> createState() => _AppLockSectionState();
}

class _AppLockSectionState extends ConsumerState<_AppLockSection> {
  @override
  Widget build(BuildContext context) {
    final service = ref.watch(appLockServiceProvider);
    final isEnabled = service.isEnabled;
    final l10n = AppLocalizations.of(context);

    return Column(
      children: [
        SwitchListTile(
          title: Text(l10n.pinLockTitle),
          subtitle: Text(
              isEnabled ? l10n.pinLockEnabledDescription : l10n.disabledLabel),
          value: isEnabled,
          onChanged: (value) => _onToggle(context, value, service),
        ),
        if (isEnabled)
          ListTile(
            title: Text(l10n.changePinTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => PinSetupDialog.show(context),
          ),
      ],
    );
  }

  Future<void> _onToggle(
      BuildContext context, bool value, AppLockService service) async {
    try {
      if (value) {
        if (!service.hasPin) {
          final success = await PinSetupDialog.show(context);
          if (!success) return;
        }
        await service.setEnabled(true);
      } else {
        await service.setEnabled(false);
      }
    } catch (_) {
      // Persistenzfehler (#375): der Service hat geloggt und zurückgerollt;
      // der Rebuild unten lässt den Schalter auf den alten Wert springen.
    }
    // Ob die Erinnerungs-Buttons im Hintergrund laufen dürfen, hängt von der
    // Sperre ab (#485): Erinnerungen neu planen.
    try {
      await ref
          .read(settingsViewModelProvider.notifier)
          .rescheduleNotifications();
    } catch (_) {}
    // Provider selbst ist nicht reaktiv (synchrone Store-Reads) - setState
    // erzwingt einen Rebuild dieses Abschnitts nach der Änderung.
    if (mounted) setState(() {});
  }
}

/// Zeigt das Profilbild (z.B. vom Google-Account) und fällt bei einem
/// fehlgeschlagenen Ladevorgang auf [fallback] zurück, statt einen leeren
/// Kreis anzuzeigen (siehe #252).
class _ProfileAvatar extends StatefulWidget {
  final String? photoUrl;
  final Widget fallback;

  const _ProfileAvatar({required this.photoUrl, required this.fallback});

  @override
  State<_ProfileAvatar> createState() => _ProfileAvatarState();
}

class _ProfileAvatarState extends State<_ProfileAvatar> {
  bool _loadFailed = false;

  @override
  void didUpdateWidget(covariant _ProfileAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoUrl != widget.photoUrl) {
      _loadFailed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final photoUrl = widget.photoUrl;
    final showImage = photoUrl != null && !_loadFailed;
    return CircleAvatar(
      radius: 30,
      backgroundImage: showImage ? NetworkImage(photoUrl) : null,
      onBackgroundImageError: showImage
          ? (_, __) {
              if (mounted) setState(() => _loadFailed = true);
            }
          : null,
      child: showImage ? null : widget.fallback,
    );
  }
}

class _PremiumBadge extends StatelessWidget {
  const _PremiumBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.orange,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.workspace_premium, size: 14, color: Colors.white),
          const SizedBox(width: 4),
          Text(
            AppLocalizations.of(context).premiumBadgeLabel,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_work_time/core/utils/api_errors.dart';
import 'package:flutter_work_time/core/utils/logger.dart';
import 'package:flutter_work_time/core/utils/sign_in_errors.dart';

import '../../core/providers/providers.dart' show overtimeBalanceGateProvider;

import '../../l10n/app_localizations.dart';
import '../utils/user_error_message.dart';
import '../view_models/auth_view_model.dart';
import '../view_models/dashboard_view_model.dart' as dashboard_vm;
import '../view_models/data_sync_view_model.dart';
import '../view_models/settings_view_model.dart';
import '../widgets/common/error_snack_bar.dart';
import '../widgets/privacy_policy_dialog.dart';
import '../widgets/terms_of_service_dialog.dart';
import 'home_screen.dart';

class LoginPage extends ConsumerStatefulWidget {
  final int returnToIndex;
  const LoginPage({this.returnToIndex = 0, super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // App Icon/Logo
                Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: colorScheme.primary.withAlpha(26),
                        blurRadius: 20,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child: Image.asset(
                      'assets/icon/app_logo_256.png',
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
                const SizedBox(height: 32),

                // Title
                Text(
                  l10n.appTitle,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.loginTagline,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 48),

                // Login Card
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: colorScheme.outlineVariant,
                      width: 1,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Login Button
                        FilledButton.icon(
                          icon: const Icon(Icons.login),
                          label: Text(l10n.googleSignInButton),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () async {
                            // Speichere die Zustimmungen
                            final settingsViewModel =
                                ref.read(settingsViewModelProvider.notifier);
                            await settingsViewModel
                                .updateAcceptedTermsOfService(true);
                            await settingsViewModel
                                .updateAcceptedPrivacyPolicy(true);

                            // Zeige Loading-Dialog
                            if (context.mounted) {
                              showDialog(
                                context: context,
                                barrierDismissible: false,
                                builder: (dialogContext) => AlertDialog(
                                  content: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const CircularProgressIndicator(),
                                      const SizedBox(height: 16),
                                      Text(l10n.signingIn),
                                    ],
                                  ),
                                ),
                              );
                            }

                            // Saldo-Abruf bis nach der Datenübernahme anhalten
                            // (#536, R6): sonst stellt das Backend um, bevor
                            // der Gast-Saldo im Startwert steckt.
                            final releaseBalance =
                                ref.read(overtimeBalanceGateProvider).hold();
                            try {
                              // Rufe den Use Case über den Provider auf.
                              await ref.read(signInWithGoogleProvider)();

                              // Schließe Loading-Dialog
                              if (context.mounted) {
                                Navigator.of(context).pop();
                              }

                              // Automatische Synchronisierung nach Login
                              if (context.mounted) {
                                showDialog(
                                  context: context,
                                  barrierDismissible: false,
                                  builder: (dialogContext) => AlertDialog(
                                    content: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const CircularProgressIndicator(),
                                        const SizedBox(height: 16),
                                        Text(l10n.syncingLocalData),
                                      ],
                                    ),
                                  ),
                                );
                              }

                              try {
                                final result = await ref
                                    .read(dataSyncViewModelProvider)
                                    .syncAll();

                                // Schließe Sync-Dialog
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }

                                // Zeige Ergebnis
                                if (context.mounted) {
                                  if (result.workEntriesSynced > 0 ||
                                      result.overtimeSynced) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          l10n.syncSuccessLoginMessage(
                                              result.workEntriesSynced,
                                              result.overtimeSynced
                                                  ? l10n.yesLabel
                                                  : l10n.noLabel),
                                        ),
                                        backgroundColor: result.errors.isEmpty
                                            ? Colors.green
                                            : Colors.orange,
                                        duration: const Duration(seconds: 3),
                                      ),
                                    );
                                  }
                                }

                                // Aktualisiere Dashboard und Settings nach Sync
                                ref.invalidate(
                                    dashboard_vm.dashboardViewModelProvider);
                                ref.invalidate(settingsViewModelProvider);
                              } on SyncNotAvailableException {
                                // Nichts zu synchronisieren (kein Nutzer bzw. keine
                                // Hybrid-Repositories) - Sync-Dialog ohne Fehlermeldung
                                // schließen, wie bisher.
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              } catch (syncError, stackTrace) {
                                // Ohne Ausnahmetext ins Log und in die
                                // Meldung (#582).
                                logUserFacingError(
                                    '[LoginPage] Synchronisierung fehlgeschlagen',
                                    syncError,
                                    stackTrace);
                                // Schließe Sync-Dialog bei Fehler
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(userErrorMessage(
                                          l10n, syncError,
                                          general:
                                              l10n.syncFailedLoginMessage)),
                                      backgroundColor: Colors.orange,
                                      duration: const Duration(seconds: 3),
                                    ),
                                  );
                                }
                              }

                              if (context.mounted) {
                                // Nach erfolgreicher Anmeldung zurück zur ursprünglichen Seite navigieren
                                Navigator.of(context).pushReplacement(
                                  MaterialPageRoute(
                                      builder: (context) => HomeScreen(
                                          initialIndex: widget.returnToIndex)),
                                );
                              }
                            } catch (loginError, stackTrace) {
                              final canceled = isSignInCanceled(loginError);
                              final offline = isSignInNetworkError(loginError);
                              // Abbruch und Netzwerk sind kein App-Fehler;
                              // nie mit Ausnahmetext loggen (#582).
                              if (canceled || offline) {
                                logger.i('[LoginPage] Anmeldung '
                                    '${canceled ? 'abgebrochen' : 'ohne Verbindung'} '
                                    '(${errorLabel(loginError)})');
                              } else {
                                logger.e(
                                    '[LoginPage] Anmeldung fehlgeschlagen '
                                    '(${errorLabel(loginError)})',
                                    stackTrace: stackTrace);
                              }
                              // Schließe Loading-Dialog bei Fehler
                              if (context.mounted) {
                                Navigator.of(context).pop();
                                // Abbruch durch den Nutzer: keine Meldung.
                                if (canceled) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  errorSnackBar(
                                    context,
                                    offline
                                        ? l10n.errorNoConnectionMessage
                                        : l10n.loginFailedMessage,
                                    duration: const Duration(seconds: 3),
                                  ),
                                );
                              }
                            } finally {
                              releaseBalance();
                            }
                          },
                        ),
                        const SizedBox(height: 16),
                        // Legal Notice
                        Center(
                          child: RichText(
                            textAlign: TextAlign.center,
                            text: TextSpan(
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                              children: [
                                TextSpan(text: l10n.legalNoticePrefix),
                                TextSpan(
                                  text: l10n.termsShortLabel,
                                  style: TextStyle(
                                    color: colorScheme.primary,
                                    fontWeight: FontWeight.w600,
                                    decoration: TextDecoration.underline,
                                  ),
                                  recognizer: TapGestureRecognizer()
                                    ..onTap = () =>
                                        TermsOfServiceDialog.show(context),
                                ),
                                TextSpan(text: l10n.legalNoticeAnd),
                                TextSpan(
                                  text: l10n.privacyPolicyTitle,
                                  style: TextStyle(
                                    color: colorScheme.primary,
                                    fontWeight: FontWeight.w600,
                                    decoration: TextDecoration.underline,
                                  ),
                                  recognizer: TapGestureRecognizer()
                                    ..onTap =
                                        () => PrivacyPolicyDialog.show(context),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        // Divider
                        Row(
                          children: [
                            Expanded(
                                child:
                                    Divider(color: colorScheme.outlineVariant)),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: Text(
                                l10n.orDivider,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Expanded(
                                child:
                                    Divider(color: colorScheme.outlineVariant)),
                          ],
                        ),
                        const SizedBox(height: 16),
                        // Skip Button
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).pushReplacement(
                              MaterialPageRoute(
                                  builder: (context) => HomeScreen(
                                        initialIndex: widget.returnToIndex,
                                      )),
                            );
                          },
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                          child: Text(l10n.continueWithoutLogin),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

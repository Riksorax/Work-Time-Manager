import 'package:equatable/equatable.dart';

import '../../domain/entities/overtime_balance.dart';
import '../../domain/entities/overtime_freshness.dart';
import '../../domain/entities/settings_entity.dart';

class SettingsState extends Equatable {
  final SettingsEntity settings;

  /// Gleitzeit-Saldo; `null` = unbekannt (angemeldet ohne Netz und ohne
  /// gemerkten Stand, #573). Nie als 0 anzeigen.
  final Duration? overtimeBalance;
  final DateTime? lastOvertimeUpdate; // Datum der letzten manuellen Änderung

  /// Herkunft des Saldos (#573): `cached` = zuletzt bekannter Stand ohne Netz.
  final OvertimeFreshness overtimeFreshness;

  /// Saldo-Modus des angezeigten Profils (#536). Im Modus `ledger` wendet
  /// das Backend einen gesetzten Saldo nicht an; „Saldo anpassen“ bucht dann
  /// eine Korrektur (M4) statt den Saldo zu setzen.
  final OvertimeMode overtimeMode;
  final bool isLoading;

  /// `true` = alter Weg (Saldo setzen, `AddAdjustmentModal`); `false` =
  /// Modus ledger mit Korrekturbuchung und Korrekturliste.
  bool get overtimeAdjustable => overtimeMode != OvertimeMode.ledger;

  const SettingsState({
    required this.settings,
    required this.overtimeBalance,
    this.lastOvertimeUpdate,
    this.overtimeFreshness = OvertimeFreshness.current,
    this.overtimeMode = OvertimeMode.legacy,
    this.isLoading = false,
  });

  factory SettingsState.initial() {
    return SettingsState(
      settings: const SettingsEntity(),
      overtimeBalance: Duration.zero,
      lastOvertimeUpdate: null,
      isLoading: true,
    );
  }

  SettingsState copyWith({
    SettingsEntity? settings,
    Duration? overtimeBalance,
    DateTime? lastOvertimeUpdate,
    OvertimeFreshness? overtimeFreshness,
    OvertimeMode? overtimeMode,
    bool? isLoading,
  }) {
    return SettingsState(
      settings: settings ?? this.settings,
      overtimeBalance: overtimeBalance ?? this.overtimeBalance,
      lastOvertimeUpdate: lastOvertimeUpdate ?? this.lastOvertimeUpdate,
      overtimeFreshness: overtimeFreshness ?? this.overtimeFreshness,
      overtimeMode: overtimeMode ?? this.overtimeMode,
      isLoading: isLoading ?? this.isLoading,
    );
  }

  @override
  List<Object?> get props => [
        settings,
        overtimeBalance,
        lastOvertimeUpdate,
        overtimeFreshness,
        overtimeMode,
        isLoading
      ];
}

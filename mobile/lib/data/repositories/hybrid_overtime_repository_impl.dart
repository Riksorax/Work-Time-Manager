import '../../domain/entities/overtime_balance.dart';
import '../../domain/entities/overtime_correction_result.dart';
import '../../domain/entities/overtime_freshness.dart';
import '../../domain/repositories/overtime_repository.dart';
import 'package:flutter_work_time/core/utils/logger.dart';

/// Hybrid Repository für Überstunden, das automatisch zwischen Firebase und Local wechselt.
class HybridOvertimeRepositoryImpl implements OvertimeRepository {
  final OvertimeRepository _firebaseRepository;
  final OvertimeRepository _localRepository;
  final String? _userId;

  HybridOvertimeRepositoryImpl({
    required OvertimeRepository firebaseRepository,
    required OvertimeRepository localRepository,
    required String? userId,
  })  : _firebaseRepository = firebaseRepository,
        _localRepository = localRepository,
        _userId = userId;

  /// Gibt das aktive Repository zurück
  OvertimeRepository get _activeRepository {
    if (_userId != null && _userId!.isNotEmpty) {
      logger.i('[HybridOvertimeRepository] Verwende Firebase (User: $_userId)');
      return _firebaseRepository;
    } else {
      logger.i('[HybridOvertimeRepository] Verwende Local (Offline)');
      return _localRepository;
    }
  }

  @override
  OvertimeFreshness get overtimeFreshness =>
      _activeRepository.overtimeFreshness;

  @override
  Duration getOvertime() {
    return _activeRepository.getOvertime();
  }

  @override
  Future<void> saveOvertime(Duration overtime,
      {bool keepLastUpdated = false}) async {
    await _activeRepository.saveOvertime(overtime,
        keepLastUpdated: keepLastUpdated);
  }

  @override
  DateTime? getLastUpdateDate() {
    return _activeRepository.getLastUpdateDate();
  }

  @override
  Future<void> saveLastUpdateDate(DateTime date) async {
    await _activeRepository.saveLastUpdateDate(date);
  }

  /// Gibt true zurück, wenn Firebase verwendet wird
  bool get isUsingFirebase => _userId != null && _userId!.isNotEmpty;

  /// Gibt true zurück, wenn Local verwendet wird
  bool get isUsingLocal => !isUsingFirebase;

  /// Gibt das lokale Repository zurück (für Sync-Operationen)
  OvertimeRepository get localRepository => _localRepository;

  /// Gibt das Firebase Repository zurück (für Sync-Operationen)
  OvertimeRepository get firebaseRepository => _firebaseRepository;

  @override
  Future<Duration> ensureOvertimeLoaded() async {
    logger.i(
        '[HybridOvertimeRepository] ensureOvertimeLoaded (Firebase: $isUsingFirebase)');
    final overtime = await _activeRepository.ensureOvertimeLoaded();
    logger.i(
        '[HybridOvertimeRepository] Überstunden geladen: ${overtime.inMinutes} Min');
    return overtime;
  }

  @override
  Future<DateTime?> ensureLastUpdateLoaded() =>
      _activeRepository.ensureLastUpdateLoaded();

  @override
  Future<OvertimeBalance> loadBalance(DateTime date) =>
      _activeRepository.loadBalance(date);

  @override
  OvertimeMode? get knownMode => _activeRepository.knownMode;

  @override
  Future<List<OvertimeCorrection>> loadCorrections() =>
      _activeRepository.loadCorrections();

  @override
  Future<OvertimeCorrectionResult> adjustBalanceTo(
          DateTime date, Duration target,
          {String? note}) =>
      _activeRepository.adjustBalanceTo(date, target, note: note);

  @override
  Future<void> deleteCorrection(String id) =>
      _activeRepository.deleteCorrection(id);
}

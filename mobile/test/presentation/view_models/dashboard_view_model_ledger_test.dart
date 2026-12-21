import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_work_time/domain/entities/overtime_balance.dart';
import 'package:flutter_work_time/domain/entities/overtime_freshness.dart';
import 'package:flutter_work_time/domain/utils/overtime_balance_calculator.dart';
import 'package:flutter_work_time/domain/utils/report_calculator.dart';
import 'package:logger/logger.dart';

import '../../support/dashboard_harness.dart';
import '../../support/fake_repositories.dart';
import '../../support/reported_logs.dart';

// Saldo im Modus ledger (#536, Teil M3): das Backend rechnet den Saldo, das
// Dashboard zeigt Basis (= Saldo ohne den angezeigten Tag) plus den Tag live
// und schreibt keinen Saldo. Das „Backend“ ist die echte Rechnung
// `calculateOvertimeBalance` über die Einträge im Fake-Repo.

const _settings =
    ReportSettings(weeklyTargetHours: 40, workdays: [1, 2, 3, 4, 5]);

void useLedgerBackend(
  FakeOvertimeRepository repo,
  FakeWorkRepository work, {
  required DateTime start,
  required Duration startBalance,
}) {
  repo.ledgerBalance = (d) {
    final r = calculateOvertimeBalance(
      work.store.values.toList(),
      OvertimeLedger(startDate: start, startBalance: startBalance),
      d,
      _settings,
    );
    return OvertimeBalance(
      mode: OvertimeMode.ledger,
      date: d,
      balance: r.balance,
      referenceDay: r.referenceDay,
      startDate: start,
      startBalance: startBalance,
      openEntryDates: r.openEntryDates,
    );
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final events = <LogEvent>[];
  captureLogs(events);

  // Mo 2026-10-05, Soll 8 h. 09:00-14:00 = 5 h netto (keine Auto-Pause).
  final mo = DateTime(2026, 10, 5);
  final fr = DateTime(2026, 10, 2);
  final sa = DateTime(2026, 10, 3);

  group('Laden', () {
    scenario('abgeschlossener Tag: Basis = Saldo - Tagesbeitrag',
        DateTime(2026, 10, 5, 18), (h) {
      h.boot();
      expect(h.state.balanceMode, OvertimeMode.ledger);
      expect(h.overtime.balanceDates, [mo]);
      expect(h.state.initialOvertime, const Duration(hours: 2));
      expect(h.state.dailyOvertime, const Duration(hours: -3));
      expect(h.state.totalOvertime, const Duration(hours: -1));
      expect(h.overtime.saveOvertimeCalls, 0);
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 2));
      h.seed(entryOf(mo,
          start: DateTime(2026, 10, 5, 9), end: DateTime(2026, 10, 5, 14)));
    });

    scenario('laufender Eintrag: Bezugstag heute, Tag live dazu',
        DateTime(2026, 10, 5, 10), (h) {
      h.boot();
      expect(h.overtime.balanceDates, [mo]);
      expect(h.state.initialOvertime, const Duration(hours: 2));
      h.tick();
      expect(h.state.totalOvertime,
          const Duration(hours: 2) + h.state.elapsedTime - eightHours);
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 2));
      h.seed(entryOf(mo, start: DateTime(2026, 10, 5, 9)));
    });

    scenario('Gegenprobe legacy: Saldo wie bisher', DateTime(2026, 10, 5, 18),
        (h) {
      h.boot();
      expect(h.state.balanceMode, OvertimeMode.legacy);
      expect(h.state.totalOvertime, const Duration(hours: 2, minutes: -180));
    }, setUp: (h) {
      h.overtime.stored = const Duration(hours: 2);
      h.seed(entryOf(mo,
          start: DateTime(2026, 10, 5, 9), end: DateTime(2026, 10, 5, 14)));
    });
  });

  group('Stop', () {
    scenario(
        'kein Saldo-Write, danach Saldo vom Backend', DateTime(2026, 10, 5, 13),
        (h) {
      h.boot();
      h.clock.jumpTo(DateTime(2026, 10, 5, 14));
      h.act(h.vm.startOrStopTimer);
      expect(h.work.saved.last.workEnd, DateTime(2026, 10, 5, 14));
      expect(h.overtime.saveOvertimeCalls, 0);
      expect(h.overtime.balanceDates, [mo, mo]);
      expect(h.state.initialOvertime, const Duration(hours: 2));
      expect(h.state.totalOvertime, const Duration(hours: -1));
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 2));
      h.seed(entryOf(mo, start: DateTime(2026, 10, 5, 9)));
    });

    scenario('Backend liefert nach dem Stop einen anderen Saldo: übernommen',
        DateTime(2026, 10, 5, 13), (h) {
      h.boot();
      // z. B. eine Korrektur auf einem anderen Gerät
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 5));
      h.clock.jumpTo(DateTime(2026, 10, 5, 14));
      h.act(h.vm.startOrStopTimer);
      expect(h.state.initialOvertime, const Duration(hours: 5));
      expect(h.state.totalOvertime, const Duration(hours: 2));
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 2));
      h.seed(entryOf(mo, start: DateTime(2026, 10, 5, 9)));
    });

    for (final entry in transientNetworkErrors.entries) {
      scenario(
          'Reload offline (${entry.key}): optimistischer Wert bleibt, '
          'nur logger.i',
          DateTime(2026, 10, 5, 13), (h) {
        h.boot();
        h.overtime.loadError = entry.value;
        h.clock.jumpTo(DateTime(2026, 10, 5, 14));
        late bool ok;
        h.act(() async => ok = await h.vm.startOrStopTimer());
        expect(ok, isTrue);
        expect(h.overtime.saveOvertimeCalls, 0);
        expect(h.state.totalOvertime, const Duration(hours: -1));
        expect(reported(events, 'Saldo nicht neu geladen'), isEmpty);
        expect(
            events.any((e) =>
                e.level == Level.info &&
                e.message.toString().contains('Saldo nicht neu geladen')),
            isTrue);
      }, setUp: (h) {
        useLedgerBackend(h.overtime, h.work,
            start: mo, startBalance: const Duration(hours: 2));
        h.seed(entryOf(mo, start: DateTime(2026, 10, 5, 9)));
      });
    }

    scenario('gemerkter Stand (cached) überschreibt den Wert nicht',
        DateTime(2026, 10, 5, 13), (h) {
      h.boot();
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 9));
      h.overtime.freshness = OvertimeFreshness.cached;
      h.clock.jumpTo(DateTime(2026, 10, 5, 14));
      h.act(h.vm.startOrStopTimer);
      expect(h.state.totalOvertime, const Duration(hours: -1));
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 2));
      h.seed(entryOf(mo, start: DateTime(2026, 10, 5, 9)));
    });

    scenario(
        'Gegenprobe legacy: Stop schreibt den Saldo', DateTime(2026, 10, 5, 13),
        (h) {
      h.boot();
      h.clock.jumpTo(DateTime(2026, 10, 5, 14));
      h.act(h.vm.startOrStopTimer);
      expect(h.overtime.savedOvertimes.single, const Duration(hours: -1));
    }, setUp: (h) {
      h.overtime.stored = const Duration(hours: 2);
      h.seed(entryOf(mo, start: DateTime(2026, 10, 5, 9)));
    });
  });

  group('Tageswechsel (#379)', () {
    scenario('laufender Vortag: Basis zum neuen Bezugstag, Stop ohne Write',
        DateTime(2026, 10, 2, 23), (h) {
      h.boot();
      expect(h.overtime.balanceDates, [fr]);
      expect(h.state.initialOvertime, const Duration(hours: 1));
      h.clock.jumpTo(DateTime(2026, 10, 3, 1));
      h.tick();
      expect(h.state.workEntry.date, fr);
      expect(h.overtime.balanceDates.last, sa);
      // offener Eintrag zählt im Backend 0, Basis unverändert
      expect(h.state.initialOvertime, const Duration(hours: 1));
      expect(h.state.dailyOvertime, h.state.elapsedTime - eightHours);

      h.act(h.vm.startOrStopTimer);
      expect(h.overtime.saveOvertimeCalls, 0);
      expect(h.work.saved.last.date, fr);
      // danach Reinit auf Sa: Saldo enthält Fr (3 h - 8 h)
      expect(h.state.workEntry.date, sa);
      expect(h.state.totalOvertime,
          const Duration(hours: 1) + const Duration(hours: 3) - eightHours);
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: DateTime(2026, 10, 1), startBalance: const Duration(hours: 1));
      h.seed(entryOf(fr, start: DateTime(2026, 10, 2, 22)));
    });

    scenario('gestoppter Tag: neuer Tag lädt den Saldo von heute',
        DateTime(2026, 10, 2, 23, 59, 30), (h) {
      h.boot();
      expect(h.state.totalOvertime, const Duration(hours: -2));
      h.tick(const Duration(seconds: 31));
      expect(h.state.workEntry.date, sa);
      expect(h.overtime.balanceDates.last, sa);
      expect(h.state.initialOvertime, const Duration(hours: -2));
      expect(h.state.totalOvertime, const Duration(hours: -2));
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: DateTime(2026, 10, 1), startBalance: const Duration(hours: 1));
      h.seed(entryOf(fr,
          start: DateTime(2026, 10, 2, 9), end: DateTime(2026, 10, 2, 14)));
    });
  });

  group('Profile', () {
    scenario(
        'A ledger, B legacy: Modus und Saldo je Profil',
        DateTime(2026, 10, 5, 18),
        (h) {
          h.boot();
          expect(h.state.balanceMode, OvertimeMode.ledger);
          expect(h.state.totalOvertime, const Duration(hours: -1));
          h.switchProfile('b');
          expect(h.state.balanceMode, OvertimeMode.legacy);
          expect(h.state.totalOvertime, const Duration(hours: 7));
          expect(h.overtime.saveOvertimeCalls, 0);
          expect(h.overtimeB.saveOvertimeCalls, 0);
        },
        profiles: true,
        setUp: (h) {
          useLedgerBackend(h.overtime, h.work,
              start: mo, startBalance: const Duration(hours: 2));
          h.seed(entryOf(mo,
              start: DateTime(2026, 10, 5, 9), end: DateTime(2026, 10, 5, 14)));
          h.overtimeB.stored = const Duration(hours: 7);
        });
  });

  group('Ohne Netz (#573)', () {
    scenario('Tag nicht ladbar: gemerkter Ledger-Saldo, cached, kein Write',
        DateTime(2026, 10, 5, 10), (h) {
      h.boot();
      expect(h.state.loadFailure, isNotNull);
      expect(h.state.balanceMode, OvertimeMode.ledger);
      expect(h.state.totalOvertime, const Duration(minutes: 95));
      expect(h.state.overtimeFreshness, OvertimeFreshness.cached);
      expect(h.overtime.saveOvertimeCalls, 0);
    }, setUp: (h) {
      h.work.failReads = true;
      h.work.readError = const SocketException('Failed host lookup');
      h.overtime.freshness = OvertimeFreshness.cached;
      h.overtime.ledgerBalance = (d) => OvertimeBalance(
          mode: OvertimeMode.ledger,
          date: d,
          balance: const Duration(minutes: 95));
    });
  });

  group('Korrektur (#536, M4)', () {
    OvertimeBalance corrected(DateTime d, Duration balance) => OvertimeBalance(
        mode: OvertimeMode.ledger,
        date: d,
        balance: balance,
        referenceDay: const Duration(hours: -3));

    scenario('Saldo der Buchung für den Bezugstag: direkt die Basis',
        DateTime(2026, 10, 5, 18), (h) {
      h.boot();
      expect(h.overtime.balanceDates, [mo]);
      h.vm.applyLedgerBalance(corrected(mo, const Duration(minutes: 30)));
      expect(h.overtime.balanceDates, [mo], reason: 'kein neuer Abruf');
      // Basis = Saldo − Tagesbeitrag; der Tag (−3 h) kommt dazu.
      expect(h.state.initialOvertime, const Duration(hours: 3, minutes: 30));
      expect(h.state.totalOvertime, const Duration(minutes: 30));
      expect(h.overtime.saveOvertimeCalls, 0);
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 2));
      h.seed(entryOf(mo,
          start: DateTime(2026, 10, 5, 9), end: DateTime(2026, 10, 5, 14)));
    });

    scenario('anderer Tag als der Bezugstag: Basis neu geladen',
        DateTime(2026, 10, 5, 18), (h) {
      h.boot();
      h.vm.applyLedgerBalance(corrected(fr, const Duration(minutes: 30)));
      h.tick(Duration.zero);
      expect(h.overtime.balanceDates, [mo, mo]);
      expect(h.state.totalOvertime, const Duration(hours: -1));
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 2));
      h.seed(entryOf(mo,
          start: DateTime(2026, 10, 5, 9), end: DateTime(2026, 10, 5, 14)));
    });

    scenario('nach dem Löschen: Basis neu geladen', DateTime(2026, 10, 5, 18),
        (h) {
      h.boot();
      h.act(h.vm.reloadLedgerBalance);
      expect(h.overtime.balanceDates, [mo, mo]);
    }, setUp: (h) {
      useLedgerBackend(h.overtime, h.work,
          start: mo, startBalance: const Duration(hours: 2));
      h.seed(entryOf(mo,
          start: DateTime(2026, 10, 5, 9), end: DateTime(2026, 10, 5, 14)));
    });

    scenario('Gegenprobe legacy: beides wirkungslos', DateTime(2026, 10, 5, 18),
        (h) {
      h.boot();
      final before = h.state.totalOvertime;
      h.vm.applyLedgerBalance(corrected(mo, const Duration(minutes: 30)));
      h.act(h.vm.reloadLedgerBalance);
      expect(h.state.totalOvertime, before);
      expect(h.overtime.balanceDates, [mo]);
    }, setUp: (h) {
      h.overtime.stored = const Duration(hours: 2);
      h.seed(entryOf(mo,
          start: DateTime(2026, 10, 5, 9), end: DateTime(2026, 10, 5, 14)));
    });
  });
}

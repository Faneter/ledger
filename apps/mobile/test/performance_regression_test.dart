import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';

void main() {
  group('Performance & scalability regressions', () {
    test(
        'single-pass getMonthlyBudgetStatus and getProjectTagsSummary match exact totals across 300 transactions',
        () {
      final engine = FlutterLedgerEngine();
      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常',
        poolType: 'DAILY',
        isMonthlyBudget: true,
      );
      engine.upsertBudgetPool(
        id: 'POOL_FLEX',
        name: '弹性',
        poolType: 'FLEX',
        isMonthlyBudget: true,
      );
      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_DAILY',
        baseAllocation: '5000.00',
      );
      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_FLEX',
        baseAllocation: '3000.00',
      );
      final tag = engine.upsertProjectTag(
        name: '年终旅行',
        targetBudget: '2000.00',
      );
      final tagId = tag['id'] as String;

      // 300 transactions: 120 daily (canonical), 120 flex (including 0/1-decimal strings),
      // 60 project-tagged (must be excluded from monthly pools and counted in project summary)
      for (var i = 0; i < 120; i++) {
        engine.recordManualTransaction(
          amount: '10.25',
          discount: '0.25',
          budgetPoolId: 'POOL_DAILY',
          merchantOrNote: '日常_$i',
          txDate: '2026-12-05',
        );
      }
      for (var i = 0; i < 120; i++) {
        engine.recordManualTransaction(
          amount: i.isEven ? '5' : '7.5',
          discount: '0.50',
          budgetPoolId: 'POOL_FLEX',
          merchantOrNote: '弹性_$i',
          txDate: '2026-12-06',
        );
      }
      for (var i = 0; i < 60; i++) {
        engine.recordManualTransaction(
          amount: '15.00',
          discount: '0.00',
          budgetPoolId: 'POOL_DAILY',
          projectTagId: tagId,
          merchantOrNote: '旅行_$i',
          txDate: '2026-12-07',
        );
      }

      final statuses = engine.getMonthlyBudgetStatus('2026-12');
      final daily = statuses.firstWhere((r) => r['pool_id'] == 'POOL_DAILY');
      final flex = statuses.firstWhere((r) => r['pool_id'] == 'POOL_FLEX');

      // Daily: 120 * gross 10.25 = 1230.00, disc = 30.00, net = 1200.00, remaining = 3800.00
      expect(daily['spent_gross'], '1230.00');
      expect(daily['total_saved_discount'], '30.00');
      expect(daily['spent_net'], '1200.00');
      expect(daily['remaining_budget'], '3800.00');

      // Flex: 60 * 5 + 60 * 7.5 = 750.00 gross, 120 * 0.50 = 60.00 disc, net = 690.00, remaining = 2310.00
      expect(flex['spent_gross'], '750.00');
      expect(flex['total_saved_discount'], '60.00');
      expect(flex['spent_net'], '690.00');
      expect(flex['remaining_budget'], '2310.00');

      final projSummary = engine.getProjectTagsSummary('2026-12-07');
      expect(projSummary['total_spent'], '900.00');
      expect(projSummary['total_remaining'], '1100.00');
      final projRows = (projSummary['projects'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(projRows.first['tx_count'], 60);
    });

    test(
        'runBatch coalesces upsertBudgetPool + setMonthlyBudget into a single notification while keeping cache consistent',
        () {
      final engine = FlutterLedgerEngine();
      var notifyCount = 0;
      engine.addListener(() => notifyCount += 1);

      engine.runBatch(() {
        engine.upsertBudgetPool(
          id: 'POOL_DAILY',
          name: '日常',
          poolType: 'DAILY',
          isMonthlyBudget: true,
        );
        engine.setMonthlyBudget(
          yearMonth: '2026-12',
          poolId: 'POOL_DAILY',
          baseAllocation: '800.00',
        );
        // Intermediate read inside batch must still reflect updated allocation
        final midStatus = engine.getMonthlyBudgetStatus('2026-12');
        expect(midStatus.first['base_allocation'], '800.00');
      });

      expect(notifyCount, 1);
      final finalStatus = engine.getMonthlyBudgetStatus('2026-12');
      expect(finalStatus.first['base_allocation'], '800.00');
    });

    test(
        'background Isolate JSON encoding and atomic persistence handle 120+ transactions cleanly',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('geek_ledger_perf_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final statePath =
          '${tempDir.path}${Platform.pathSeparator}perf_state.json';

      final engine = FlutterLedgerEngine(storageFilePath: statePath);
      addTearDown(engine.dispose);

      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常',
        poolType: 'DAILY',
        isMonthlyBudget: true,
      );
      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_DAILY',
        baseAllocation: '2000.00',
      );
      engine.runBatch(() {
        for (var i = 0; i < 120; i++) {
          engine.recordManualTransaction(
            amount: '5.00',
            discount: '0.50',
            budgetPoolId: 'POOL_DAILY',
            merchantOrNote: '批量_$i',
            txDate: '2026-12-07',
          );
        }
      });

      await engine.flushPendingSaves();
      expect(File(statePath).existsSync(), isTrue);

      final reloaded = FlutterLedgerEngine(storageFilePath: statePath);
      expect(reloaded.transactions.length, 120);
      final status = reloaded.getMonthlyBudgetStatus('2026-12').first;
      expect(status['spent_gross'], '600.00');
      expect(status['total_saved_discount'], '60.00');
      expect(status['spent_net'], '540.00');
      expect(status['remaining_budget'], '1460.00');
    });
  });
}

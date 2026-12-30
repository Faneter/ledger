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

    test(
        'compactSyncedOplog trims synced prefix, preserves pendingSyncCount, and keeps HLC watermark monotonic across disk reload',
        () async {
      final tempDir =
          Directory.systemTemp.createTempSync('geek_ledger_oplog_compact_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final statePath =
          '${tempDir.path}${Platform.pathSeparator}compact_state.json';

      Future<Map<String, dynamic>> mockHttpPost(
        Uri uri,
        Map<String, dynamic> body, {
        Map<String, String>? headers,
      }) async {
        if (uri.path == '/api/sync/exchange') {
          return <String, dynamic>{
            'serverEpochId': 'epoch_compact_1',
            'serverOps': <dynamic>[],
            'appliedCount': (body['ops'] as List<dynamic>).length,
            'conflicts': <dynamic>[],
          };
        }
        return <String, dynamic>{};
      }

      final engine = FlutterLedgerEngine(
        storageFilePath: statePath,
        httpPost: mockHttpPost,
      );
      addTearDown(engine.dispose);

      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常',
        poolType: 'DAILY',
        isMonthlyBudget: true,
      );
      engine.runBatch(() {
        for (var i = 0; i < 230; i++) {
          engine.recordManualTransaction(
            amount: '2.00',
            budgetPoolId: 'POOL_DAILY',
            merchantOrNote: '已同步_$i',
            txDate: '2026-12-01',
          );
        }
      });
      expect(engine.syncOplog.length, 231);
      expect(engine.pendingSyncCount, 231);

      // Sync with server: should compact synced prefix down to defaultRetainSyncedOplogs (200)
      final syncRes = await engine.syncWithServer(baseUrl: 'http://mock.local');
      expect(syncRes['success'], isTrue);
      expect(syncRes['pushedCount'], 231);
      expect(engine.syncedOplogCount, defaultRetainSyncedOplogs);
      expect(engine.syncOplog.length, defaultRetainSyncedOplogs);
      expect(engine.pendingSyncCount, 0);

      // Simulate a future remote HLC watermark on synced state before recording
      // two pending ops so we verify both pending preservation AND watermark recovery.
      final futureMs = DateTime.now().millisecondsSinceEpoch + 3600 * 1000;
      engine.hlc.receive('$futureMs-0007-REMOTE_NODE');

      engine.recordManualTransaction(
        amount: '9.90',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '待传_1',
        txDate: '2026-12-02',
      );
      engine.recordManualTransaction(
        amount: '8.80',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '待传_2',
        txDate: '2026-12-02',
      );
      final expectedMs = engine.hlc.lastPhysicalTimeMs;
      final expectedCounter = engine.hlc.counter;
      expect(engine.pendingSyncCount, 2);

      // Manual compaction with tighter limit must preserve the 2 pending tail ops
      final dropped = engine.compactSyncedOplog(retainRecentSynced: 10);
      expect(dropped, 190);
      expect(engine.syncedOplogCount, 10);
      expect(engine.syncOplog.length, 12);
      expect(engine.pendingSyncCount, 2);
      expect(
        engine.syncOplog.sublist(engine.syncedOplogCount).every(
              (op) => (op['payload_json'] as String).contains('待传_'),
            ),
        isTrue,
      );

      // Save with pending ops, reload, and verify pending tail + HLC monotonicity
      engine.compactSyncedOplog(retainRecentSynced: 0);
      expect(engine.syncOplog.length, 2);
      expect(engine.syncedOplogCount, 0);
      expect(engine.pendingSyncCount, 2);
      engine.saveToDisk();
      await engine.flushPendingSaves();

      final reloaded = FlutterLedgerEngine(
        storageFilePath: statePath,
        httpPost: mockHttpPost,
      );
      addTearDown(reloaded.dispose);
      expect(reloaded.pendingSyncCount, 2);
      expect(reloaded.syncOplog.length, 2);
      expect(reloaded.hlc.lastPhysicalTimeMs >= expectedMs, isTrue);
      if (reloaded.hlc.lastPhysicalTimeMs == expectedMs) {
        expect(reloaded.hlc.counter >= expectedCounter, isTrue);
      }

      // Now sync remaining ops and compact to 0 so syncOplog is completely empty on disk,
      // proving HLC watermark still recovers via hlc.restoreWatermark.
      await reloaded.syncWithServer(baseUrl: 'http://mock.local');
      reloaded.compactSyncedOplog(retainRecentSynced: 0);
      expect(reloaded.syncOplog, isEmpty);
      final emptyOplogMs = reloaded.hlc.lastPhysicalTimeMs;
      final emptyOplogCounter = reloaded.hlc.counter;
      reloaded.saveToDisk();
      await reloaded.flushPendingSaves();

      final reloadedEmpty = FlutterLedgerEngine(storageFilePath: statePath);
      addTearDown(reloadedEmpty.dispose);
      expect(reloadedEmpty.syncOplog, isEmpty);
      expect(reloadedEmpty.hlc.lastPhysicalTimeMs, emptyOplogMs);
      expect(reloadedEmpty.hlc.counter, emptyOplogCounter);

      // Generating a new HLC on reloaded engine must stay strictly monotonic
      final nextHlc = reloadedEmpty.hlc.now();
      expect(reloadedEmpty.hlc.lastPhysicalTimeMs >= emptyOplogMs, isTrue);
      if (reloadedEmpty.hlc.lastPhysicalTimeMs == emptyOplogMs) {
        expect(reloadedEmpty.hlc.counter, greaterThan(emptyOplogCounter));
      }
      expect(nextHlc, isNotEmpty);
    });

    test(
        'getRecentTransactions and getOverviewTodayMetrics cache cleanly, isolate mutations, and invalidate on state changes',
        () {
      final engine = FlutterLedgerEngine();
      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常',
        poolType: 'DAILY',
        isMonthlyBudget: true,
      );
      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_DAILY',
        baseAllocation: '310.00',
      );
      final tx1 = engine.recordManualTransaction(
        amount: '10.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '早餐',
        txDate: '2026-12-07',
      );

      final metricsA = engine.getOverviewTodayMetrics('2026-12', '2026-12-07');
      expect(metricsA['todaySpent'], '10.00');
      expect(metricsA['todayDailyPoolSpent'], '10.00');

      // Mutating returned metrics map must not corrupt cached map
      metricsA['todaySpent'] = '9999.00';
      final metricsB = engine.getOverviewTodayMetrics('2026-12', '2026-12-07');
      expect(metricsB['todaySpent'], '10.00');

      final recentA = engine.getRecentTransactions(5);
      expect(recentA.length, 1);
      (recentA.first['header'] as Map<String, dynamic>)['merchant_or_note'] =
          'TAMPERED';
      final recentB = engine.getRecentTransactions(5);
      expect(
        (recentB.first['header'] as Map<String, dynamic>)['merchant_or_note'],
        '早餐',
      );

      // Intermediate reads inside runBatch must see updated state immediately
      engine.runBatch(() {
        engine.recordManualTransaction(
          amount: '20.00',
          budgetPoolId: 'POOL_DAILY',
          merchantOrNote: '午餐',
          txDate: '2026-12-07',
        );
        final midMetrics =
            engine.getOverviewTodayMetrics('2026-12', '2026-12-07');
        expect(midMetrics['todaySpent'], '30.00');
        final midRecent = engine.getRecentTransactions(5);
        expect(midRecent.length, 2);
      });

      // Soft delete invalidates caches as well
      engine.deleteTransaction(tx1['header']['id'] as String);
      final afterDeleteMetrics =
          engine.getOverviewTodayMetrics('2026-12', '2026-12-07');
      expect(afterDeleteMetrics['todaySpent'], '20.00');
      final afterDeleteRecent = engine.getRecentTransactions(5);
      expect(afterDeleteRecent.length, 1);
    });
  });
}

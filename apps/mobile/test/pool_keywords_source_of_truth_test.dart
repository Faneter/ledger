import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart';

import 'test_helpers.dart';

void main() {
  group('Pool keywords single source of truth & offline persistence', () {
    test(
        'syncWithServer/importFullSyncBundle uses exact server keywords and works offline after disk reload',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ledger_kw_sot_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final statePath = '${tmpDir.path}/state.json';
      final today = getLocalTodayDateStr();

      final engine = FlutterLedgerEngine(
        storageFilePath: statePath,
        httpPost: (
          Uri uri,
          Map<String, dynamic> body, {
          Map<String, String>? headers,
        }) async {
          if (uri.path == '/api/sync/exchange') {
            return <String, dynamic>{
              'serverEpochId': 'epoch_kw_1',
              'appliedCount': 0,
              'serverOps': <dynamic>[],
              'conflicts': <dynamic>[],
              'fullBundle': <String, dynamic>{
                'budgetPools': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'POOL_DAILY',
                    'name': '日常',
                    'pool_type': 'DAILY',
                    'is_monthly_budget': true,
                    'rollover_strategy': 'ACCUMULATE',
                    'keywords': '咖啡，奶茶, 咖啡',
                    'sort_order': 10,
                  },
                  <String, dynamic>{
                    'id': 'POOL_FLEX',
                    'name': '弹性',
                    'pool_type': 'FLEX',
                    'is_monthly_budget': true,
                    'rollover_strategy': 'ACCUMULATE',
                    'keywords': '打车,地铁',
                    'sort_order': 20,
                  },
                  <String, dynamic>{
                    'id': 'POOL_EMERGENCY',
                    'name': '应急',
                    'pool_type': 'EMERGENCY',
                    'is_monthly_budget': true,
                    'rollover_strategy': 'ACCUMULATE',
                    'keywords': null,
                    'sort_order': 30,
                  },
                ],
                'monthlyBudgets': <dynamic>[],
                'projectTags': <dynamic>[],
                'recurringRules': <dynamic>[],
                'transactions': <dynamic>[],
                'oplogs': <dynamic>[],
              },
            };
          }
          throw StateError('Unexpected path: ${uri.path}');
        },
      );

      final syncRes = await engine.syncWithServer();
      expect(syncRes['success'], isTrue);

      final daily =
          engine.budgetPools.firstWhere((p) => p['id'] == 'POOL_DAILY');
      final flex =
          engine.budgetPools.firstWhere((p) => p['id'] == 'POOL_FLEX');
      final emerg =
          engine.budgetPools.firstWhere((p) => p['id'] == 'POOL_EMERGENCY');
      expect(daily['keywords'], '咖啡,奶茶');
      expect(flex['keywords'], '打车,地铁');
      expect(emerg['keywords'], isNull);

      // Go offline, persist, and reload a brand-new engine with zero HTTP
      engine.isOfflineMode = true;
      engine.saveToDisk();

      final offlineEngine = FlutterLedgerEngine(storageFilePath: statePath);
      expect(offlineEngine.isOfflineMode, isTrue);

      // Matches persisted DB keyword -> POOL_FLEX
      final taxiPreview = offlineEngine.previewDsl('打车 25');
      final taxiItem =
          ((taxiPreview['parsed'] as Map<String, dynamic>)['items'] as List)
              .first as Map<String, dynamic>;
      expect(taxiItem['budget_pool_id'], 'POOL_FLEX');

      // Removed default seed keyword ("医院" from POOL_EMERGENCY) must NOT match
      // anymore; it falls back to POOL_DAILY instead of resurrecting POOL_EMERGENCY.
      final hospTx = offlineEngine.recordFromDsl('医院挂号 50', txDate: today);
      final hospItem =
          (hospTx['items'] as List).first as Map<String, dynamic>;
      expect(hospItem['budget_pool_id'], 'POOL_DAILY');
    });

    test('upsertBudgetPool normalizes Chinese commas and clears on empty string',
        () {
      final engine = FlutterLedgerEngine();
      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常',
        poolType: 'DAILY',
        keywords: '外卖， 早餐 ,外卖',
      );
      expect(engine.budgetPools.first['keywords'], '外卖,早餐');

      // Omitting keywords preserves existing value
      engine.upsertBudgetPool(id: 'POOL_DAILY', name: '日常饮食');
      expect(engine.budgetPools.first['keywords'], '外卖,早餐');

      // Passing empty/whitespace string clears keywords to null
      engine.upsertBudgetPool(id: 'POOL_DAILY', keywords: '   ');
      expect(engine.budgetPools.first['keywords'], isNull);
    });

    testWidgets(
        'PoolEditorDialog shows, saves normalized keywords, and clears keywords when emptied',
        (WidgetTester tester) async {
      await setPhoneViewport(tester);
      final ym = getLocalTodayDateStr().substring(0, 7);
      final engine = FlutterLedgerEngine();
      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常',
        poolType: 'DAILY',
        isMonthlyBudget: true,
        keywords: '咖啡,奶茶',
      );
      engine.setMonthlyBudget(
        yearMonth: ym,
        poolId: 'POOL_DAILY',
        baseAllocation: '500.00',
      );

      await tester.pumpWidget(GeekLedgerApp(engine: engine));
      await tester.pumpAndSettle();

      await tester.tap(find.text('预算与专项'));
      await tester.pumpAndSettle();

      // Open edit dialog for POOL_DAILY (tap the pool card)
      await tester.tap(find.text('日常').first);
      await tester.pumpAndSettle();
      expect(find.text('调配预算池额度'), findsOneWidget);

      final kwField = find.widgetWithText(TextField, '自动归池关键词 (选填)');
      expect(kwField, findsOneWidget);
      expect(tester.widget<TextField>(kwField).controller?.text, '咖啡,奶茶');

      await tester.enterText(kwField, '咖啡， 沙拉 ,水果');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(engine.budgetPools.first['keywords'], '咖啡,沙拉,水果');

      // Dismiss the success toast overlay before reopening the dialog
      MorphToast.dismissActive();
      await tester.pumpAndSettle();

      // Re-open and clear keywords completely
      await tester.tap(find.text('日常').first);
      await tester.pumpAndSettle();
      final kwField2 = find.widgetWithText(TextField, '自动归池关键词 (选填)');
      await tester.enterText(kwField2, '  ');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(engine.budgetPools.first['keywords'], isNull);
      expect(find.byType(MorphAlertDialog), findsNothing);
    });
  });
}

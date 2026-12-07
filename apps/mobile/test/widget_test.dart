import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/budgets_tab.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/overview/daily_allowance_card.dart';
import 'package:geek_ledger_mobile/src/overview/pool_water_card.dart';
import 'package:geek_ledger_mobile/src/overview_tab.dart';
import 'package:geek_ledger_mobile/src/platform_backup.dart';
import 'package:geek_ledger_mobile/src/timeline/transaction_card.dart';

Future<void> _setPhoneViewport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  testWidgets(
      'App launches cleanly with zero default seed data, no AppBar app name, and no inline quick-record card on OverviewTab',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    final currentYm = getLocalTodayDateStr().substring(0, 7);

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // Zero initial default data
    expect(engine.budgetPools, isEmpty);
    expect(engine.monthlyBudgets, isEmpty);
    expect(engine.categories, isEmpty);
    expect(engine.projectTags, isEmpty);
    expect(engine.recurringRules, isEmpty);
    expect(engine.transactions, isEmpty);

    // Top bar omits app name & seed reset button, keeping month pill + sync pill
    expect(find.text('Geek Ledger'), findsNothing);
    expect(find.text(currentYm), findsOneWidget);
    expect(find.text('未同步'), findsOneWidget);

    // OverviewTab omits inline quick-record card (FAB is sufficient) & shows empty budget state
    expect(find.textContaining('极速记账 DSL'), findsNothing);
    expect(find.text('拆单/键盘'), findsNothing);
    expect(find.text('今日生活日均'), findsOneWidget);
    expect(find.text('全月总剩余'), findsOneWidget);
    expect(find.textContaining('POOL_DAILY'), findsNothing);

    // 3-Tab NavigationBar + FAB
    expect(find.text('今日看板'), findsOneWidget);
    expect(find.text('流水与周期'), findsOneWidget);
    expect(find.text('预算与专项'), findsOneWidget);
    expect(find.text('流水与专项'), findsNothing);
    expect(find.text('周期扣款'), findsNothing);
    expect(find.text('卡包与周期'), findsNothing);
    expect(find.text('卡包与引擎'), findsNothing);
    expect(find.byTooltip('设置'), findsOneWidget);
    expect(find.text('记一笔'), findsOneWidget);

    // Navigate to Budgets & Projects page to verify empty budget pool & segmented tabs
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();
    expect(find.text('月度预算池'), findsOneWidget);
    expect(find.text('专项预算'), findsOneWidget);
    expect(find.text('暂无月度预算池'), findsOneWidget);
    expect(find.text('月度预算池水位 (0)'), findsOneWidget);

    await tester.tap(find.text('今日看板'));
    await tester.pumpAndSettle();

    // Quick record works even when budgetPools is completely empty
    await tester.tap(find.text('记一笔'));
    await tester.pumpAndSettle();

    final sheetField = find
        .descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(sheetField, '晚餐牛肉面 22');
    await tester.pumpAndSettle();
    final confirmBtn = find.text('确认入账 · ¥22.00');
    await tester.ensureVisible(confirmBtn);
    await tester.tap(confirmBtn);
    await tester.pumpAndSettle();

    expect(engine.transactions.length, 1);
    final items = engine.transactions.first['items'] as List<dynamic>;
    expect((items.first as Map<String, dynamic>)['budget_pool_id'], isNull);
  });

  testWidgets(
      'Half-screen Geek Formula BottomSheet supports live split preview and primary item toggle',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('记一笔'));
    await tester.pumpAndSettle();

    expect(find.text('极速算式'), findsOneWidget);
    expect(find.text('可视化表单'), findsOneWidget);

    final sheetField = find
        .descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(sheetField, '牛奶 28 + 晾衣架 12 + 排针 15 = 50');
    await tester.pumpAndSettle();

    expect(find.text('实时拆单沙盒'), findsOneWidget);

    final pinTarget = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('排针'),
    );
    await tester.ensureVisible(pinTarget);
    await tester.tap(pinTarget);
    await tester.pumpAndSettle();
    expect(find.text('★ 主商品'), findsOneWidget);

    final confirmBtn = find.text('确认入账 · ¥50.00');
    await tester.ensureVisible(confirmBtn);
    await tester.tap(confirmBtn);
    await tester.pumpAndSettle();

    expect(engine.transactions.length, 1);
    final h = engine.transactions.first['header'] as Map<String, dynamic>;
    expect(h['total_gross'], '55.00');
    expect(h['total_net'], '50.00');
    expect(h.containsKey('applied_voucher_id'), isFalse);
    expect(find.text('本月已省 ¥5.00'), findsOneWidget);
    expect(find.text('已省 ¥5.00'), findsNothing);
    expect(find.text('今日已花 ¥50.00'), findsOneWidget);
  });

  testWidgets(
      'Mastercard FX pre-auth hold shows pending banner and settles via SettleFxDialog on clean engine',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('记一笔'));
    await tester.pumpAndSettle();

    final sheetField = find
        .descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(sheetField, '4.32 USD GooglePlay 冻结');
    await tester.pumpAndSettle();

    expect(find.textContaining('已识别外币消费 (USD 4.32)'), findsOneWidget);
    final confirmBtn = find.textContaining('确认入账 · ¥');
    await tester.ensureVisible(confirmBtn);
    await tester.tap(confirmBtn);
    await tester.pumpAndSettle();

    expect(
      find.text('有 1 笔外币待清算（点击快速输入银行实付解冻）'),
      findsOneWidget,
    );

    await tester.tap(find.text('清算'));
    await tester.pumpAndSettle();

    expect(find.text('万事达外币预授权清算'), findsOneWidget);
    final dialogField = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(dialogField, '31.25');
    await tester.tap(find.text('确认入账'));
    await tester.pumpAndSettle();

    expect(
      find.text('有 1 笔外币待清算（点击快速输入银行实付解冻）'),
      findsNothing,
    );
    expect(engine.getPendingFxTransactions(), isEmpty);
  });

  testWidgets(
      'Switching month via visual calendar month-picker widget (no TextField), creating monthly pool, and creating detached project budget work cleanly',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    final today = getLocalTodayDateStr();
    final todayYear = int.parse(today.substring(0, 4));
    final currentYm = today.substring(0, 7);

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // 1. Switch billing month via visual year/month calendar picker (zero TextFields)
    await tester.tap(find.text(currentYm));
    await tester.pumpAndSettle();
    expect(find.text('选择账单月份'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      findsNothing,
    );

    // Step to next year and select 12月
    await tester.tap(find.byTooltip('下一年'));
    await tester.pumpAndSettle();
    expect(find.text('${todayYear + 1} 年'), findsOneWidget);

    await tester.tap(find.text('12月'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('${todayYear + 1}-12'), findsOneWidget);

    // 2. Navigate to 预算与专项 and create a new Monthly Budget Pool
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('新增/调配'));
    await tester.pumpAndSettle();
    expect(find.text('新增月度预算池'), findsOneWidget);

    final poolFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(poolFields.at(0), '夜宵专项补贴');
    await tester.enterText(poolFields.at(1), '180.00');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    expect(find.text('夜宵专项补贴'), findsOneWidget);
    expect(
      engine.budgetPools.any((p) => p['name'] == '夜宵专项补贴'),
      isTrue,
    );

    // 3. Switch to 专项预算 segment on 预算与专项 and create a detached Project Budget
    final projectSeg = find.text('专项预算');
    await tester.ensureVisible(projectSeg);
    await tester.tap(projectSeg);
    await tester.pumpAndSettle();

    final addProjBtn = find.text('新增专项');
    await tester.ensureVisible(addProjBtn);
    await tester.tap(addProjBtn);
    await tester.pumpAndSettle();
    expect(find.text('新增跨期独立专项预算'), findsOneWidget);
    expect(find.text('关联预算池'), findsNothing);

    final projFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(projFields.at(0), '毕业旅行基金');
    await tester.enterText(projFields.at(1), '2400.00');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    expect(find.text('#毕业旅行基金'), findsOneWidget);
    final created = engine.projectTags.firstWhere(
      (t) => t['name'] == '毕业旅行基金',
    );
    expect(created.containsKey('linked_pool_id'), isFalse);
    expect(created['target_budget'], '2400.00');
  });

  testWidgets(
      'Timeline split item expansion, pool rebind, swipe-delete undo and Projects view work end-to-end',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    engine.recordFromDsl('N2报名费 550 #JLPT_N2考试专项', txDate: '2026-11-15');
    engine.recordFromDsl('牛奶 28 + 排针 15 = 35', txDate: '2026-11-16');

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    expect(find.textContaining('原价 ¥43.00'), findsNothing);
    await tester.tap(find.text('11月16日 周一 · 1 笔'));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('原价 ¥43.00'));
    await tester.pumpAndSettle();

    expect(find.text('编辑主账单'), findsOneWidget);

    final pillFinder = find.textContaining('▾').first;
    await tester.ensureVisible(pillFinder);
    await tester.tap(pillFinder);
    await tester.pumpAndSettle();

    expect(find.textContaining('改绑「'), findsOneWidget);
    await tester.tap(find.text('医疗与突发应急池').last);
    await tester.pumpAndSettle();

    final splitTx = engine.transactions.firstWhere(
      (t) =>
          (t['header'] as Map<String, dynamic>)['total_gross'] == '43.00',
    );
    final splitItems =
        (splitTx['items'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(splitItems.first['budget_pool_id'], 'POOL_EMERGENCY');

    await tester.drag(
      find.byType(Dismissible).first,
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();

    expect(engine.getRecentTransactions().length, 1);
    expect(find.text('撤销'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(engine.getRecentTransactions().length, 2);

    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();

    final projectSeg = find.text('专项预算');
    await tester.ensureVisible(projectSeg);
    await tester.tap(projectSeg);
    await tester.pumpAndSettle();

    expect(find.textContaining('专项预算总览'), findsOneWidget);
    expect(find.text('#JLPT_N2考试专项'), findsOneWidget);

    final filterBtn = find.text('查流水').first;
    await tester.ensureVisible(filterBtn);
    await tester.tap(filterBtn);
    await tester.pumpAndSettle();

    expect(find.text('N2报名费'), findsOneWidget);
    expect(find.textContaining('原价 ¥43.00'), findsNothing);
  });

  testWidgets(
      'Recurring Rules segment handles empty state, adding recurring rule without pools, and honest unreachable HTTP sync error',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);

    final offlineEngine = FlutterLedgerEngine(
      httpPost: (_, __) async =>
          throw const SocketException('Connection refused'),
    );
    await tester.pumpWidget(GeekLedgerApp(engine: offlineEngine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('周期扣款'));
    await tester.pumpAndSettle();

    // Empty state cards render cleanly & Voucher / Fixed Assets / FX / Manual Rollover / Engine status are all gone
    expect(find.textContaining('暂无周期性扣款规则'), findsOneWidget);
    expect(find.textContaining('固定资产'), findsNothing);
    expect(find.text('添置资产'), findsNothing);
    expect(find.textContaining('外币参数'), findsNothing);
    expect(find.text('一键滚存'), findsNothing);
    expect(find.textContaining('Rust FFI Core Engine'), findsNothing);

    // Add a recurring rule even when budgetPools is empty (no DropdownButton crash)
    await tester.tap(find.text('新增规则'));
    await tester.pumpAndSettle();
    expect(find.text('新增周期性扣款规则'), findsOneWidget);

    final ruleFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(ruleFields.at(0), '校园网月租');
    await tester.enterText(ruleFields.at(1), '30.00');
    await tester.tap(find.text('保存规则'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.text('校园网月租'), findsOneWidget);
    expect(offlineEngine.recurringRules.length, 1);
    expect(offlineEngine.pendingSyncCount, greaterThan(0));

    // Execute recurring rule -> pending sync increments
    final walletScroll = find.byType(Scrollable).first;
    await tester.drag(walletScroll, const Offset(0, -140));
    await tester.pumpAndSettle();

    await tester.tap(find.text('立即入账').first);
    await tester.pumpAndSettle();
    expect(offlineEngine.transactions.length, 1);

    // Tap SyncStatusPill -> opens SettingsPage scrolled to Cloud Sync section (NO dialog popup)
    await tester.tap(find.textContaining('待传'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('云同步与服务器'), findsOneWidget);
    expect(find.text('模拟冲突演示'), findsNothing);

    final syncNowBtn = find.text('立即与服务端同步');
    await tester.ensureVisible(syncNowBtn);
    await tester.tap(syncNowBtn);
    await tester.pumpAndSettle();
    expect(offlineEngine.pendingSyncCount, greaterThan(0));
    expect(offlineEngine.lastSyncAt, isNull);
    expect(find.textContaining('连接服务端失败:'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('未连云端'), findsOneWidget);
  });

  test(
      'FlutterLedgerEngine exchanges ops, detects server reset, and resolves conflicts via HTTP transport',
      () async {
    var epoch = 'epoch_srv_1';
    var resolved = false;
    final recordedPaths = <String>[];

    final engine = FlutterLedgerEngine(
      serverUrl: 'http://127.0.0.1:3001',
      httpPost: (Uri uri, Map<String, dynamic> body) async {
        recordedPaths.add(uri.path);
        if (uri.path == '/api/sync/exchange') {
          final ops = (body['ops'] as List<dynamic>? ?? <dynamic>[]);
          return <String, dynamic>{
            'serverNodeId': 'server-test',
            'serverEpochId': epoch,
            'appliedCount': ops.length,
            'serverOps': <dynamic>[],
            'conflicts': resolved
                ? <dynamic>[]
                : <Map<String, dynamic>>[
                    <String, dynamic>{
                      'id': 'cf_1',
                      'entity_type': 'TRANSACTION',
                      'entity_id': 'tx_remote_1',
                      'status': 'PENDING',
                      'winner_summary': '桌面端修改 ¥18.00',
                      'loser_summary': '手机端修改 ¥16.50',
                    },
                  ],
            'fullBundle': <String, dynamic>{
              'transactions': <dynamic>[],
              'oplogs': ops,
            },
          };
        } else if (uri.path == '/api/conflicts/cf_1/resolve') {
          resolved = true;
          return <String, dynamic>{'conflicts': <dynamic>[]};
        } else if (uri.path == '/api/sync/reseed') {
          return <String, dynamic>{
            'restored': true,
            'oplogCount': ((body['bundle'] as Map)['oplogs'] as List).length,
          };
        }
        throw StateError('Unexpected path: ${uri.path}');
      },
    );
    engine.recordFromDsl('测试面条 18');
    expect(engine.pendingSyncCount, 1);

    final syncRes = await engine.syncWithServer();
    expect(syncRes['success'], isTrue);
    expect(engine.pendingSyncCount, 0);
    expect(engine.serverEpochId, 'epoch_srv_1');
    expect(engine.pendingConflicts.length, 1);

    await engine.resolveConflict('cf_1', 'KEEP_WINNER');
    expect(engine.pendingConflicts, isEmpty);

    // Simulate server epoch change -> serverResetDetected protection triggers
    epoch = 'epoch_srv_reset_2';
    final resetCheck = await engine.syncWithServer();
    expect(resetCheck['success'], isFalse);
    expect(resetCheck['serverResetDetected'], isTrue);
    expect(engine.serverResetDetected, isTrue);

    final pushRes = await engine.pushLocalBundleToServer();
    expect(pushRes['success'], isTrue);
    expect(engine.serverResetDetected, isFalse);
    expect(
      recordedPaths,
      <String>[
        '/api/sync/exchange',
        '/api/conflicts/cf_1/resolve',
        '/api/sync/exchange',
        '/api/sync/exchange',
        '/api/sync/reseed',
      ],
    );
  });

  test(
      'FlutterLedgerEngine persists local state to disk across restarts without overwriting IDs',
      () async {
    final tmpDir = Directory.systemTemp.createTempSync('geek_ledger_persist_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));
    final statePath = '${tmpDir.path}/geek_ledger_state.json';

    // Session 1: Create budget pool, monthly allocation, project tag, rule, and tx
    final engine1 = FlutterLedgerEngine(storageFilePath: statePath);
    engine1.upsertBudgetPool(
      id: 'POOL_CUSTOM',
      name: '日常餐饮池',
      isMonthlyBudget: true,
    );
    engine1.setMonthlyBudget(
      yearMonth: '2026-11',
      poolId: 'POOL_CUSTOM',
      baseAllocation: '500.00',
    );
    engine1.upsertProjectTag(name: '秋招差旅', targetBudget: '1200.00');
    engine1.recordManualTransaction(
      amount: '24.50',
      budgetPoolId: 'POOL_CUSTOM',
      merchantOrNote: '黄焖鸡米饭',
      txDate: '2026-11-16',
    );
    engine1.serverUrl = 'http://192.168.1.50:3001';
    engine1.isOfflineMode = true;
    engine1.saveToDisk();

    expect(File(statePath).existsSync(), isTrue);

    // Session 2: Restart engine from the exact same storageFilePath
    final engine2 = FlutterLedgerEngine(storageFilePath: statePath);
    expect(engine2.budgetPools.length, 1);
    expect(engine2.budgetPools.first['name'], '日常餐饮池');
    expect(engine2.monthlyBudgets.length, 1);
    expect(engine2.projectTags.length, 1);
    expect(engine2.transactions.length, 1);
    expect(
      (engine2.transactions.first['header'] as Map<String, dynamic>)['merchant_or_note'],
      '黄焖鸡米饭',
    );
    expect(engine2.serverUrl, 'http://192.168.1.50:3001');
    expect(engine2.isOfflineMode, isTrue);

    // Adding a second tx after reload must get tx_mobile_2 (not collide with tx_mobile_1)
    final tx2 = engine2.recordManualTransaction(
      amount: '10.00',
      budgetPoolId: 'POOL_CUSTOM',
      merchantOrNote: '冰美式',
      txDate: '2026-11-16',
    );
    expect((tx2['header'] as Map<String, dynamic>)['id'], 'tx_mobile_2');

    // Wait for debounced Isolate.run persistence to complete automatically, then verify Session 3 reload
    await engine2.flushPendingSaves();
    final engine3 = FlutterLedgerEngine(storageFilePath: statePath);
    expect(engine3.transactions.length, 2);
  });

  testWidgets(
      'File-based JSON import parses Web-exported backup JSON (numeric amounts, BOM, ISO dates, legacy fixedAssets/linked_pool_id) and exports JSON file cleanly',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();

    // Simulate a Web / SQLite exported JSON backup containing BOM, numeric values,
    // ISO timestamp tx_date, fxConfig, and deprecated legacy fields.
    final webExportedJson = '\uFEFF${jsonEncode(<String, dynamic>{
      'nodeId': 'web-browser-1',
      'exportedAt': '2026-11-16T03:00:00.000Z',
      'fxConfig': <String, dynamic>{
        'defaultHoldRatio': '1.030',
        'defaultCashbackRate': '0.0150',
      },
      'budgetPools': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'POOL_DAILY',
          'name': 'Web 日常餐饮',
          'pool_type': 'DAILY',
          'is_monthly_budget': 1,
          'rollover_strategy': 'ACCUMULATE',
          'sort_order': 20,
        },
        <String, dynamic>{
          'id': 'POOL_ASSET',
          'name': '旧资产池',
          'pool_type': 'CAPITAL_ASSET',
          'is_monthly_budget': 0,
        },
      ],
      'monthlyBudgets': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 1,
          'year_month': '2026-11',
          'pool_id': 'POOL_DAILY',
          'base_allocation': 650,
          'rollover_from_prev': 0,
          'reserved_fixed': 0,
          'swept_to_fund': 0,
        },
      ],
      'categories': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'CAT_FOOD',
          'name': '餐饮',
          'default_pool_id': 'POOL_DAILY',
          'sort_order': 10,
        },
      ],
      'projectTags': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'TAG_EXAM',
          'name': 'Web考证',
          'tag_type': 'PROJECT',
          'linked_pool_id': 'POOL_DAILY',
          'target_budget': 800,
          'is_active': 1,
        },
      ],
      'vouchers': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 1,
          'title': 'Web导出的满减券',
          'voucher_type': 'PREPAID_COUPON',
          'face_value': 10,
          'acquire_cost': 5.5,
          'min_spend': 10,
          'status': 'AVAILABLE',
        },
      ],
      'fixedAssets': <Map<String, dynamic>>[
        <String, dynamic>{'id': 1, 'asset_name': '旧固定资产'},
      ],
      'recurringRules': <dynamic>[],
      'transactions': <Map<String, dynamic>>[
        <String, dynamic>{
          'header': <String, dynamic>{
            'id': 'tx_web_99',
            'tx_date': '2026-11-16T00:00:00.000Z',
            'tx_type': 'EXPENSE',
            'total_gross': 32.5,
            'platform_discount': 0,
            'payment_discount': 2.5,
            'total_net': 30,
            'allocation_mode': 'SINGLE',
            'original_currency': 'CNY',
            'settlement_status': 'SETTLED',
            'hold_amount_cny': 0,
            'merchant_or_note': 'Web同步晚餐',
            'applied_voucher_id': 1,
            'is_deleted': 0,
          },
          'items': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 1,
              'tx_id': 'tx_web_99',
              'item_index': 0,
              'item_name': '煲仔饭',
              'category_id': 'CAT_FOOD',
              'budget_pool_id': 'POOL_DAILY',
              'item_gross': 32.5,
              'allocated_discount': 2.5,
              'item_net': 30,
              'is_primary_item': 1,
            },
          ],
        },
        <String, dynamic>{
          'header': <String, dynamic>{
            'id': 'tx_web_vbuy',
            'tx_date': '2026-11-16',
            'tx_type': 'VOUCHER_BUY',
            'total_gross': 5.5,
            'platform_discount': 0,
            'payment_discount': 0,
            'total_net': 5.5,
            'merchant_or_note': '旧版购券支出',
            'is_deleted': 0,
          },
          'items': <dynamic>[],
        },
      ],
      'oplogs': <Map<String, dynamic>>[
        <String, dynamic>{
          'hlc': '00000001763251200000-0001-web-browser-1',
          'node_id': 'web-browser-1',
          'entity_type': 'FIXED_ASSET',
          'entity_id': '1',
          'op_type': 'UPSERT',
          'payload_json': <String, dynamic>{'id': 1},
        },
        <String, dynamic>{
          'hlc': '00000001763251200001-0001-web-browser-1',
          'node_id': 'web-browser-1',
          'entity_type': 'VOUCHER',
          'entity_id': '1',
          'op_type': 'UPSERT',
          'payload_json': <String, dynamic>{'id': 1},
        },
      ],
    })}';

    String? savedFileName;
    String? savedFileContent;

    await tester.pumpWidget(
      GeekLedgerApp(
        engine: engine,
        onPickBackupFile: () async => PickedBackupFile(
          name: 'geek_ledger_backup_2026-11-16.json',
          content: webExportedJson,
        ),
        onSaveBackupFile: (name, content) async {
          savedFileName = name;
          savedFileContent = content;
          return name;
        },
      ),
    );
    await tester.pumpAndSettle();

    // Open sync dialog -> tap '选择 JSON 导入' -> verify NO TextField paste dialog appears
    await tester.tap(find.text('未同步'));
    await tester.pumpAndSettle();

    final importBtn = find.text('选择 JSON 导入');
    await tester.ensureVisible(importBtn);
    await tester.tap(importBtn);
    await tester.pumpAndSettle();

    expect(find.text('导入 JSON 备份'), findsNothing);
    expect(find.textContaining('已导入「geek_ledger_backup_2026-11-16.json」'), findsOneWidget);

    // Export JSON file works cleanly
    final exportBtn = find.text('导出 JSON 文件');
    await tester.ensureVisible(exportBtn);
    await tester.tap(exportBtn);
    await tester.pumpAndSettle();
    expect(savedFileName, startsWith('geek_ledger_backup_'));
    expect(savedFileContent, contains('Web同步晚餐'));
    expect(find.textContaining('已导出 JSON 备份文件：'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Normalized data renders cleanly across all tabs without Dart type cast crashes
    expect(engine.budgetPools.any((p) => p['id'] == 'POOL_ASSET'), isFalse);
    expect(engine.projectTags.first.containsKey('linked_pool_id'), isFalse);
    expect(engine.transactions.length, 1);
    expect(
      (engine.transactions.first['header'] as Map<String, dynamic>)
          .containsKey('applied_voucher_id'),
      isFalse,
    );
    expect(engine.syncOplog.any((op) => op['entity_type'] == 'VOUCHER'), isFalse);
    expect(engine.settings['fx_default_hold_ratio'], '1.030');

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();
    expect(find.text('Web同步晚餐'), findsNothing);
    await tester.tap(find.text('11月16日 周一 · 1 笔'));
    await tester.pumpAndSettle();
    expect(find.text('Web同步晚餐'), findsOneWidget);

    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();
    expect(find.text('Web 日常餐饮'), findsWidgets);
    final projectSeg = find.text('专项预算');
    await tester.ensureVisible(projectSeg);
    await tester.tap(projectSeg);
    await tester.pumpAndSettle();
    expect(find.text('#Web考证'), findsOneWidget);
  });

  testWidgets(
      'SettingsPage supports system/light/dark theme, Monet dynamic color, FX settings, and automatic month-end balance rollover',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      rolloverStrategy: 'ACCUMULATE',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: '2026-11',
      poolId: 'POOL_DAILY',
      baseAllocation: '500.00',
    );
    engine.recordManualTransaction(
      amount: '120.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '食堂聚餐',
      txDate: '2026-11-10',
    );

    const monetArgb = 0xFF8B5CF6;
    await tester.pumpWidget(
      GeekLedgerApp(
        engine: engine,
        monetSeedArgb: monetArgb,
      ),
    );
    await tester.pumpAndSettle();

    // Default themeMode is ThemeMode.system & Monet color is active
    var appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(appWidget.themeMode, ThemeMode.system);
    final monetPrimary = appWidget.theme!.colorScheme.primary;

    // Open Settings via top-right Settings icon
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('外观与主题'), findsOneWidget);
    expect(find.text('外币默认参数'), findsOneWidget);
    expect(find.text('已从系统壁纸提取动态主题色'), findsOneWidget);

    // Switch theme mode to 深色
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(appWidget.themeMode, ThemeMode.dark);
    expect(engine.themeModePreference, 'dark');

    // Toggle off Monet color -> switches back to fallback teal seed
    await tester.tap(find.text('莫奈取色 (Material You)'));
    await tester.pumpAndSettle();
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(engine.useMonetColor, isFalse);
    expect(appWidget.theme!.colorScheme.primary, isNot(monetPrimary));

    // Update FX settings from SettingsPage
    final holdField = find.widgetWithText(TextField, '默认冻结比例 (%)');
    await tester.ensureVisible(holdField);
    await tester.enterText(holdField, '105');
    final fxSaveBtn = find.text('保存');
    await tester.ensureVisible(fxSaveBtn);
    await tester.tap(fxSaveBtn);
    await tester.pumpAndSettle();
    expect(engine.settings['fx_default_hold_ratio'], '1.050');

    // Return to Overview and switch month 2026-11 -> 2026-12: rollover happens automatically!
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('2026-11'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('12月'));
    await tester.pumpAndSettle();

    expect(find.text('2026-12'), findsOneWidget);
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();
    // 500.00 base + 380.00 rolled-over remaining = 880.00 available
    expect(find.text('总额 ¥880.00'), findsOneWidget);

    // Retroactive expense of ¥30.00 in 2026-11 updates 2026-12 rolled-over balance to 850.00 automatically
    engine.recordManualTransaction(
      amount: '30.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '补记宵夜',
      txDate: '2026-11-15',
    );
    await tester.pumpWidget(
      GeekLedgerApp(
        key: const ValueKey<String>('reopened'),
        engine: engine,
        monetSeedArgb: monetArgb,
      ),
    );
    await tester.pumpAndSettle();
    if (find.text('2026-11').evaluate().isNotEmpty) {
      await tester.tap(find.text('2026-11'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('12月'));
      await tester.pumpAndSettle();
    }
    expect(find.text('2026-12'), findsOneWidget);
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();
    expect(find.text('总额 ¥850.00'), findsOneWidget);
  });

  testWidgets(
      'Pure-Dart reactive listeners update UI automatically, debounced Isolate persistence writes without blocking, and SettingsPage respects MediaQuery reduceMotion',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final tempDir = Directory.systemTemp.createTempSync('geek_ledger_async_');
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });
    final statePath = '${tempDir.path}${Platform.pathSeparator}async_state.json';

    final engine = FlutterLedgerEngine(storageFilePath: statePath);
    addTearDown(engine.dispose);
    var notifyCount = 0;
    void listener() => notifyCount += 1;
    engine.addListener(listener);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 780),
          disableAnimations: true,
        ),
        child: GeekLedgerApp(engine: engine),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();

    // Mutate engine directly without calling onEngineChanged(): ListenableBuilder updates BudgetsTab
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '异步餐饮池',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: getLocalTodayDateStr().substring(0, 7),
      poolId: 'POOL_DAILY',
      baseAllocation: '600.00',
    );
    expect(notifyCount, greaterThanOrEqualTo(2));

    // Pumping settles the 60ms debounce timer in FakeAsync, kicking off Isolate.run disk write
    await tester.pumpAndSettle(const Duration(milliseconds: 150));
    expect(find.text('异步餐饮池'), findsOneWidget);

    // Wait for the spawned Isolate.run write to complete on real time
    await tester.runAsync(() async {
      await engine.flushPendingSaves();
    });
    expect(File(statePath).existsSync(), isTrue);
    final reloaded = FlutterLedgerEngine(storageFilePath: statePath);
    expect(reloaded.budgetPools.length, 1);
    expect(reloaded.budgetPools.first['name'], '异步餐饮池');

    // Open Settings via sync pill under reduceMotion/disableAnimations
    expect(find.text('待传 2'), findsOneWidget);
    await tester.tap(find.text('待传 2'));
    await tester.pumpAndSettle();
    expect(find.text('云同步与服务器'), findsOneWidget);

    engine.removeListener(listener);
  });

  testWidgets(
      'PoolWaterCard renders remaining/overspend percentage, dual-segment discount progress bar with time marker, and 3-column single-line tabular footer',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    final today = getLocalTodayDateStr();
    final currentYm = today.substring(0, 7);

    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '日常',
      poolType: 'DAILY',
      rolloverStrategy: 'ACCUMULATE',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: currentYm,
      poolId: 'POOL_DAILY',
      baseAllocation: '800.00',
    );
    engine.upsertBudgetPool(
      id: 'POOL_FIXED',
      name: '固定刚需',
      poolType: 'FIXED',
      rolloverStrategy: 'RESET',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: currentYm,
      poolId: 'POOL_FIXED',
      baseAllocation: '204.00',
    );
    engine.upsertBudgetPool(
      id: 'POOL_FLEX',
      name: '弹性消费',
      poolType: 'FLEX',
      rolloverStrategy: 'ACCUMULATE',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: currentYm,
      poolId: 'POOL_FLEX',
      baseAllocation: '100.00',
    );

    // 420.65 gross - 35.75 discount = 384.90 net -> remaining 415.10 (51.9%)
    engine.recordFromDsl(
      '超市大采购 420.65 = 384.90',
      txDate: today,
      itemTargetOverrides: <int, Map<String, String?>>{
        0: <String, String?>{'budget_pool_id': 'POOL_DAILY'},
      },
    );
    // Overspend POOL_FLEX: 112.50 > 100.00 -> -12.50 (超支 12.5%)
    engine.recordManualTransaction(
      amount: '112.50',
      budgetPoolId: 'POOL_FLEX',
      merchantOrNote: '外设采购',
      txDate: today,
    );

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();

    // Daily pool header, segmented progress bar ratios, and 3-column footer
    expect(find.text('日常'), findsOneWidget);
    expect(find.text('¥415.10'), findsOneWidget);
    expect(find.text('剩 51.9%'), findsOneWidget);
    expect(find.text('总额 ¥800.00'), findsOneWidget);
    expect(find.text('已用 ¥384.90'), findsOneWidget);
    expect(find.textContaining('日均 ¥'), findsWidgets);
    expect(find.textContaining('优惠 ¥'), findsNothing);

    final bars = tester
        .widgetList<SegmentedBudgetProgressBar>(
          find.byType(SegmentedBudgetProgressBar),
        )
        .toList();
    final dailyBar = bars.firstWhere((b) => b.label.contains('日常'));
    expect(dailyBar.spentRatio, closeTo(384.90 / 800.00, 1e-4));
    expect(dailyBar.discountRatio, closeTo(35.75 / 800.00, 1e-4));
    expect(dailyBar.timeProgress, isNotNull);
    expect(dailyBar.timeProgress, closeTo(computeMonthTimeProgress(currentYm)!, 1e-6));

    // Verify tabular figures fontFeature on header amount & footer labels
    final dailyAmountWidget = tester.widget<Text>(find.text('¥415.10'));
    expect(
      dailyAmountWidget.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
    final dailyTotalWidget = tester.widget<Text>(find.text('总额 ¥800.00'));
    expect(
      dailyTotalWidget.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
    expect(dailyTotalWidget.maxLines, 1);

    // Scroll down to inspect Fixed pool and Overspent Flex pool
    final budgetsScroll = find.descendant(
      of: find.byType(BudgetsTab),
      matching: find.byType(ListView),
    );
    await tester.drag(budgetsScroll, const Offset(0, -320));
    await tester.pumpAndSettle();

    // Fixed pool uses "剩余 ¥204.00" (not "日均") and has 0 discountRatio
    final fixedCard = find.ancestor(
      of: find.text('固定刚需'),
      matching: find.byType(PoolWaterCard),
    );
    expect(fixedCard, findsOneWidget);
    expect(
      find.descendant(of: fixedCard, matching: find.text('剩余 ¥204.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: fixedCard, matching: find.textContaining('日均')),
      findsNothing,
    );
    final fixedBar = tester.widget<SegmentedBudgetProgressBar>(
      find.descendant(
        of: fixedCard,
        matching: find.byType(SegmentedBudgetProgressBar),
      ),
    );
    expect(fixedBar.discountRatio, 0.0);

    // Overspent pool shows negative remaining and "超支 12.5%"
    final flexCard = find.ancestor(
      of: find.text('弹性消费'),
      matching: find.byType(PoolWaterCard),
    );
    expect(flexCard, findsOneWidget);
    expect(
      find.descendant(of: flexCard, matching: find.text('-¥12.50')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: flexCard, matching: find.text('超支 12.5%')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: flexCard, matching: find.text('总额 ¥100.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: flexCard, matching: find.text('已用 ¥112.50')),
      findsOneWidget,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DailyAllowanceCard renders Scheme B dual metrics, full-month segmented bar with time marker, formula tooltip, 3-column footer, and bottom clearance',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    final today = getLocalTodayDateStr();
    final currentYm = today.substring(0, 7);

    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '日常',
      poolType: 'DAILY',
      rolloverStrategy: 'ACCUMULATE',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: currentYm,
      poolId: 'POOL_DAILY',
      baseAllocation: '800.00',
    );
    engine.upsertBudgetPool(
      id: 'POOL_FLEX',
      name: '弹性',
      poolType: 'FLEX',
      rolloverStrategy: 'ACCUMULATE',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: currentYm,
      poolId: 'POOL_FLEX',
      baseAllocation: '700.00',
    );

    // Total budget 1500.00, net spent 952.93, saved 70.03, total remaining 547.07,
    // POOL_DAILY remaining 389.38.
    engine.recordFromDsl(
      '日常采购 450.62 = 410.62',
      txDate: today,
      itemTargetOverrides: <int, Map<String, String?>>{
        0: <String, String?>{'budget_pool_id': 'POOL_DAILY'},
      },
    );
    engine.recordFromDsl(
      '外设器材 572.34 = 542.31',
      txDate: today,
      itemTargetOverrides: <int, Map<String, String?>>{
        0: <String, String?>{'budget_pool_id': 'POOL_FLEX'},
      },
    );

    final todayMetrics = engine.getOverviewTodayMetrics(currentYm);
    final remDays = (todayMetrics['remainingDays'] as num).toInt();
    final dailyAvail = todayMetrics['dailyAllowance'] as String;

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // No internal enum exposure or redundant inline formula row
    expect(find.byType(DailyAllowanceCard), findsOneWidget);
    expect(find.textContaining('POOL_DAILY'), findsNothing);
    expect(find.textContaining('公式:'), findsNothing);

    // Status bar + dual core metrics
    expect(find.text('全月总览 · 剩 $remDays 天'), findsOneWidget);
    expect(find.text('本月已省 ¥70.03'), findsOneWidget);
    expect(find.text('今日生活日均'), findsOneWidget);
    expect(find.text('¥$dailyAvail / 天'), findsOneWidget);
    expect(find.text('全月总剩余'), findsOneWidget);
    expect(find.text('¥547.07'), findsOneWidget);

    // Tap left metric to inspect updated yesterday-close baseline tooltip
    await tester.tap(find.text('今日生活日均'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('按昨日结算余额 ÷ 剩余天数计算，今日内保持固定'), findsOneWidget);

    // Global dual-segment progress bar uses full-month ratios + time marker
    final heroBar = tester.widget<SegmentedBudgetProgressBar>(
      find.descendant(
        of: find.byType(DailyAllowanceCard),
        matching: find.byType(SegmentedBudgetProgressBar),
      ),
    );
    expect(heroBar.label, '全月总预算已用比例');
    expect(heroBar.spentRatio, closeTo(952.93 / 1500.00, 1e-4));
    expect(heroBar.discountRatio, closeTo(70.03 / 1500.00, 1e-4));
    expect(heroBar.timeProgress, isNotNull);
    expect(
      heroBar.timeProgress,
      closeTo(computeMonthTimeProgress(currentYm)!, 1e-6),
    );

    // 3-column single-line footer: replaced repeated "已省" with "今日已花", plus daily-pool "今日已花" under 今日生活日均
    expect(find.text('已省 ¥70.03'), findsNothing);
    final totalBudgetText = tester.widget<Text>(find.text('总预算 ¥1500.00'));
    final spentText = tester.widget<Text>(find.text('已支 ¥952.93'));
    final todayDailyPoolSpentText =
        tester.widget<Text>(find.text('今日已花 ¥410.62'));
    final todaySpentText = tester.widget<Text>(find.text('今日已花 ¥952.93'));
    final dailyNumText = tester.widget<Text>(find.text('¥$dailyAvail / 天'));
    final totalRemText = tester.widget<Text>(find.text('¥547.07'));

    expect(todayDailyPoolSpentText.style?.color, const Color(0xFFD97706));
    expect(todayDailyPoolSpentText.style?.fontWeight, FontWeight.w600);
    expect(todaySpentText.style?.color, const Color(0xFFD97706));
    expect(todaySpentText.style?.fontWeight, FontWeight.w600);

    for (final w in <Text>[
      totalBudgetText,
      spentText,
      todayDailyPoolSpentText,
      todaySpentText,
      dailyNumText,
      totalRemText,
    ]) {
      expect(w.maxLines, 1);
      expect(
        w.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    }

    // Adding, editing, and deleting a today transaction must keep 今日生活日均 constant
    final extraTx = engine.recordManualTransaction(
      amount: '20.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '下午茶',
      txDate: today,
    );
    await tester.pumpAndSettle();
    expect(find.text('¥$dailyAvail / 天'), findsOneWidget);
    expect(find.text('今日已花 ¥430.62'), findsOneWidget);
    expect(find.text('今日已花 ¥972.93'), findsOneWidget);

    final extraTxId = (extraTx['header'] as Map<String, dynamic>)['id'] as String;
    engine.updateTransaction(extraTxId, <String, dynamic>{'total_gross': '30.00'});
    await tester.pumpAndSettle();
    expect(find.text('¥$dailyAvail / 天'), findsOneWidget);
    expect(find.text('今日已花 ¥440.62'), findsOneWidget);
    expect(find.text('今日已花 ¥982.93'), findsOneWidget);

    engine.deleteTransaction(extraTxId);
    await tester.pumpAndSettle();
    expect(find.text('¥$dailyAvail / 天'), findsOneWidget);
    expect(find.text('今日已花 ¥410.62'), findsOneWidget);
    expect(find.text('今日已花 ¥952.93'), findsOneWidget);

    // Non-daily pool spend affects footer 今日已花 but not daily-pool 今日已花
    final flexTx = engine.recordManualTransaction(
      amount: '15.00',
      budgetPoolId: 'POOL_FLEX',
      merchantOrNote: '弹性加餐',
      txDate: today,
    );
    await tester.pumpAndSettle();
    expect(find.text('今日已花 ¥410.62'), findsOneWidget);
    expect(find.text('今日已花 ¥967.93'), findsOneWidget);
    engine.deleteTransaction(
      (flexTx['header'] as Map<String, dynamic>)['id'] as String,
    );
    await tester.pumpAndSettle();
    expect(find.text('今日已花 ¥410.62'), findsOneWidget);
    expect(find.text('今日已花 ¥952.93'), findsOneWidget);

    // Bottom clearance >= 96 prevents +FAB overlap
    final listView = tester.widget<ListView>(
      find.descendant(
        of: find.byType(OverviewTab),
        matching: find.byType(ListView),
      ),
    );
    expect((listView.padding as EdgeInsets).bottom, greaterThanOrEqualTo(96));
    expect(tester.takeException(), isNull);

    // Zero-discount state skips discount segment on hero bar
    final zeroDiscEngine = FlutterLedgerEngine();
    zeroDiscEngine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '日常',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );
    zeroDiscEngine.setMonthlyBudget(
      yearMonth: currentYm,
      poolId: 'POOL_DAILY',
      baseAllocation: '500.00',
    );
    zeroDiscEngine.recordManualTransaction(
      amount: '100.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '午餐',
      txDate: today,
    );
    await tester.pumpWidget(
      GeekLedgerApp(
        key: const ValueKey<String>('zero_disc'),
        engine: zeroDiscEngine,
      ),
    );
    await tester.pumpAndSettle();
    final zeroHeroBar = tester.widget<SegmentedBudgetProgressBar>(
      find.descendant(
        of: find.byType(DailyAllowanceCard),
        matching: find.byType(SegmentedBudgetProgressBar),
      ),
    );
    expect(zeroHeroBar.spentRatio, closeTo(0.2, 1e-4));
    expect(zeroHeroBar.discountRatio, 0.0);

    // Zero today spend renders 今日已花 ¥0.00 without warning orange highlight
    final emptyTodayEngine = FlutterLedgerEngine();
    emptyTodayEngine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '日常',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );
    emptyTodayEngine.setMonthlyBudget(
      yearMonth: currentYm,
      poolId: 'POOL_DAILY',
      baseAllocation: '500.00',
    );
    await tester.pumpWidget(
      GeekLedgerApp(
        key: const ValueKey<String>('zero_today'),
        engine: emptyTodayEngine,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('今日已花 ¥0.00'), findsNWidgets(2));
    for (final widget in tester.widgetList<Text>(find.text('今日已花 ¥0.00'))) {
      expect(widget.style?.color, isNot(const Color(0xFFD97706)));
    }
  });

  testWidgets(
      'Timeline renders both platform_discount and payment_discount on TransactionCard, summary strip, and edit dialog',
      (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    final today = getLocalTodayDateStr();

    // DSL minus bills use platform_discount; `=` total overrides use payment_discount; undiscounted bills omit 原价
    engine.recordFromDsl('洗衣服 3-1', txDate: today);
    engine.recordFromDsl('里脊饼 5.76-0.15', txDate: today);
    engine.recordFromDsl('牛奶 28 + 排针 15 = 35', txDate: today);
    engine.recordFromDsl('米线 8.88', txDate: today);
    engine.recordFromDsl('历史早餐 6.00', txDate: '2026-11-01');

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    // Verify persistent delete icon, EXPENSE enum, repeated dates inside cards, and redundant 原价 are removed
    expect(find.byTooltip('删除流水'), findsNothing);
    expect(find.textContaining('EXPENSE'), findsNothing);
    expect(find.textContaining('INCOME'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(TransactionCard),
        matching: find.textContaining(today),
      ),
      findsNothing,
    );
    expect(find.textContaining('原价 ¥8.88'), findsNothing);

    // Date group header renders compactly with tabular figures
    final todayDt = DateTime.parse(today);
    const weekdays = <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final expectedDateGroup =
        '${todayDt.month.toString().padLeft(2, '0')}月${todayDt.day.toString().padLeft(2, '0')}日 ${weekdays[todayDt.weekday - 1]} · 4 笔';
    expect(find.text(expectedDateGroup), findsOneWidget);
    final groupNetWidget = tester.widget<Text>(find.text('净支 ¥51.49'));
    expect(
      groupNetWidget.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
    final noDiscNetWidget = tester.widget<Text>(find.text('¥8.88'));
    expect(
      noDiscNetWidget.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );

    expect(find.text('原价 ¥3.00'), findsOneWidget);
    expect(find.text('省 ¥1.00'), findsOneWidget);
    expect(find.text('省 ¥0.15'), findsOneWidget);
    expect(find.text('省 ¥8.00'), findsOneWidget);
    expect(find.textContaining('省 ¥9.15'), findsOneWidget);

    // Editing a platform_discount transaction pre-populates combined discount and preserves conservation
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -250));
    await tester.pumpAndSettle();
    final laundryCard = find.text('洗衣服');
    await tester.ensureVisible(laundryCard);
    await tester.tap(laundryCard);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -250));
    await tester.pumpAndSettle();
    final editBtn = find.text('编辑主账单');
    await tester.ensureVisible(editBtn);
    await tester.tap(editBtn);
    await tester.pumpAndSettle();

    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(
      tester.widget<TextField>(fields.at(3)).controller?.text,
      '1.00',
    );
    await tester.enterText(fields.at(3), '0.50');
    await tester.tap(find.text('保存重算'));
    await tester.pumpAndSettle();

    final edited = engine.transactions.firstWhere(
      (t) => (t['header'] as Map<String, dynamic>)['merchant_or_note'] == '洗衣服',
    );
    final eh = edited['header'] as Map<String, dynamic>;
    expect(eh['platform_discount'], '0.00');
    expect(eh['payment_discount'], '0.50');
    expect(eh['total_net'], '2.50');
    expect(find.text('省 ¥0.50'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.textContaining('省 ¥8.65'), findsOneWidget);

    // Legacy header with duplicated platform_discount + payment_discount still displays (gross - net)
    engine.transactions.add(<String, dynamic>{
      'header': <String, dynamic>{
        'id': 'tx_dup_disc_legacy',
        'tx_date': today,
        'tx_type': 'EXPENSE',
        'total_gross': '49.45',
        'platform_discount': '0.65',
        'payment_discount': '0.65',
        'total_net': '48.80',
        'allocation_mode': 'SINGLE',
        'original_currency': 'CNY',
        'settlement_status': 'SETTLED',
        'hold_amount_cny': '0.00',
        'merchant_or_note': '秋衣重复折扣兼容',
        'created_at': '${today}T23:59:59Z',
        'is_deleted': false,
      },
      'items': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 999,
          'tx_id': 'tx_dup_disc_legacy',
          'item_index': 0,
          'item_name': '秋衣',
          'budget_pool_id': 'POOL_FLEX',
          'item_gross': '49.45',
          'allocated_discount': '0.65',
          'item_net': '48.80',
          'is_primary_item': true,
        },
      ],
    });
    engine.upsertBudgetPool(id: 'POOL_FLEX', name: '弹性');
    await tester.pumpAndSettle();
    expect(find.text('省 ¥0.65'), findsOneWidget);
    expect(find.textContaining('省 ¥9.30'), findsOneWidget);

    // Non-today date groups start collapsed by default, auto-expand on search, and toggle on tap
    expect(find.text('历史早餐'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '历史');
    await tester.pumpAndSettle();
    expect(find.text('历史早餐'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();
    expect(find.text('历史早餐'), findsNothing);

    await tester.dragUntilVisible(
      find.text('11月01日 周日 · 1 笔'),
      find.byType(CustomScrollView),
      const Offset(0, -200),
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.tap(find.text('11月01日 周日 · 1 笔'));
    await tester.pumpAndSettle();
    expect(find.text('历史早餐'), findsOneWidget);
    await tester.tap(find.text('11月01日 周日 · 1 笔'));
    await tester.pumpAndSettle();
    expect(find.text('历史早餐'), findsNothing);
  });
}

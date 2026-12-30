import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/platform_backup.dart';

import 'test_helpers.dart';

void main() {
  test(
      'FlutterLedgerEngine exchanges ops, detects server reset, and resolves conflicts via HTTP transport',
      () async {
    var epoch = 'epoch_srv_1';
    var resolved = false;
    final recordedPaths = <String>[];

    final engine = FlutterLedgerEngine(
      serverUrl: 'http://127.0.0.1:3001',
      httpPost: (
        Uri uri,
        Map<String, dynamic> body, {
        Map<String, String>? headers,
      }) async {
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
                      'conflict_type': 'CONCURRENT_TX_EDIT',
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
    final tx1 = engine1.recordManualTransaction(
      amount: '24.50',
      budgetPoolId: 'POOL_CUSTOM',
      merchantOrNote: '黄焖鸡米饭',
      txDate: '2026-11-16',
    );
    final tx1Id = (tx1['header'] as Map<String, dynamic>)['id'] as String;
    engine1.serverUrl = 'http://192.168.1.50:3456';
    engine1.serverApiKey = 'local-secret-api-key';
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
      (engine2.transactions.first['header']
          as Map<String, dynamic>)['merchant_or_note'],
      '黄焖鸡米饭',
    );
    expect(engine2.serverUrl, 'http://192.168.1.50:3456');
    expect(engine2.serverApiKey, 'local-secret-api-key');
    expect(engine2.hlc.nodeId, engine1.hlc.nodeId);
    expect(engine2.hlc.nodeId, startsWith('mobile-'));
    expect(engine2.hlc.nodeId, isNot('mobile-flutter'));
    expect(engine2.isOfflineMode, isTrue);

    // Adding a second tx after reload must generate a distinct tx_* ID without colliding
    final tx2 = engine2.recordManualTransaction(
      amount: '10.00',
      budgetPoolId: 'POOL_CUSTOM',
      merchantOrNote: '冰美式',
      txDate: '2026-11-16',
    );
    final tx2Id = (tx2['header'] as Map<String, dynamic>)['id'] as String;
    expect(tx2Id, startsWith('tx_'));
    expect(tx2Id, isNot(tx1Id));

    // Wait for debounced Isolate.run persistence to complete automatically, then verify Session 3 reload
    await engine2.flushPendingSaves();
    final engine3 = FlutterLedgerEngine(storageFilePath: statePath);
    expect(engine3.transactions.length, 2);
  });

  testWidgets(
      'File-based JSON import parses Web-exported backup JSON (numeric amounts, BOM, ISO dates, legacy fixedAssets/linked_pool_id) and exports JSON file cleanly',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    final todayDt = DateTime.parse(getLocalTodayDateStr());
    final backupDt =
        DateTime(todayDt.year, todayDt.month, todayDt.day).subtract(const Duration(days: 10));
    final backupYmd = formatYmd(backupDt);
    final backupYm = formatYm(backupDt);
    final backupFileName = 'geek_ledger_backup_$backupYmd.json';
    final backupGroupLabel = formatDateGroupHeader(backupDt, 1);

    // Simulate a Web / SQLite exported JSON backup containing BOM, numeric values,
    // ISO timestamp tx_date, fxConfig, and deprecated legacy fields.
    final webExportedJson = '\uFEFF${jsonEncode(<String, dynamic>{
      'nodeId': 'web-browser-1',
      'exportedAt': '${backupYmd}T03:00:00.000Z',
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
          'year_month': backupYm,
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
            'tx_date': '${backupYmd}T00:00:00.000Z',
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
            'tx_date': backupYmd,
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
          name: backupFileName,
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
    expect(find.textContaining('已导入「$backupFileName」'), findsOneWidget);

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
    expect(engine.settings.containsKey('fx_default_hold_ratio'), isFalse);
    expect(
      (engine.transactions.first['header'] as Map<String, dynamic>)['discount'],
      '2.50',
    );
    expect(
      (engine.transactions.first['header'] as Map<String, dynamic>)
          .containsKey('platform_discount'),
      isFalse,
    );

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();
    expect(find.text('Web同步晚餐'), findsNothing);
    await tester.tap(find.text(backupGroupLabel));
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
}

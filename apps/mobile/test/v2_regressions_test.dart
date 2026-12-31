import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/rust_bridge.dart';
import 'package:geek_ledger_mobile/src/quick_record/visual_record_form.dart';
import 'package:geek_ledger_mobile/src/timeline/transaction_dialogs.dart';
import 'package:material_ui/material_ui.dart';

import 'test_helpers.dart';

void main() {
  group('v2 regression 5.1 — read-only date pickers & strict YYYY-MM-DD', () {
    test('upsertProjectTag normalizes unpadded dates and rejects invalid dates',
        () {
      final engine = FlutterLedgerEngine();
      final created = engine.upsertProjectTag(
        name: '寒假回家车票',
        targetBudget: '600.00',
        startDate: '2026-12-5',
        endDate: '2027-1-30',
      );
      expect(created['start_date'], '2026-12-05');
      expect(created['end_date'], '2027-01-30');

      expect(
        () => engine.upsertProjectTag(
          name: '非法日期',
          targetBudget: '100.00',
          endDate: '2027-02-30',
        ),
        throwsArgumentError,
      );
      expect(
        () => engine.upsertProjectTag(
          name: '文本日期',
          targetBudget: '100.00',
          startDate: 'not-a-date',
        ),
        throwsArgumentError,
      );
    });

    testWidgets(
        'EditTransactionDialog date field is readOnly and opens date picker on tap',
        (WidgetTester tester) async {
      await setPhoneViewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showDialog<void>(
                    context: ctx,
                    builder: (_) => const EditTransactionDialog(
                      initialNote: '测试消费',
                      initialGross: '25.00',
                      initialDiscount: '2.00',
                      initialDate: '2026-12-5',
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final dateField = find.byKey(const ValueKey<String>('edit_tx_date_field'));
      expect(dateField, findsOneWidget);
      final tf = tester.widget<TextField>(dateField);
      expect(tf.readOnly, isTrue);
      expect(tf.controller?.text, '2026-12-05');

      await tester.tap(dateField);
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });

    testWidgets(
        'ProjectEditorDialog start/end date fields are readOnly and open date picker on tap',
        (WidgetTester tester) async {
      await setPhoneViewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showDialog<void>(
                    context: ctx,
                    builder: (_) => const ProjectEditorDialog(
                      isEdit: true,
                      initialName: '寒假回家车票',
                      initialBudget: '600.00',
                      initialStartDate: '2026-12-1',
                      initialEndDate: '2027-1-30',
                      initialActive: true,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final startField =
          find.byKey(const ValueKey<String>('project_start_date_field'));
      final endField =
          find.byKey(const ValueKey<String>('project_end_date_field'));
      expect(startField, findsOneWidget);
      expect(endField, findsOneWidget);
      expect(tester.widget<TextField>(startField).readOnly, isTrue);
      expect(tester.widget<TextField>(endField).readOnly, isTrue);
      expect(tester.widget<TextField>(startField).controller?.text, '2026-12-01');
      expect(tester.widget<TextField>(endField).controller?.text, '2027-01-30');

      await tester.tap(find.byTooltip('选择截止日期'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });
  });

  group('v2 regression 5.2 — active non-expired project filtering', () {
    test('getActiveProjectTags hides inactive and expired projects', () {
      final engine = FlutterLedgerEngine();
      engine.upsertProjectTag(
        id: 'TAG_ACTIVE',
        name: '进行中专项',
        targetBudget: '500.00',
        endDate: '2027-01-30',
        isActive: true,
      );
      engine.upsertProjectTag(
        id: 'TAG_EXPIRED',
        name: '已过期专项',
        targetBudget: '500.00',
        endDate: '2026-11-30',
        isActive: true,
      );
      engine.upsertProjectTag(
        id: 'TAG_DISABLED',
        name: '已停用专项',
        targetBudget: '500.00',
        isActive: false,
      );

      final active = engine.getActiveProjectTags('2026-12-30');
      expect(active.map((t) => t['id']).toList(), <String>['TAG_ACTIVE']);
    });

    testWidgets('VisualRecordForm only lists active non-expired project tags',
        (WidgetTester tester) async {
      await setPhoneViewport(tester);
      final engine = FlutterLedgerEngine();
      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常',
        poolType: 'DAILY',
        isMonthlyBudget: true,
      );
      engine.upsertProjectTag(
        id: 'TAG_OPEN',
        name: '开放专项',
        targetBudget: '300.00',
        endDate: '2099-12-31',
        isActive: true,
      );
      engine.upsertProjectTag(
        id: 'TAG_OLD',
        name: '过期专项',
        targetBudget: '300.00',
        endDate: '2020-01-01',
        isActive: true,
      );
      engine.upsertProjectTag(
        id: 'TAG_OFF',
        name: '关闭专项',
        targetBudget: '300.00',
        isActive: false,
      );

      final amountCtrl = TextEditingController();
      final discountCtrl = TextEditingController();
      final noteCtrl = TextEditingController();
      addTearDown(amountCtrl.dispose);
      addTearDown(discountCtrl.dispose);
      addTearDown(noteCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: VisualRecordForm(
                engine: engine,
                txType: 'EXPENSE',
                targetType: 'POOL',
                targetId: 'POOL_DAILY',
                amountCtrl: amountCtrl,
                discountCtrl: discountCtrl,
                noteCtrl: noteCtrl,
                onTxTypeChanged: (_) {},
                onTargetChanged: (_, __) {},
                onSubmit: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('开放专项'), findsOneWidget);
      expect(find.textContaining('过期专项'), findsNothing);
      expect(find.textContaining('关闭专项'), findsNothing);
    });
  });

  group('v2 regression 5.3 — recurring_rule_id & month-scoped dismiss', () {
    test(
        'executeRecurringRule stamps recurring_rule_id, matches after rename, and dismiss is month-scoped',
        () {
      final engine = FlutterLedgerEngine();
      engine.upsertBudgetPool(
        id: 'POOL_FIXED',
        name: '固定',
        poolType: 'FIXED',
        isMonthlyBudget: true,
      );
      final rule = engine.upsertRecurringRule(
        title: '谷歌AI',
        cronCycle: 'MONTHLY',
        triggerDay: 1,
        amount: '120.00',
        budgetPoolId: 'POOL_FIXED',
      );
      final ruleId = rule['id'] as int;

      expect(engine.getPendingRecurringRules('2026-12').length, 1);

      // Execute stamps recurring_rule_id
      final tx = engine.executeRecurringRule(ruleId, txDate: '2026-12-01');
      final header = tx['header'] as Map<String, dynamic>;
      expect(header['recurring_rule_id'], ruleId);
      expect(engine.getPendingRecurringRules('2026-12'), isEmpty);

      // Renaming rule title & tx note still matches via recurring_rule_id in 2026-12
      engine.upsertRecurringRule(
        id: ruleId,
        title: 'Google One',
        cronCycle: 'MONTHLY',
        triggerDay: 1,
        amount: '120.00',
        budgetPoolId: 'POOL_FIXED',
      );
      engine.updateTransaction(
        header['id'] as String,
        <String, dynamic>{'merchant_or_note': 'Google订阅（手动备注）'},
      );
      expect(engine.getPendingRecurringRules('2026-12'), isEmpty);

      // Still due in 2027-01
      expect(engine.getPendingRecurringRules('2027-01').length, 1);

      // Legacy tx without recurring_rule_id falls back to exact title match
      engine.recordManualTransaction(
        txDate: '2027-01-01',
        amount: '120.00',
        budgetPoolId: 'POOL_FIXED',
        merchantOrNote: 'Google One',
      );
      expect(engine.getPendingRecurringRules('2027-01'), isEmpty);

      // Dismissing in 2027-02 only hides 2027-02, not 2027-03
      engine.dismissRecurringRule(ruleId, '2027-02');
      expect(engine.getPendingRecurringRules('2027-02'), isEmpty);
      expect(engine.getPendingRecurringRules('2027-03').length, 1);
    });

    test('migrates legacy dismissedRecurringRuleIds to month-scoped dismissedRecurringKeys',
        () {
      final tempDir = Directory.systemTemp.createTempSync('ledger_v2_dismiss_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final storePath = '${tempDir.path}/state.json';
      final currentYm = getLocalTodayDateStr().substring(0, 7);
      File(storePath).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'nodeId': 'mobile-legacy',
          'budgetPools': <dynamic>[],
          'monthlyBudgets': <dynamic>[],
          'projectTags': <dynamic>[],
          'recurringRules': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 5,
              'title': 'Google One',
              'cron_cycle': 'MONTHLY',
              'trigger_day': 1,
              'amount': '120.00',
              'is_active': true,
            },
          ],
          'transactions': <dynamic>[],
          'syncOplog': <dynamic>[],
          'settings': <String, dynamic>{},
          'dismissedRecurringRuleIds': <int>[5],
        }),
      );

      final loaded = FlutterLedgerEngine(storageFilePath: storePath);
      expect(loaded.dismissedRecurringKeys, contains('$currentYm:5'));
      expect(loaded.getPendingRecurringRules(currentYm), isEmpty);
      expect(loaded.getPendingRecurringRules('2099-01').length, 1);
    });
  });

  group('v2 sync regression — base_hlc causal chain & readable conflicts', () {
    test(
        'mobile chains base_hlc across offline edit/delete/restore without polluting tx and merges with 0 conflicts',
        () {
      final engine = FlutterLedgerEngine(nodeId: 'mobile-test');
      const txId = 'tx_srv_haircut';
      const op1Hlc = '000000000001000-0001-server-master';
      final serverOp = <String, dynamic>{
        'hlc': op1Hlc,
        'node_id': 'server-master',
        'entity_type': 'TRANSACTION',
        'entity_id': txId,
        'op_type': 'UPSERT',
        'payload_json': jsonEncode(<String, dynamic>{
          'header': <String, dynamic>{
            'id': txId,
            'tx_date': '2026-12-30',
            'tx_type': 'EXPENSE',
            'total_gross': '20.00',
            'discount': '0.00',
            'total_net': '20.00',
            'allocation_mode': 'SINGLE',
            'merchant_or_note': '理发',
            'is_deleted': false,
          },
          'items': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 1,
              'header_id': txId,
              'item_index': 0,
              'item_name': '理发',
              'budget_pool_id': 'POOL_FLEX',
              'project_tag_id': null,
              'item_gross': '20.00',
              'allocated_discount': '0.00',
              'item_net': '20.00',
              'is_primary_item': true,
            },
          ],
          'base_hlc': 'should-be-stripped',
        }),
        'created_at': '2026-12-30T14:00:00Z',
      };

      // Sync receives server tx, strips base_hlc, backfills updated_hlc from op.hlc
      engine.processSync(<Map<String, dynamic>>[serverOp]);
      final stored = engine.transactions.firstWhere(
        (t) => (t['header'] as Map<String, dynamic>)['id'] == txId,
      );
      expect(stored.containsKey('base_hlc'), isFalse);
      expect((stored['header'] as Map<String, dynamic>)['updated_hlc'], op1Hlc);

      // Edit -> Edit -> Delete -> Restore offline
      final u1 = engine.updateTransaction(
        txId,
        <String, dynamic>{'tx_date': '2026-12-02'},
      );
      final u2 = engine.updateTransaction(
        txId,
        <String, dynamic>{'tx_date': '2026-12-01'},
      );
      final d1 = engine.deleteTransaction(txId);
      final r1 = engine.restoreTransaction(txId);

      // Live transaction never polluted with base_hlc
      expect(
        engine.transactions
            .firstWhere((t) => (t['header'] as Map<String, dynamic>)['id'] == txId)
            .containsKey('base_hlc'),
        isFalse,
      );

      final u1Hlc = (u1['header'] as Map<String, dynamic>)['updated_hlc'] as String;
      final u2Hlc = (u2['header'] as Map<String, dynamic>)['updated_hlc'] as String;
      final d1Hlc = (d1['header'] as Map<String, dynamic>)['updated_hlc'] as String;
      final r1Hlc = (r1['header'] as Map<String, dynamic>)['updated_hlc'] as String;

      Map<String, dynamic> payloadOf(String hlc) {
        final op = engine.syncOplog.firstWhere((o) => o['hlc'] == hlc);
        return jsonDecode(op['payload_json'] as String) as Map<String, dynamic>;
      }

      expect(payloadOf(u1Hlc)['base_hlc'], op1Hlc);
      expect(payloadOf(u2Hlc)['base_hlc'], u1Hlc);
      expect(payloadOf(d1Hlc)['base_hlc'], u2Hlc);
      expect(payloadOf(r1Hlc)['base_hlc'], d1Hlc);

      // Merging mobile offline chain back onto server's op1 yields 0 conflicts
      final bridge = RustCoreBridge.instance();
      final incomingChain = engine.syncOplog
          .where((o) => o['node_id'] == 'mobile-test')
          .toList();
      final mergeRes = bridge.mergeOplogEntries(
        existingOps: <Map<String, dynamic>>[serverOp],
        incomingOps: incomingChain,
        nowIso: '2026-12-31T04:00:00Z',
      );
      expect(mergeRes['detectedConflicts'] as List<dynamic>, isEmpty);

      // True concurrent fork still produces CONCURRENT_TX_EDIT with readable Chinese summary
      final serverFork = <String, dynamic>{
        ...serverOp,
        'hlc': '000000000001500-0001-server-master',
        'payload_json': jsonEncode(<String, dynamic>{
          'header': <String, dynamic>{
            'id': txId,
            'tx_date': '2026-12-30',
            'tx_type': 'EXPENSE',
            'total_gross': '28.00',
            'discount': '0.00',
            'total_net': '28.00',
            'merchant_or_note': '理发',
            'is_deleted': false,
          },
          'base_hlc': op1Hlc,
        }),
      };
      final forkRes = bridge.mergeOplogEntries(
        existingOps: <Map<String, dynamic>>[serverOp, serverFork],
        incomingOps: incomingChain,
        nowIso: '2026-12-31T04:00:00Z',
      );
      final conflicts = forkRes['detectedConflicts'] as List<dynamic>;
      expect(conflicts.length, 1);
      final cf = conflicts.first as Map<String, dynamic>;
      expect(cf['conflict_type'], 'CONCURRENT_TX_EDIT');
      expect(cf['winner_summary'], contains('理发'));
      expect(cf['winner_summary'], contains('¥20.00'));
      expect(cf['winner_summary'], contains('2026-12-01'));
      expect(cf['winner_summary'], contains('节点：mobile-test'));
      expect(cf['loser_summary'], contains('¥28.00'));
      expect(cf['loser_summary'], contains('节点：server-master'));
    });
  });
}

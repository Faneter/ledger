import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/timeline/transaction_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show MorphAlertDialog, MorphEmptyState, MorphGroupedSection;

import 'test_helpers.dart';

void main() {
  testWidgets(
      'Timeline split item expansion, pool rebind, swipe-delete undo and Projects view work end-to-end',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    final today = getLocalTodayDateStr();
    final todayDt = DateTime.parse(today);
    final day1 =
        DateTime(todayDt.year, todayDt.month, todayDt.day).subtract(const Duration(days: 2));
    final day2 =
        DateTime(todayDt.year, todayDt.month, todayDt.day).subtract(const Duration(days: 1));

    engine.upsertProjectTag(
      id: 'TAG_JLPT_TEST',
      name: 'JLPT_N2考试专项',
      targetBudget: '1000.00',
    );
    engine.recordFromDsl('N2报名费 550 #JLPT_N2考试专项', txDate: formatYmd(day1));
    engine.recordFromDsl('牛奶 28 + 排针 15 = 35', txDate: formatYmd(day2));

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    expect(find.textContaining('原价 ¥43.00'), findsNothing);
    await tester.tap(find.text(formatDateGroupHeader(day2, 1)));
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

    final filterBtn = find.text('查流水').last;
    await tester.ensureVisible(filterBtn);
    await tester.tap(filterBtn);
    await tester.pumpAndSettle();

    expect(find.text('N2报名费'), findsOneWidget);
    expect(find.textContaining('原价 ¥43.00'), findsNothing);
  });

  testWidgets(
      'Recurring Rules segment handles empty state, adding recurring rule without pools, and honest unreachable HTTP sync error',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);

    final offlineEngine = FlutterLedgerEngine(
      httpPost: (_, __, {headers}) async =>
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
    expect(find.byType(MorphEmptyState), findsOneWidget);
    expect(find.text('创建周期规则'), findsOneWidget);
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
      of: find.byType(MorphAlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(ruleFields.at(0), '校园网月租');
    await tester.enterText(ruleFields.at(1), '30.00');
    await tester.tap(find.text('保存规则'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.text('校园网月租'), findsOneWidget);
    expect(find.byType(MorphGroupedSection), findsOneWidget);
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
    expect(find.byType(MorphAlertDialog), findsNothing);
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

  testWidgets(
      'Timeline renders both platform_discount and payment_discount on TransactionCard, summary strip, and edit dialog',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    final today = getLocalTodayDateStr();
    final todayDt = DateTime.parse(today);
    final pastDt =
        DateTime(todayDt.year, todayDt.month, todayDt.day).subtract(const Duration(days: 3));
    final pastGroupLabel = formatDateGroupHeader(pastDt, 1);

    // DSL minus bills use platform_discount; `=` total overrides use payment_discount; undiscounted bills omit 原价
    engine.recordFromDsl('洗衣服 3-1', txDate: today);
    engine.recordFromDsl('里脊饼 5.76-0.15', txDate: today);
    engine.recordFromDsl('牛奶 28 + 排针 15 = 35', txDate: today);
    engine.recordFromDsl('米线 8.88', txDate: today);
    engine.recordFromDsl('历史早餐 6.00', txDate: formatYmd(pastDt));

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
    final expectedDateGroup = formatDateGroupHeader(todayDt, 4);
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
    expect(find.text('省 ¥9.15'), findsOneWidget);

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
      of: find.byType(MorphAlertDialog),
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
      (t) =>
          (t['header'] as Map<String, dynamic>)['merchant_or_note'] == '洗衣服',
    );
    final eh = edited['header'] as Map<String, dynamic>;
    expect(eh['discount'], '0.50');
    expect(eh.containsKey('platform_discount'), isFalse);
    expect(eh.containsKey('payment_discount'), isFalse);
    expect(eh['total_net'], '2.50');
    expect(find.text('省 ¥0.50'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('省 ¥8.65'), findsOneWidget);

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
        'created_at':
            DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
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
    expect(find.text('省 ¥9.30'), findsOneWidget);

    // Non-today date groups start collapsed by default, auto-expand on search, and toggle on tap
    expect(find.text('历史早餐'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '历史');
    await tester.pumpAndSettle();
    expect(find.text('历史早餐'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();
    expect(find.text('历史早餐'), findsNothing);

    // Dismiss transient save snackbar before scrolling/tapping the bottom-most group header
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text(pastGroupLabel),
      find.byType(CustomScrollView),
      const Offset(0, -200),
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.tap(find.text(pastGroupLabel));
    await tester.pumpAndSettle();
    expect(find.text('历史早餐'), findsOneWidget);
    await tester.tap(find.text(pastGroupLabel));
    await tester.pumpAndSettle();
    expect(find.text('历史早餐'), findsNothing);
  });
}

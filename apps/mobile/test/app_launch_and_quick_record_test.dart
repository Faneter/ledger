import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/overview/daily_allowance_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart' show MorphAlertDialog;

import 'test_helpers.dart';

void main() {
  testWidgets(
      'App launches cleanly with zero default seed data, no AppBar app name, and no inline quick-record card on OverviewTab',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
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

    // OverviewTab omits inline quick-record card (FAB is sufficient) & shows stacked dual cards
    expect(find.textContaining('极速记账 DSL'), findsNothing);
    expect(find.text('拆单/键盘'), findsNothing);
    expect(find.byType(MonthlyOverviewCard), findsOneWidget);
    expect(find.byType(TodayDecisionCard), findsOneWidget);
    expect(find.textContaining('全月总览'), findsOneWidget);
    expect(find.text('今日生活日均'), findsOneWidget);
    expect(find.text('基准线 ¥0.00/天'), findsOneWidget);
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
    expect(find.byTooltip('记一笔'), findsOneWidget);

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
    await tester.tap(find.byTooltip('记一笔'));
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
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('记一笔'));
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
    expect(find.text('已支净额 ¥50.00'), findsOneWidget);
    expect(find.text('今日已花 ¥28.00'), findsOneWidget);
  });

  testWidgets(
      'Mastercard FX pre-auth hold shows pending banner and settles via SettleFxDialog on clean engine',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('记一笔'));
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
          of: find.byType(MorphAlertDialog),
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
}

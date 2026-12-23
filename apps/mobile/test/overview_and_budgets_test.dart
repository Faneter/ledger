import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/budgets_tab.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/overview/daily_allowance_card.dart';
import 'package:geek_ledger_mobile/src/overview/pool_water_card.dart';
import 'package:geek_ledger_mobile/src/overview_tab.dart';
import 'package:geek_ledger_mobile/src/widgets/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart' show MorphAlertDialog;

import 'test_helpers.dart';

void main() {
  testWidgets(
      'Switching month via visual calendar month-picker widget (no TextField), creating monthly pool, and creating detached project budget work cleanly',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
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
        of: find.byType(MorphAlertDialog),
        matching: find.byType(TextField),
      ),
      findsNothing,
    );

    // Step to next year and select 12月
    await tester.tap(find.byTooltip('Next year'));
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
      of: find.byType(MorphAlertDialog),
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

    expect(find.text('新建专项预算'), findsOneWidget);
    final addProjBtn = find.text('新增专项');
    await tester.ensureVisible(addProjBtn);
    await tester.tap(addProjBtn);
    await tester.pumpAndSettle();
    expect(find.text('新增跨期独立专项预算'), findsOneWidget);
    expect(find.text('关联预算池'), findsNothing);

    final projFields = find.descendant(
      of: find.byType(MorphAlertDialog),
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
      'PoolWaterCard renders remaining/overspend percentage, dual-segment discount progress bar with time marker, and 3-column single-line tabular footer',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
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
    expect(
      dailyBar.timeProgress,
      closeTo(computeMonthTimeProgress(currentYm)!, 1e-6),
    );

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
      'DailyAllowanceCard renders stacked MonthlyOverviewCard and TodayDecisionCard with layered bars, methodology dialog, and bottom clearance',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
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
    // POOL_DAILY remaining 389.38, today daily saved 40.00.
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
    final dailyRem = todayMetrics['todayDailyPoolRemaining'] as String;
    final dailyOver = todayMetrics['todayDailyOverBaseline'] as String;
    final isDailyOver = todayMetrics['isTodayDailyOverBaseline'] == true;
    final expectedStatusLabel =
        isDailyOver ? '超支 ¥$dailyOver' : '余 ¥$dailyRem';

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // Stacked dual-card architecture without internal enum exposure
    expect(find.byType(DailyAllowanceCard), findsOneWidget);
    expect(find.byType(MonthlyOverviewCard), findsOneWidget);
    expect(find.byType(TodayDecisionCard), findsOneWidget);
    expect(find.textContaining('POOL_DAILY'), findsNothing);
    expect(find.textContaining('公式:'), findsNothing);

    // Card 1: MonthlyOverviewCard
    expect(find.text('全月总览 · 剩 $remDays 天'), findsOneWidget);
    expect(find.text('本月已省 ¥70.03'), findsOneWidget);
    expect(find.text('余 ¥547.07'), findsOneWidget);
    expect(find.text('剩 36.5%'), findsOneWidget);
    expect(find.text('总额 ¥1500.00'), findsOneWidget);
    expect(find.text('已支净额 ¥952.93'), findsOneWidget);

    final heroBar = tester.widget<SegmentedBudgetProgressBar>(
      find.descendant(
        of: find.byType(MonthlyOverviewCard),
        matching: find.byType(SegmentedBudgetProgressBar),
      ),
    );
    expect(heroBar.label, '全月总预算已用比例');
    expect(heroBar.barHeight, 11.0);
    expect(heroBar.spentRatio, closeTo(952.93 / 1500.00, 1e-4));
    expect(heroBar.discountRatio, closeTo(70.03 / 1500.00, 1e-4));
    expect(heroBar.timeProgress, isNotNull);
    expect(
      heroBar.timeProgress,
      closeTo(computeMonthTimeProgress(currentYm)!, 1e-6),
    );

    // Card 2: TodayDecisionCard (deduplicated top row + methodology dialog + single bottom-right capsule)
    expect(find.text('今日生活日均'), findsOneWidget);
    expect(find.text('基准线 ¥$dailyAvail/天'), findsOneWidget);
    expect(find.text('今日已花 ¥410.62'), findsOneWidget);
    expect(find.text(expectedStatusLabel), findsOneWidget);
    expect(find.textContaining('今日余'), findsNothing);
    expect(find.textContaining('今省'), findsNothing);

    await tester.tap(find.byIcon(Icons.info_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.text('今日生活日均口径说明'), findsOneWidget);
    expect(find.textContaining('(日常池剩余 ÷ 剩余天数)'), findsOneWidget);
    expect(find.textContaining('project_tag_id IS NULL'), findsOneWidget);
    expect(find.textContaining('POOL_DAILY'), findsNothing);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    final dailyBar = tester.widget<DailyBudgetProgressBar>(
      find.descendant(
        of: find.byType(TodayDecisionCard),
        matching: find.byType(DailyBudgetProgressBar),
      ),
    );
    expect(dailyBar.label, '今日日常预算已用比例');
    expect(dailyBar.barHeight, 11.0);

    final monthHeroText = tester.widget<Text>(find.text('余 ¥547.07'));
    final monthPctText = tester.widget<Text>(find.text('剩 36.5%'));
    final monthTotalText = tester.widget<Text>(find.text('总额 ¥1500.00'));
    final monthSpentText = tester.widget<Text>(find.text('已支净额 ¥952.93'));
    final todayDailyPoolSpentText =
        tester.widget<Text>(find.text('今日已花 ¥410.62'));
    final baselineText = tester.widget<Text>(find.text('基准线 ¥$dailyAvail/天'));

    expect(monthHeroText.style?.fontSize, greaterThanOrEqualTo(22));
    if (isDailyOver) {
      expect(todayDailyPoolSpentText.style?.color, const Color(0xFFD97706));
      expect(todayDailyPoolSpentText.style?.fontWeight, FontWeight.w700);
      expect(dailyBar.isOverspent, isTrue);
    }

    for (final w in <Text>[
      monthHeroText,
      monthPctText,
      monthTotalText,
      monthSpentText,
      todayDailyPoolSpentText,
      baselineText,
    ]) {
      expect(w.maxLines, 1);
      expect(
        w.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    }

    // Adding, editing, and deleting a today daily-pool transaction must keep 基准线 constant
    final extraTx = engine.recordManualTransaction(
      amount: '20.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '下午茶',
      txDate: today,
    );
    await tester.pumpAndSettle();
    expect(find.text('基准线 ¥$dailyAvail/天'), findsOneWidget);
    expect(find.text('今日已花 ¥430.62'), findsOneWidget);
    expect(find.text('已支净额 ¥972.93'), findsOneWidget);

    final extraTxId = (extraTx['header'] as Map<String, dynamic>)['id'] as String;
    engine.updateTransaction(extraTxId, <String, dynamic>{'total_gross': '30.00'});
    await tester.pumpAndSettle();
    expect(find.text('基准线 ¥$dailyAvail/天'), findsOneWidget);
    expect(find.text('今日已花 ¥440.62'), findsOneWidget);
    expect(find.text('已支净额 ¥982.93'), findsOneWidget);

    engine.deleteTransaction(extraTxId);
    await tester.pumpAndSettle();
    expect(find.text('基准线 ¥$dailyAvail/天'), findsOneWidget);
    expect(find.text('今日已花 ¥410.62'), findsOneWidget);
    expect(find.text('已支净额 ¥952.93'), findsOneWidget);

    // Non-daily pool spend affects Card 1 已支净额 but not Card 2 daily-pool 今日已花
    final flexTx = engine.recordManualTransaction(
      amount: '15.00',
      budgetPoolId: 'POOL_FLEX',
      merchantOrNote: '弹性加餐',
      txDate: today,
    );
    await tester.pumpAndSettle();
    expect(find.text('今日已花 ¥410.62'), findsOneWidget);
    expect(find.text('已支净额 ¥967.93'), findsOneWidget);
    engine.deleteTransaction(
      (flexTx['header'] as Map<String, dynamic>)['id'] as String,
    );
    await tester.pumpAndSettle();
    expect(find.text('今日已花 ¥410.62'), findsOneWidget);
    expect(find.text('已支净额 ¥952.93'), findsOneWidget);

    // Bottom clearance >= 96 prevents +FAB overlap
    final listView = tester.widget<ListView>(
      find.descendant(
        of: find.byType(OverviewTab),
        matching: find.byType(ListView),
      ),
    );
    expect((listView.padding as EdgeInsets).bottom, greaterThanOrEqualTo(96));
    expect(tester.takeException(), isNull);

    // Zero-discount state skips discount segment on MonthlyOverviewCard bar and omits 今省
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
        of: find.byType(MonthlyOverviewCard),
        matching: find.byType(SegmentedBudgetProgressBar),
      ),
    );
    expect(zeroHeroBar.spentRatio, closeTo(0.2, 1e-4));
    expect(zeroHeroBar.discountRatio, 0.0);
    expect(find.textContaining('今省'), findsNothing);

    // Zero today spend renders 今日已花 ¥0.00 without warning highlight and shows 余 ¥... capsule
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
    final zeroSpentText = tester.widget<Text>(find.text('今日已花 ¥0.00'));
    expect(zeroSpentText.style?.color, isNot(const Color(0xFFD97706)));
    expect(find.textContaining('超支 ¥'), findsNothing);
    final statusBadge = tester.widget<LedgerBadge>(
      find.descendant(
        of: find.byType(TodayDecisionCard),
        matching: find.byType(LedgerBadge),
      ),
    );
    expect(statusBadge.label, startsWith('余 ¥'));
  });
}

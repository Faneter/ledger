import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/overview/daily_allowance_card.dart';
import 'package:geek_ledger_mobile/src/overview_tab.dart';
import 'package:geek_ledger_mobile/src/widgets/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart' show MorphCard;

import 'test_helpers.dart';

void main() {
  group('Overview dual-card state aggregation', () {
    test(
        'getOverviewTodayMetrics aggregates rollover, discount conservation, pending holds, and clamps negative baseline',
        () {
      final engine = FlutterLedgerEngine();
      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '高频饮食池',
        poolType: 'DAILY',
        rolloverStrategy: 'ACCUMULATE',
        isMonthlyBudget: true,
      );
      engine.upsertBudgetPool(
        id: 'POOL_FLEX',
        name: '弹性发展池',
        poolType: 'FLEX',
        rolloverStrategy: 'ACCUMULATE',
        isMonthlyBudget: true,
      );
      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_DAILY',
        baseAllocation: '620.00',
        rolloverFromPrev: '120.00',
      );
      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_FLEX',
        baseAllocation: '400.00',
        rolloverFromPrev: '-20.50',
      );

      // 1. DSL '-' populates platform_discount (voucher/platform reduction)
      engine.recordFromDsl(
        '午餐套餐 35 - 5',
        txDate: '2026-12-18',
        itemTargetOverrides: <int, Map<String, String?>>{
          0: <String, String?>{'budget_pool_id': 'POOL_DAILY'},
        },
      );
      // 2. DSL '=' populates payment_discount (order-direct / bundle discount)
      engine.recordFromDsl(
        '牛奶 20 + 排针 15 = 30',
        txDate: '2026-12-18',
        primaryItemOverrideIndex: 1,
        itemTargetOverrides: <int, Map<String, String?>>{
          0: <String, String?>{'budget_pool_id': 'POOL_DAILY'},
          1: <String, String?>{'budget_pool_id': 'POOL_FLEX'},
        },
      );
      // 3. Project-tagged transaction must be excluded from monthly pools & daily baseline
      final proj = engine.upsertProjectTag(name: '考试专项', targetBudget: '500.00');
      engine.recordManualTransaction(
        amount: '200.00',
        discount: '10.00',
        budgetPoolId: 'POOL_DAILY',
        projectTagId: proj['id'] as String,
        merchantOrNote: '报名费',
        txDate: '2026-12-18',
      );
      // 4. Foreign-currency PENDING_HOLD transaction (0% cashback for exact discount test)
      final holdTx = engine.recordManualTransaction(
        amount: '10.00',
        currency: 'USD',
        holdAmountCny: '73.50',
        fxCashbackRate: '0.00',
        budgetPoolId: 'POOL_FLEX',
        merchantOrNote: 'CloudHost',
        txDate: '2026-12-17',
      );

      final metrics = engine.getOverviewTodayMetrics('2026-12', '2026-12-18');
      expect(metrics['totalMonthlyRollover'], '99.50');
      expect(metrics['hasMonthlyRollover'], isTrue);
      expect(metrics['totalMonthlyBudget'], '1119.50');
      expect(metrics['totalMonthlySaved'], '10.00');
      expect(metrics['monthlyVoucherSaved'], '5.00');
      expect(metrics['monthlyOrderDiscountSaved'], '5.00');
      expect(metrics['todayDailyPoolSpent'], '50.00'); // 30.00 + 20.00
      expect(metrics['todayDailyPoolSaved'], '5.00'); // from 午餐套餐 35 - 5
      expect(metrics['monthlyPendingHoldCount'], 1);
      expect(metrics['monthlyPendingHoldTotal'], '73.50');
      expect(metrics['daysInMonth'], 31);
      expect(metrics['elapsedDays'], 18);
      expect(metrics['remainingDays'], 14);

      // Yesterday closing = 740 - 0 = 740.00 (since 50 spent today) -> 740 / 14 = 52.86
      expect(metrics['yesterdayClosingRemaining'], '740.00');
      expect(metrics['dailyAllowance'], '52.86');
      expect(metrics['todayDailyPoolRemaining'], '2.86');
      expect(metrics['isTodayDailyOverBaseline'], isFalse);

      // Settle FX clears pending hold count/total
      engine.settleMastercardTransaction(
        (holdTx['header'] as Map<String, dynamic>)['id'] as String,
        '71.00',
        cashbackRate: '0.00',
      );
      final afterSettle = engine.getOverviewTodayMetrics('2026-12', '2026-12-18');
      expect(afterSettle['monthlyPendingHoldCount'], 0);
      expect(afterSettle['monthlyPendingHoldTotal'], '0.00');

      // Negative yesterday-closing daily pool balance clamps dailyAllowance to 0.00
      final negEngine = FlutterLedgerEngine();
      negEngine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常',
        poolType: 'DAILY',
        isMonthlyBudget: true,
      );
      negEngine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_DAILY',
        baseAllocation: '100.00',
      );
      negEngine.recordManualTransaction(
        amount: '180.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '昨日聚餐',
        txDate: '2026-12-17',
      );
      negEngine.recordManualTransaction(
        amount: '15.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '今日早餐',
        txDate: '2026-12-18',
      );
      final negMetrics = negEngine.getOverviewTodayMetrics('2026-12', '2026-12-18');
      expect(negMetrics['yesterdayClosingRemaining'], '-80.00');
      expect(negMetrics['dailyAllowance'], '0.00');
      expect(negMetrics['todayDailyPoolRemaining'], '-15.00');
      expect(negMetrics['todayDailyOverBaseline'], '15.00');
      expect(negMetrics['isTodayDailyOverBaseline'], isTrue);
    });
  });

  group('Overview dual-card UI & interactions', () {
    testWidgets(
        'Card 1 rollover badges, savings breakdown sheet, pending hold badge + settle flow, and Card 2 overspend/normal states',
        (WidgetTester tester) async {
      await setPhoneViewport(tester);
      final engine = FlutterLedgerEngine();
      final today = getLocalTodayDateStr();
      final currentYm = today.substring(0, 7);

      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '日常饮食池',
        poolType: 'DAILY',
        rolloverStrategy: 'ACCUMULATE',
        isMonthlyBudget: true,
      );
      engine.setMonthlyBudget(
        yearMonth: currentYm,
        poolId: 'POOL_DAILY',
        baseAllocation: '1200.00',
        rolloverFromPrev: '120.00',
      );

      // Platform voucher discount (5.00) + order direct discount (3.00)
      engine.recordFromDsl(
        '外卖午饭 25 - 5',
        txDate: today,
        itemTargetOverrides: <int, Map<String, String?>>{
          0: <String, String?>{'budget_pool_id': 'POOL_DAILY'},
        },
      );
      engine.recordFromDsl(
        '晚餐便当 20 = 17',
        txDate: today,
        itemTargetOverrides: <int, Map<String, String?>>{
          0: <String, String?>{'budget_pool_id': 'POOL_DAILY'},
        },
      );
      // Pending FX hold in current month
      engine.recordManualTransaction(
        amount: '5.00',
        currency: 'USD',
        holdAmountCny: '36.75',
        fxCashbackRate: '0.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: 'Figma',
        txDate: today,
      );

      await tester.pumpWidget(GeekLedgerApp(engine: engine));
      await tester.pumpAndSettle();

      // Consistent vertical gap (14dp) and unified surface/border between Card 1 and Card 2
      final card1Rect = tester.getRect(find.byType(MonthlyOverviewCard));
      final card2Rect = tester.getRect(find.byType(TodayDecisionCard));
      expect(card2Rect.top - card1Rect.bottom, closeTo(14.0, 0.1));

      final card1Widget = tester.widget<MorphCard>(
        find.descendant(
          of: find.byType(MonthlyOverviewCard),
          matching: find.byType(MorphCard),
        ),
      );
      final card2Widget = tester.widget<MorphCard>(
        find.descendant(
          of: find.byType(TodayDecisionCard),
          matching: find.byType(MorphCard),
        ),
      );
      expect(card1Widget.backgroundColor, card2Widget.backgroundColor);
      expect(card1Widget.borderRadius, card2Widget.borderRadius);
      expect(card1Widget.padding, card2Widget.padding);

      // Rollover inline secondary text (NOT a capsule) + savings pill + pending hold badge on Card 1
      expect(find.text('含滚存 +¥120'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('含滚存 +¥120'),
          matching: find.byType(LedgerBadge),
        ),
        findsNothing,
      );
      expect(find.text('本月已省 ¥8.00'), findsOneWidget);
      expect(find.text('含冻结 ¥36.75'), findsOneWidget);

      // Card 2 normal state renders single 余 ¥... capsule and omits redundant 今日余/今省
      expect(find.textContaining('今日余'), findsNothing);
      expect(find.textContaining('今省'), findsNothing);
      final normalStatusBadge = tester.widget<LedgerBadge>(
        find.descendant(
          of: find.byType(TodayDecisionCard),
          matching: find.byType(LedgerBadge),
        ),
      );
      expect(normalStatusBadge.label, startsWith('余 ¥'));

      // Tap green savings pill -> breakdown bottom sheet
      await tester.tap(find.text('本月已省 ¥8.00'));
      await tester.pumpAndSettle();
      expect(find.text('本月已省明细'), findsOneWidget);
      expect(find.text('券核销 / 平台满减'), findsOneWidget);
      expect(find.text('¥5.00'), findsOneWidget);
      expect(find.text('订单直减 / 凑单返现'), findsOneWidget);
      expect(find.text('¥3.00'), findsOneWidget);
      await tester.tapAt(const Offset(180, 100));
      await tester.pumpAndSettle();

      // Tap pending hold badge -> sheet -> 去清算 -> SettleFxDialog
      await tester.tap(find.text('含冻结 ¥36.75'));
      await tester.pumpAndSettle();
      expect(find.text('本月待清算外币预授权 (1)'), findsOneWidget);
      await tester.tap(find.text('去清算'));
      await tester.pumpAndSettle();
      expect(find.text('万事达外币预授权清算'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // Negative rollover shows 含抵扣 -¥45.50
      engine.setMonthlyBudget(
        yearMonth: currentYm,
        poolId: 'POOL_DAILY',
        baseAllocation: '1200.00',
        rolloverFromPrev: '-45.50',
      );
      await tester.pumpAndSettle();
      expect(find.text('含抵扣 -¥45.50'), findsOneWidget);

      // Zero rollover hides rollover badge completely
      engine.setMonthlyBudget(
        yearMonth: currentYm,
        poolId: 'POOL_DAILY',
        baseAllocation: '1200.00',
        rolloverFromPrev: '0.00',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('含滚存'), findsNothing);
      expect(find.textContaining('含抵扣'), findsNothing);

      // Card 2 overspend state when daily spend exceeds baseline
      engine.recordManualTransaction(
        amount: '400.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '大额采购',
        txDate: today,
      );
      await tester.pumpAndSettle();
      final overBar = tester.widget<DailyBudgetProgressBar>(
        find.byType(DailyBudgetProgressBar),
      );
      expect(overBar.isOverspent, isTrue);
      expect(overBar.overflowSegmentRatio, greaterThan(0.0));
      expect(find.textContaining('超支 ¥'), findsOneWidget);
    });

    testWidgets(
        '360dp narrow viewport at 1.2x font scale renders single-line labels with zero wrapping or clipping',
        (WidgetTester tester) async {
      await setPhoneViewport(tester);
      final engine = FlutterLedgerEngine();
      final today = getLocalTodayDateStr();
      final currentYm = today.substring(0, 7);

      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '高频饮食与洗护池',
        poolType: 'DAILY',
        rolloverStrategy: 'ACCUMULATE',
        isMonthlyBudget: true,
      );
      engine.upsertBudgetPool(
        id: 'POOL_FLEX',
        name: '月度弹性发展池',
        poolType: 'FLEX',
        rolloverStrategy: 'ACCUMULATE',
        isMonthlyBudget: true,
      );
      engine.setMonthlyBudget(
        yearMonth: currentYm,
        poolId: 'POOL_DAILY',
        baseAllocation: '900.00',
        rolloverFromPrev: '250.50',
      );
      engine.recordFromDsl(
        '大餐聚会 1280 - 80',
        txDate: today,
        itemTargetOverrides: <int, Map<String, String?>>{
          0: <String, String?>{'budget_pool_id': 'POOL_DAILY'},
        },
      );
      engine.recordManualTransaction(
        amount: '12.34',
        currency: 'USD',
        holdAmountCny: '90.62',
        fxCashbackRate: '0.00',
        budgetPoolId: 'POOL_FLEX',
        merchantOrNote: 'Server',
        txDate: today,
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 780),
            textScaler: TextScaler.linear(1.2),
          ),
          child: GeekLedgerApp(engine: engine),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final card1Rect = tester.getRect(find.byType(MonthlyOverviewCard));
      final card2Rect = tester.getRect(find.byType(TodayDecisionCard));

      void expectSingleLineWithin(Finder finder, Rect bounds) {
        expect(finder, findsOneWidget);
        final rect = tester.getRect(finder);
        expect(rect.left, greaterThanOrEqualTo(bounds.left - 0.1));
        expect(rect.right, lessThanOrEqualTo(bounds.right + 0.1));
        final textWidget = tester.widget<Text>(finder);
        final fontSize = textWidget.style?.fontSize ?? 14.0;
        expect(rect.height, lessThanOrEqualTo(fontSize * 1.2 * 1.8));
      }

      expectSingleLineWithin(find.textContaining('全月总览 · 剩 '), card1Rect);
      expectSingleLineWithin(find.text('含滚存 +¥250.50'), card1Rect);
      expectSingleLineWithin(find.text('本月已省 ¥80.00'), card1Rect);
      expectSingleLineWithin(find.text('总额 ¥1150.50'), card1Rect);
      expectSingleLineWithin(find.textContaining('已支净额 ¥'), card1Rect);

      expectSingleLineWithin(find.text('今日生活日均'), card2Rect);
      expectSingleLineWithin(find.textContaining('基准线 ¥'), card2Rect);
      expectSingleLineWithin(find.text('今日已花 ¥1200.00'), card2Rect);
      expectSingleLineWithin(find.textContaining('超支 ¥'), card2Rect);
    });

    testWidgets(
        '360dp narrow viewport at 1.3x font scale renders all badges with zero overflow and FAB clearance >= 96',
        (WidgetTester tester) async {
      await setPhoneViewport(tester);
      final engine = FlutterLedgerEngine();
      final today = getLocalTodayDateStr();
      final currentYm = today.substring(0, 7);

      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        name: '高频饮食与洗护池',
        poolType: 'DAILY',
        rolloverStrategy: 'ACCUMULATE',
        isMonthlyBudget: true,
      );
      engine.upsertBudgetPool(
        id: 'POOL_FLEX',
        name: '月度弹性发展池',
        poolType: 'FLEX',
        rolloverStrategy: 'ACCUMULATE',
        isMonthlyBudget: true,
      );
      engine.setMonthlyBudget(
        yearMonth: currentYm,
        poolId: 'POOL_DAILY',
        baseAllocation: '900.00',
        rolloverFromPrev: '250.50',
      );
      engine.recordFromDsl(
        '大餐聚会 1280 - 80',
        txDate: today,
        itemTargetOverrides: <int, Map<String, String?>>{
          0: <String, String?>{'budget_pool_id': 'POOL_DAILY'},
        },
      );
      engine.recordManualTransaction(
        amount: '12.34',
        currency: 'USD',
        holdAmountCny: '90.62',
        fxCashbackRate: '0.00',
        budgetPoolId: 'POOL_FLEX',
        merchantOrNote: 'Server',
        txDate: today,
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 780),
            textScaler: TextScaler.linear(1.3),
          ),
          child: GeekLedgerApp(engine: engine),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(MonthlyOverviewCard), findsOneWidget);
      expect(find.byType(TodayDecisionCard), findsOneWidget);
      expect(find.text('含滚存 +¥250.50'), findsOneWidget);
      expect(find.text('本月已省 ¥80.00'), findsOneWidget);
      expect(find.text('含冻结 ¥90.62'), findsOneWidget);
      expect(find.textContaining('超支 ¥'), findsOneWidget);

      final listView = tester.widget<ListView>(
        find.descendant(
          of: find.byType(OverviewTab),
          matching: find.byType(ListView),
        ),
      );
      expect((listView.padding as EdgeInsets).bottom, greaterThanOrEqualTo(96));
    });
  });
}

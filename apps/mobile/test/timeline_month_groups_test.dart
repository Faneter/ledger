import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/app_theme.dart' show kUiStyleCupertino;
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/timeline/transaction_card.dart';
import 'package:geek_ledger_mobile/src/timeline_tab.dart';
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphCollapsibleCard,
        MorphCollapsibleChevronPosition,
        MorphCollapsibleHeader;

import 'test_helpers.dart';

bool _hasHighlightedSpan(Text textWidget) {
  final span = textWidget.textSpan;
  if (span is! TextSpan) return false;
  bool walk(InlineSpan s) {
    if (s is TextSpan) {
      if (s.style?.backgroundColor != null) return true;
      final children = s.children;
      if (children != null) {
        for (final child in children) {
          if (walk(child)) return true;
        }
      }
    }
    return false;
  }

  return walk(span);
}

void main() {
  testWidgets(
      'Summary bar hides zero savings, keeps single-line tabular layout at 360dp/1.3x, and right-aligns savings badge',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    final today = getLocalTodayDateStr();

    engine.recordManualTransaction(
      amount: '120.50',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '无优惠午餐',
      txDate: today,
    );
    engine.recordManualTransaction(
      amount: '300.00',
      txType: 'INCOME',
      merchantOrNote: '兼职收入',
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

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey<String>('timeline_summary_saved_badge')),
      findsNothing,
    );

    final countWidget = tester.widget<Text>(find.text('2 笔'));
    expect(
      countWidget.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
    final summaryBarFinder =
        find.byKey(const ValueKey<String>('timeline_summary_bar'));
    final line1Finder = find.descendant(
      of: summaryBarFinder,
      matching: find.text('支出 ¥120.50 · 收入 +¥300.00'),
    );
    expect(line1Finder, findsOneWidget);
    final line1Widget = tester.widget<Text>(line1Finder);
    expect(
      line1Widget.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );

    // Add discounted transaction -> savings badge appears neatly right-aligned on line 2
    engine.recordFromDsl('外卖大单 1888.88 - 248.22', txDate: today);
    engine.upsertBudgetPool(id: 'POOL_DAILY', name: '日常');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final summaryRect = tester.getRect(summaryBarFinder);
    final countFinder = find.text('3 笔');
    final line1AfterFinder = find.descendant(
      of: summaryBarFinder,
      matching: find.text('支出 ¥1761.16 · 收入 +¥300.00'),
    );
    final savedBadgeFinder =
        find.byKey(const ValueKey<String>('timeline_summary_saved_badge'));
    final savedTextFinder = find.descendant(
      of: savedBadgeFinder,
      matching: find.text('省 ¥248.22'),
    );

    expect(countFinder, findsOneWidget);
    expect(line1AfterFinder, findsOneWidget);
    expect(savedBadgeFinder, findsOneWidget);
    expect(savedTextFinder, findsOneWidget);

    final countRect = tester.getRect(countFinder);
    final line1Rect = tester.getRect(line1AfterFinder);
    final badgeRect = tester.getRect(savedBadgeFinder);

    final countFont = tester.widget<Text>(countFinder).style?.fontSize ?? 13.0;
    final line1Font =
        tester.widget<Text>(line1AfterFinder).style?.fontSize ?? 12.0;
    final savedTextWidget = tester.widget<Text>(savedTextFinder);
    final savedFont = savedTextWidget.style?.fontSize ?? 11.0;

    expect(
      savedTextWidget.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
    expect(countRect.height, lessThanOrEqualTo(countFont * 1.3 * 1.8));
    expect(line1Rect.height, lessThanOrEqualTo(line1Font * 1.3 * 1.8));
    expect(badgeRect.height, lessThanOrEqualTo(savedFont * 1.3 * 1.8 + 8));
    expect(line1Rect.right, lessThanOrEqualTo(summaryRect.right + 0.5));
    expect(badgeRect.right, lessThanOrEqualTo(summaryRect.right + 0.5));
    expect((line1Rect.right - badgeRect.right).abs(), lessThanOrEqualTo(4.0));
    expect(badgeRect.top, greaterThanOrEqualTo(line1Rect.bottom - 1.0));
  });

  testWidgets(
      'Month-to-date collapsible hierarchy preserves all >200 txs, shows pending badge, syncs with top month picker, and adds no view toggle',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    final todayStr = getLocalTodayDateStr();
    final todayDt = DateTime.parse(todayStr);
    final currentYm = formatYm(todayDt);
    final currentOtherDt = todayDt.day > 1
        ? DateTime(todayDt.year, todayDt.month, 1)
        : DateTime(todayDt.year, todayDt.month, 2);
    final prevDt1 = DateTime(todayDt.year, todayDt.month - 1, 15);
    final prevYm1 = formatYm(prevDt1);
    final prevDt2 = DateTime(todayDt.year, todayDt.month - 2, 10);
    final prevYm2 = formatYm(prevDt2);

    // Seed 206 transactions across 3 months (>200 legacy cap)
    engine.runBatch(() {
      engine.recordManualTransaction(
        amount: '12.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '当月今日咖啡',
        txDate: todayStr,
      );
      for (var i = 0; i < 179; i++) {
        engine.recordManualTransaction(
          amount: '1.00',
          budgetPoolId: 'POOL_DAILY',
          merchantOrNote: '当月常规_$i',
          txDate: formatYmd(currentOtherDt),
        );
      }
      for (var i = 0; i < 20; i++) {
        engine.recordManualTransaction(
          amount: '2.00',
          budgetPoolId: 'POOL_DAILY',
          merchantOrNote: '上月消费_$i',
          txDate: formatYmd(prevDt1),
        );
      }
      engine.recordManualTransaction(
        amount: '10.00',
        currency: 'USD',
        fxCashbackRate: '0.00',
        budgetPoolId: 'POOL_FLEX',
        merchantOrNote: '上月外币冻结单',
        txDate: formatYmd(prevDt1),
      );
      for (var i = 0; i < 5; i++) {
        engine.recordManualTransaction(
          amount: '5.00',
          budgetPoolId: 'POOL_DAILY',
          merchantOrNote: '前月历史_$i',
          txDate: formatYmd(prevDt2),
        );
      }
    });

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    // No 按日 / 按月 view switcher added; top AppBar month picker remains
    expect(find.text('按日'), findsNothing);
    expect(find.text('按月'), findsNothing);
    expect(find.text(currentYm), findsOneWidget);

    // Current month is expanded by default (shows today's date group + card)
    final todayDateHeader = formatDateGroupHeader(todayDt, 1);
    final prev1DateHeader = formatDateGroupHeader(prevDt1, 21);
    expect(
      find.textContaining(formatMonthGroupLabel(currentYm)),
      findsOneWidget,
    );
    expect(find.text(todayDateHeader), findsOneWidget);
    expect(find.text('当月今日咖啡'), findsOneWidget);

    // Historical months are present (not truncated at 200) and collapsed by default
    final prev1MonthFinder =
        find.byKey(ValueKey<String>('month_group_$prevYm1'));
    final prev2MonthFinder =
        find.byKey(ValueKey<String>('month_group_$prevYm2'));
    await tester.dragUntilVisible(
      prev1MonthFinder,
      find.byType(CustomScrollView),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(prev1MonthFinder, findsOneWidget);
    expect(prev2MonthFinder, findsOneWidget);
    final prev1HeaderInitial =
        tester.widget<MorphCollapsibleHeader>(prev1MonthFinder);
    expect(prev1HeaderInitial.expanded, isFalse);
    expect(prev1HeaderInitial.highlighted, isFalse);
    expect(prev1HeaderInitial.title, contains(formatMonthGroupLabel(prevYm1)));
    expect(prev1HeaderInitial.summary, isNotNull);
    expect(
      prev1HeaderInitial.chevronPosition,
      MorphCollapsibleChevronPosition.trailing,
    );
    expect(find.text(prev1DateHeader), findsNothing);
    expect(find.text('上月外币冻结单'), findsNothing);
    expect(find.text('前月历史_0'), findsNothing);

    // Pending/frozen badge appears only on prevYm1
    expect(
      find.byKey(ValueKey<String>('month_pending_badge_$prevYm1')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey<String>('month_pending_badge_$prevYm1')),
        matching: find.text('待清算 1'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey<String>('month_pending_badge_$currentYm')),
      findsNothing,
    );
    expect(
      find.byKey(ValueKey<String>('month_pending_badge_$prevYm2')),
      findsNothing,
    );

    // Toggle prevYm1 month -> expands its date header (card still collapsed), then tap date header
    await tester.tap(prev1MonthFinder);
    await tester.pumpAndSettle();
    expect(
      tester.widget<MorphCollapsibleHeader>(prev1MonthFinder).expanded,
      isTrue,
    );
    expect(find.byType(MorphCollapsibleHeader), findsAtLeastNWidgets(2));
    expect(find.text(prev1DateHeader), findsOneWidget);
    expect(find.text('上月外币冻结单'), findsNothing);

    await tester.tap(find.text(prev1DateHeader));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('上月外币冻结单'),
      find.byType(CustomScrollView),
      const Offset(0, -200),
    );
    expect(find.text('上月外币冻结单'), findsOneWidget);

    // Collapse prevYm1 back up
    await tester.dragUntilVisible(
      prev1MonthFinder,
      find.byType(CustomScrollView),
      const Offset(0, 200),
    );
    await tester.tap(prev1MonthFinder);
    await tester.pumpAndSettle();
    expect(
      tester.widget<MorphCollapsibleHeader>(prev1MonthFinder).expanded,
      isFalse,
    );
    expect(find.text(prev1DateHeader), findsNothing);

    // Switch top AppBar month picker to prevYm1 -> prevYm1 expands and currentYm collapses
    await tester.tap(find.text(currentYm));
    await tester.pumpAndSettle();
    if (prevDt1.year < todayDt.year) {
      await tester.tap(find.byTooltip('Previous year'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('${prevDt1.month}月'));
    await tester.pumpAndSettle();

    final prev1HeaderSelected =
        tester.widget<MorphCollapsibleHeader>(prev1MonthFinder);
    expect(prev1HeaderSelected.highlighted, isTrue);
    expect(prev1HeaderSelected.expanded, isTrue);
    expect(find.text(prev1DateHeader), findsOneWidget);
    expect(find.text(todayDateHeader), findsNothing);
  });

  testWidgets(
      'Cross-month search auto-expands matching months and highlights cards and substrings',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    final todayStr = getLocalTodayDateStr();
    final todayDt = DateTime.parse(todayStr);
    final prevDt1 = DateTime(todayDt.year, todayDt.month - 1, 12);
    final prevDt2 = DateTime(todayDt.year, todayDt.month - 2, 8);

    engine.recordManualTransaction(
      amount: '15.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '普通面馆',
      txDate: todayStr,
    );
    final splitTx = engine.recordFromDsl(
      '面包 12 + 限定咖啡 18 = 25',
      txDate: formatYmd(prevDt1),
    );
    engine.updateTransaction(
      (splitTx['header'] as Map<String, dynamic>)['id'] as String,
      <String, dynamic>{'merchant_or_note': '便利店早餐'},
    );
    engine.recordManualTransaction(
      amount: '28.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '限定咖啡体验店',
      txDate: formatYmd(prevDt2),
    );

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    // Historical months start collapsed
    expect(find.text('限定咖啡体验店'), findsNothing);
    expect(find.text('普通面馆'), findsOneWidget);

    // Search cross-month keyword -> both historical months and dates auto-expand
    await tester.enterText(find.byType(TextField).first, '限定咖啡');
    await tester.pumpAndSettle();

    expect(find.text('普通面馆'), findsNothing);
    expect(find.text('限定咖啡体验店'), findsOneWidget);
    expect(find.textContaining('便利店早餐'), findsOneWidget);

    // Matched TransactionCard gets border highlight and title substring highlight span
    final matchedCardFinder = find.ancestor(
      of: find.text('限定咖啡体验店'),
      matching: find.byType(TransactionCard),
    );
    final cardWidget = tester.widget<MorphCollapsibleCard>(
      find.descendant(
        of: matchedCardFinder,
        matching: find.byType(MorphCollapsibleCard),
      ),
    );
    expect(cardWidget.highlighted, isTrue);

    final titleWidget = tester.widget<Text>(find.text('限定咖啡体验店'));
    expect(_hasHighlightedSpan(titleWidget), isTrue);

    // Clear search -> historical months collapse again & highlight clears
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(find.text('限定咖啡体验店'), findsNothing);
    expect(find.text('普通面馆'), findsOneWidget);
    final normalCardWidget = tester.widget<MorphCollapsibleCard>(
      find.descendant(
        of: find.ancestor(
          of: find.text('普通面馆'),
          matching: find.byType(TransactionCard),
        ),
        matching: find.byType(MorphCollapsibleCard),
      ),
    );
    expect(normalCardWidget.highlighted, isFalse);
  });

  testWidgets(
      'Cupertino timeline renders MorphCollapsibleHeader with ClipRSuperellipse and expands cleanly',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    engine.updateAppearanceSettings(uiStyle: kUiStyleCupertino);
    final todayStr = getLocalTodayDateStr();
    final todayDt = DateTime.parse(todayStr);
    final prevDt1 = DateTime(todayDt.year, todayDt.month - 1, 14);
    final prevYm1 = formatYm(prevDt1);

    engine.recordManualTransaction(
      amount: '18.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '苹果风格当月午餐',
      txDate: todayStr,
    );
    engine.recordManualTransaction(
      amount: '42.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '苹果风格上月书店',
      txDate: formatYmd(prevDt1),
    );

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final prev1MonthFinder =
        find.byKey(ValueKey<String>('month_group_$prevYm1'));
    expect(prev1MonthFinder, findsOneWidget);
    expect(
      find.descendant(
        of: prev1MonthFinder,
        matching: find.byType(ClipRSuperellipse),
      ),
      findsOneWidget,
    );
    expect(find.text('苹果风格上月书店'), findsNothing);

    await tester.tap(prev1MonthFinder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.widget<MorphCollapsibleHeader>(prev1MonthFinder).expanded,
      isTrue,
    );
    final prev1DateHeader = formatDateGroupHeader(prevDt1, 1);
    expect(find.text(prev1DateHeader), findsOneWidget);

    await tester.tap(find.text(prev1DateHeader));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('苹果风格上月书店'), findsOneWidget);
    expect(find.byType(MorphCollapsibleCard), findsWidgets);

    await tester.tap(find.text('苹果风格上月书店'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('编辑主账单'), findsOneWidget);
  });
}

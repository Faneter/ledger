import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:geek_ledger_mobile/src/overview/daily_allowance_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphAlertDialog,
        MorphComposerTray,
        MorphDialogErrorBanner,
        MorphFloatingComposer,
        MorphGlassEffect;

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
    expect(find.byType(MorphFloatingComposer), findsOneWidget);
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphFloatingComposer), findsOneWidget);
    expect(find.text('月度预算池'), findsOneWidget);
    expect(find.text('专项预算'), findsOneWidget);
    expect(find.text('暂无月度预算池'), findsOneWidget);
    expect(find.text('月度预算池水位 (0)'), findsOneWidget);

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphFloatingComposer), findsOneWidget);

    await tester.tap(find.text('今日看板'));
    await tester.pumpAndSettle();

    // Persistent formula composer works even when budgetPools is completely empty
    final composerFinder = find.byType(MorphFloatingComposer);
    await tester.tap(composerFinder);
    await tester.pumpAndSettle();
    await tester.enterText(composerFinder, '晚餐牛肉面 22');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('立即入账'));
    await tester.pumpAndSettle();

    expect(engine.transactions.length, 1);
    final items = engine.transactions.first['items'] as List<dynamic>;
    expect((items.first as Map<String, dynamic>)['budget_pool_id'], isNull);
  });

  testWidgets(
      'Persistent MorphFloatingComposer and MorphComposerTray support live split preview and primary item toggle',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine(seedDemoData: true);
    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    final composerFinder = find.byType(MorphFloatingComposer);
    // Unexpanded & empty: inherits global optical shader (glassEffect == null)
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).glassEffect,
      isNull,
    );
    await tester.tap(composerFinder);
    await tester.pumpAndSettle();

    // Empty focused/expanded state: switches to frosted blur to match tray,
    // unified top-left date pill labeled '今天', zero-scroll Scheme B bar,
    // and no obsolete sandbox title or instructional hint.
    expect(find.text('❯_'), findsNothing);
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).hintText,
      '快速记一笔',
    );
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).glassEffect,
      MorphGlassEffect.blur,
    );
    final composerFieldCtx = tester.element(
      find.descendant(of: composerFinder, matching: find.byType(TextField)),
    );
    expect(Theme.of(composerFieldCtx).inputDecorationTheme.filled, isFalse);
    final trayFinder = find.byType(MorphComposerTray);
    expect(trayFinder, findsOneWidget);
    expect(tester.widget<MorphComposerTray>(trayFinder).useGlass, isTrue);
    expect(find.byTooltip('选择账单日期'), findsOneWidget);
    expect(find.descendant(of: trayFinder, matching: find.text('今天')), findsOneWidget);
    expect(find.text('实时拆单沙盒'), findsNothing);
    expect(find.text('点击商品名设 * 主商品，点击池子改绑'), findsNothing);

    // Scheme B operator bar: uniform basic keys + $ + #标签, zero compound keys,
    // and contextual 冻结 hidden until FX context is entered.
    expect(find.text('-='), findsNothing);
    expect(find.text('*='), findsNothing);
    expect(find.text('+='), findsNothing);
    expect(find.descendant(of: trayFinder, matching: find.text('+')), findsOneWidget);
    expect(find.descendant(of: trayFinder, matching: find.text('-')), findsOneWidget);
    expect(find.descendant(of: trayFinder, matching: find.text('*')), findsOneWidget);
    expect(find.descendant(of: trayFinder, matching: find.text('=')), findsOneWidget);
    expect(find.descendant(of: trayFinder, matching: find.text('\$')), findsOneWidget);
    expect(find.descendant(of: trayFinder, matching: find.text('#标签')), findsOneWidget);
    expect(find.descendant(of: trayFinder, matching: find.text('冻结')), findsNothing);
    await tester.tap(find.descendant(of: trayFinder, matching: find.text('-')));
    await tester.tap(find.descendant(of: trayFinder, matching: find.text('=')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MorphFloatingComposer>(composerFinder)
          .controller!
          .text,
      '-=',
    );
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).glassEffect,
      MorphGlassEffect.blur,
    );

    await tester.enterText(composerFinder, '牛奶 28 + 晾衣架 12 + 排针 15 = 50');
    await tester.pumpAndSettle();

    expect(find.text('实时拆单沙盒'), findsNothing);
    expect(find.text('点击商品名设 * 主商品，点击池子改绑'), findsNothing);
    expect(find.text('实付 ¥50.00'), findsOneWidget);

    final pinTarget = find.descendant(
      of: find.byType(MorphComposerTray),
      matching: find.text('排针'),
    );
    await tester.ensureVisible(pinTarget);
    await tester.tap(pinTarget);
    await tester.pumpAndSettle();
    expect(find.text('★ 主商品'), findsOneWidget);

    await tester.tap(find.byTooltip('立即入账'));
    await tester.pumpAndSettle();

    expect(engine.transactions.length, 1);
    final h = engine.transactions.first['header'] as Map<String, dynamic>;
    expect(h['total_gross'], '55.00');
    expect(h['total_net'], '50.00');
    expect(h.containsKey('applied_voucher_id'), isFalse);
    expect(find.text('本月已省 ¥5.00'), findsOneWidget);
    expect(find.text('已支净额 ¥50.00'), findsOneWidget);
    expect(find.text('今日已花 ¥28.00'), findsOneWidget);
    expect(find.byType(MorphComposerTray), findsNothing);
    expect(find.byTooltip('清空'), findsNothing);
  });

  testWidgets(
      'Mastercard FX pre-auth hold shows pending banner and settles via SettleFxDialog on clean engine',
      (WidgetTester tester) async {
    // Contextual FX '冻结' key appears on narrow 360x800 viewport without overflow
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = FlutterLedgerEngine();
    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    final composerFinder = find.byType(MorphFloatingComposer);
    final trayFinder = find.byType(MorphComposerTray);
    await tester.tap(composerFinder);
    await tester.pumpAndSettle();
    expect(find.descendant(of: trayFinder, matching: find.text('冻结')), findsNothing);
    await tester.tap(find.descendant(of: trayFinder, matching: find.text('\$')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: trayFinder, matching: find.text('冻结')), findsOneWidget);
    await tester.tap(find.descendant(of: trayFinder, matching: find.text('冻结')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).controller!.text,
      '\$冻结',
    );
    expect(tester.takeException(), isNull);

    await tester.enterText(composerFinder, '4.32 USD GooglePlay 冻结');
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(MorphComposerTray),
        matching: find.textContaining('已识别外币消费 (USD 4.32)'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('立即入账'));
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

  testWidgets(
      'Action orb opens single-item VisualRecordForm directly, and composer preserves draft across dismissal and shows inline errors',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // Tapping + opens pure VisualRecordForm directly with no mode switcher
    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    expect(find.text('交易金额'), findsOneWidget);
    expect(find.text('极速算式'), findsNothing);
    expect(find.text('可视化表单'), findsNothing);

    await tester.enterText(
      find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(TextField),
          )
          .first,
      '35',
    );
    await tester.pumpAndSettle();
    final submitBtn = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('立即入账'),
    );
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();
    expect(engine.transactions.length, 1);

    // Draft survives dismissing tray via scrim tap
    final composerFinder = find.byType(MorphFloatingComposer);
    await tester.tap(composerFinder);
    await tester.pumpAndSettle();
    await tester.enterText(composerFinder, '咖啡 18');
    await tester.pumpAndSettle();
    expect(find.text('实时拆单沙盒'), findsNothing);
    expect(find.text('实付 ¥18.00'), findsOneWidget);
    expect(find.text('★ 主商品'), findsNothing);
    expect(find.text('原价 ¥18.00'), findsNothing);
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).glassEffect,
      MorphGlassEffect.blur,
    );

    await tester.tapAt(const Offset(180, 120));
    await tester.pumpAndSettle();
    expect(find.byType(MorphComposerTray), findsNothing);
    expect(find.text('咖啡 18'), findsOneWidget);
    // Collapsed with draft text: stays frosted blur for legibility
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).glassEffect,
      MorphGlassEffect.blur,
    );

    // Re-tapping composer restores live preview
    await tester.tap(composerFinder);
    await tester.pumpAndSettle();
    expect(find.text('实时拆单沙盒'), findsNothing);
    expect(find.text('实付 ¥18.00'), findsOneWidget);

    // Invalid formula keeps tray open with error banner
    await tester.enterText(composerFinder, 'abc');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('立即入账'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphComposerTray), findsOneWidget);
    expect(find.byType(MorphDialogErrorBanner), findsOneWidget);

    // Clear button empties draft & hides trailing buttons while still expanded (stays blur)
    await tester.tap(find.byTooltip('清空'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('清空'), findsNothing);
    expect(find.byTooltip('立即入账'), findsNothing);
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).glassEffect,
      MorphGlassEffect.blur,
    );

    // Dismissing empty tray restores optical shader (null)
    await tester.tapAt(const Offset(180, 120));
    await tester.pumpAndSettle();
    expect(find.byType(MorphComposerTray), findsNothing);
    expect(
      tester.widget<MorphFloatingComposer>(composerFinder).glassEffect,
      isNull,
    );
  });
}

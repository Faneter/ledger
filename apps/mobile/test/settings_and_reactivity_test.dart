import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/app_theme.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart';

import 'test_helpers.dart';

void main() {
  testWidgets(
      'SettingsPage supports system/light/dark theme, Monet dynamic color, FX settings, and automatic month-end balance rollover',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final todayDt = DateTime.parse(getLocalTodayDateStr());
    final prevMonthDt = DateTime(todayDt.year, todayDt.month - 1, 1);
    final currMonthDt = DateTime(todayDt.year, todayDt.month, 1);
    final prevYm = formatYm(prevMonthDt);
    final currYm = formatYm(currMonthDt);
    final currMonthLabel = '${currMonthDt.month}月';

    final engine = FlutterLedgerEngine();
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      rolloverStrategy: 'ACCUMULATE',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: prevYm,
      poolId: 'POOL_DAILY',
      baseAllocation: '500.00',
    );
    engine.recordManualTransaction(
      amount: '120.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '食堂聚餐',
      txDate: '$prevYm-10',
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
    expect(find.byType(MorphGroupedSection), findsAtLeastNWidgets(3));
    expect(find.byType(MorphListTile), findsAtLeastNWidgets(2));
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
    final holdField = find.widgetWithText(TextField, '冻结比例');
    await tester.ensureVisible(holdField);
    await tester.enterText(holdField, '105');
    final fxSaveBtn = find.text('保存');
    await Scrollable.ensureVisible(
      tester.element(fxSaveBtn),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(fxSaveBtn);
    await tester.pumpAndSettle();
    expect(engine.settings['fx_default_hold_ratio'], '1.050');

    // Return to Overview and switch month prevYm -> currYm: rollover happens automatically!
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text(prevYm));
    await tester.pumpAndSettle();
    if (currMonthDt.year != prevMonthDt.year) {
      await tester.tap(find.byTooltip('Next year'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text(currMonthLabel));
    await tester.pumpAndSettle();

    expect(find.text(currYm), findsOneWidget);
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();
    // 500.00 base + 380.00 rolled-over remaining = 880.00 available
    expect(find.text('总额 ¥880.00'), findsOneWidget);

    // Retroactive expense of ¥30.00 in prevYm updates currYm rolled-over balance to 850.00 automatically
    engine.recordManualTransaction(
      amount: '30.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '补记宵夜',
      txDate: '$prevYm-15',
    );
    await tester.pumpWidget(
      GeekLedgerApp(
        key: const ValueKey<String>('reopened'),
        engine: engine,
        monetSeedArgb: monetArgb,
      ),
    );
    await tester.pumpAndSettle();
    if (find.text(prevYm).evaluate().isNotEmpty) {
      await tester.tap(find.text(prevYm));
      await tester.pumpAndSettle();
      if (currMonthDt.year != prevMonthDt.year) {
        await tester.tap(find.byTooltip('Next year'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(currMonthLabel));
      await tester.pumpAndSettle();
    }
    expect(find.text(currYm), findsOneWidget);
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();
    expect(find.text('总额 ¥850.00'), findsOneWidget);
  });

  testWidgets(
      'Pure-Dart reactive listeners update UI automatically, debounced Isolate persistence writes without blocking, and SettingsPage respects MediaQuery reduceMotion',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final tempDir = Directory.systemTemp.createTempSync('geek_ledger_async_');
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });
    final statePath =
        '${tempDir.path}${Platform.pathSeparator}async_state.json';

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
      'SettingsPage switches between Material and Cupertino UI styles, preserves Monet accent, falls back to iOS blue, and persists ui_style',
      (WidgetTester tester) async {
    addTearDown(MorphLiquidGlassShader.debugReset);
    await setPhoneViewport(tester);
    final tempDir =
        Directory.systemTemp.createTempSync('geek_ledger_ui_style_');
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });
    final statePath =
        '${tempDir.path}${Platform.pathSeparator}ui_style_state.json';
    final engine = FlutterLedgerEngine(storageFilePath: statePath);
    addTearDown(engine.dispose);
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: getLocalTodayDateStr().substring(0, 7),
      poolId: 'POOL_DAILY',
      baseAllocation: '500.00',
    );

    const monetArgb = 0xFF8B5CF6;
    await tester.pumpWidget(
      GeekLedgerApp(
        engine: engine,
        monetSeedArgb: monetArgb,
      ),
    );
    await tester.pumpAndSettle();

    // 1. Default style is Material with AdaptiveMorphNavScaffold & MorphFloatingNavBar (no blur)
    expect(engine.uiStylePreference, kUiStyleMaterial);
    expect(engine.navScrollBehaviorPreference, kNavScrollCompact);
    expect(engine.cupertinoGlassEffectPreference, kGlassEffectShader);
    expect(engine.cupertinoAppBarVariantPreference, kAppBarVariantFloating);
    expect(find.byType(AdaptiveMorphNavScaffold), findsOneWidget);
    expect(find.byType(MorphFloatingNavBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MorphFloatingNavBar),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    var appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final materialMonetPrimary = appWidget.theme!.colorScheme.primary;
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.style,
      MorphUiStyle.material,
    );
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.useSuperellipse,
      isTrue,
    );
    final resolvedMaterialNav = MorphNavThemeData.of(
      tester.element(find.byType(MorphFloatingNavBar)),
    );
    expect(resolvedMaterialNav.style, MorphUiStyle.material);
    expect(resolvedMaterialNav.scrollBehavior, MorphNavScrollBehavior.compact);
    expect(resolvedMaterialNav.useSuperellipse, isTrue);

    expect(find.byType(MorphStatusPill), findsOneWidget);
    await tester.tap(find.text('预算与专项'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphSegmentedControl<int>), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(RefreshIndicator),
        matching: find.byType(MorphSegmentedControl<int>),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(MorphSegmentedControl<int>),
        matching: find.byType(ClipRSuperellipse),
      ),
      findsNothing,
    );

    // 2. Open Settings and switch 设计风格 to Cupertino
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('设计风格'), findsOneWidget);
    expect(find.text('液态玻璃质感'), findsNothing);
    expect(find.text('顶栏样式'), findsNothing);
    expect(find.text('导航栏滚动'), findsOneWidget);
    expect(find.byType(MorphSegmentedControl<String>), findsNWidgets(3));

    await tester.tap(find.text('Cupertino'));
    await tester.pumpAndSettle();

    expect(engine.uiStylePreference, kUiStyleCupertino);
    expect(find.text('液态玻璃质感'), findsOneWidget);
    expect(find.text('顶栏样式'), findsOneWidget);
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(appWidget.theme!.platform, TargetPlatform.iOS);
    expect(appWidget.theme!.splashFactory, NoSplash.splashFactory);
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.style,
      MorphUiStyle.cupertino,
    );
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.glassEffect,
      MorphGlassEffect.shader,
    );
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.appBarVariant,
      MorphAppBarVariant.floating,
    );
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.useSuperellipse,
      isTrue,
    );
    expect(
      find.byType(MorphSegmentedControl<String>),
      findsNWidgets(5),
    );
    expect(
      find.descendant(
        of: find.byType(MorphSegmentedControl<String>).first,
        matching: find.byType(ClipRSuperellipse),
      ),
      findsAtLeastNWidgets(1),
    );
    expect(
      find.descendant(
        of: find.byType(MorphGroupedSection).first,
        matching: find.byType(ClipRSuperellipse),
      ),
      findsAtLeastNWidgets(1),
    );
    // Switch 液态玻璃质感 to 高斯模糊 and back to 光学折射, verifying live updates
    await tester.tap(find.text('高斯模糊'));
    await tester.pumpAndSettle();
    expect(engine.cupertinoGlassEffectPreference, kGlassEffectBlur);
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.glassEffect,
      MorphGlassEffect.blur,
    );

    await tester.tap(find.text('光学折射'));
    await tester.pumpAndSettle();
    expect(engine.cupertinoGlassEffectPreference, kGlassEffectShader);
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.glassEffect,
      MorphGlassEffect.shader,
    );
    // Switch 顶栏样式 to 经典通栏 and back to 悬浮岛, verifying live updates
    await tester.tap(find.text('经典通栏'));
    await tester.pumpAndSettle();
    expect(engine.cupertinoAppBarVariantPreference, kAppBarVariantClassic);
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.appBarVariant,
      MorphAppBarVariant.classic,
    );

    await tester.tap(find.text('悬浮岛'));
    await tester.pumpAndSettle();
    expect(engine.cupertinoAppBarVariantPreference, kAppBarVariantFloating);
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.appBarVariant,
      MorphAppBarVariant.floating,
    );
    // Switch 导航栏滚动 to 隐藏 and then 常驻, verifying live theme extension updates
    await tester.tap(find.text('隐藏'));
    await tester.pumpAndSettle();
    expect(engine.navScrollBehaviorPreference, kNavScrollHide);
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      appWidget.theme!.extension<MorphNavThemeData>()?.scrollBehavior,
      MorphNavScrollBehavior.hide,
    );

    await tester.tap(find.text('常驻'));
    await tester.pumpAndSettle();
    expect(engine.navScrollBehaviorPreference, kNavScrollNone);
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      appWidget.theme!.extension<MorphNavThemeData>()?.scrollBehavior,
      MorphNavScrollBehavior.none,
    );
    // Monet dynamic accent stays active in Cupertino mode while Monet is enabled
    expect(appWidget.theme!.colorScheme.primary, materialMonetPrimary);

    // Toggling off Monet falls back to iOS System Blue (#007AFF)
    await tester.tap(find.text('莫奈取色 (Material You)'));
    await tester.pumpAndSettle();
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(appWidget.theme!.colorScheme.primary, kCupertinoLightAccentColor);
    expect(appWidget.darkTheme!.colorScheme.primary, kCupertinoDarkAccentColor);
    expect(find.text('已关闭壁纸取色，当前使用默认 iOS 蓝主题'), findsOneWidget);

    // 3. Return to Home: MorphFloatingNavBar renders Liquid Glass blur inside BackdropGroup
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AdaptiveMorphNavScaffold), findsOneWidget);
    expect(find.byType(MorphFloatingNavBar), findsOneWidget);
    final resolvedCupertinoNav = MorphNavThemeData.of(
      tester.element(find.byType(MorphFloatingNavBar)),
    );
    expect(resolvedCupertinoNav.style, MorphUiStyle.cupertino);
    expect(resolvedCupertinoNav.glassEffect, MorphGlassEffect.shader);
    expect(resolvedCupertinoNav.useSuperellipse, isTrue);
    expect(resolvedCupertinoNav.scrollBehavior, MorphNavScrollBehavior.none);
    expect(
      find.ancestor(
        of: find.byType(MorphFloatingNavBar),
        matching: find.byType(BackdropGroup),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MorphFloatingNavBar),
        matching: find.byType(BackdropFilter),
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: find.byType(MorphFloatingNavBar),
        matching: find.byType(ClipRSuperellipse),
      ),
      findsAtLeastNWidgets(1),
    );
    expect(
      find.byType(MorphSegmentedControl<int>),
      findsOneWidget,
    );

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphEmptyState), findsOneWidget);
    expect(
      find.byType(MorphSegmentedControl<int>),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(RefreshIndicator),
        matching: find.byType(MorphSegmentedControl<int>),
      ),
      findsNothing,
    );

    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphSheetScaffold), findsOneWidget);
    expect(
      find.byType(MorphSegmentedControl<String>),
      findsOneWidget,
    );
    // Close bottom sheet
    await tester.tapAt(const Offset(180, 40));
    await tester.pumpAndSettle();

    // Open month picker dialog in Cupertino mode and verify MorphAlertDialog + superellipse corners
    await tester.tap(find.text(getLocalTodayDateStr().substring(0, 7)));
    await tester.pumpAndSettle();
    expect(find.byType(MorphAlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MorphAlertDialog),
        matching: find.byType(ClipRSuperellipse),
      ),
      findsAtLeastNWidgets(1),
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // 4. Persistence & resetToCleanState behavior (verify shader asset compiles cleanly too)
    final program = await tester.runAsync(MorphLiquidGlassShader.prewarm);
    expect(program, isNotNull);
    expect(MorphLiquidGlassShader.isLoaded, isTrue);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高斯模糊'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('经典通栏'));
    await tester.pumpAndSettle();

    await tester.pumpAndSettle(const Duration(milliseconds: 150));
    await tester.runAsync(() async {
      await engine.flushPendingSaves();
    });
    final reloaded = FlutterLedgerEngine(storageFilePath: statePath);
    expect(reloaded.uiStylePreference, kUiStyleCupertino);
    expect(reloaded.navScrollBehaviorPreference, kNavScrollNone);
    expect(reloaded.cupertinoGlassEffectPreference, kGlassEffectBlur);
    expect(reloaded.cupertinoAppBarVariantPreference, kAppBarVariantClassic);

    reloaded.resetToCleanState(preserveAppearance: true);
    expect(reloaded.uiStylePreference, kUiStyleCupertino);
    expect(reloaded.navScrollBehaviorPreference, kNavScrollNone);
    expect(reloaded.cupertinoGlassEffectPreference, kGlassEffectBlur);
    expect(reloaded.cupertinoAppBarVariantPreference, kAppBarVariantClassic);
    reloaded.resetToCleanState(preserveAppearance: false);
    expect(reloaded.uiStylePreference, kUiStyleMaterial);
    expect(reloaded.navScrollBehaviorPreference, kNavScrollCompact);
    expect(reloaded.cupertinoGlassEffectPreference, kGlassEffectShader);
    expect(reloaded.cupertinoAppBarVariantPreference, kAppBarVariantFloating);

    // 5. Switch back to Material and verify tonal MorphFloatingNavBar (no blur) + MorphSegmentedControl return
    await tester.tap(find.text('Material'));
    await tester.pumpAndSettle();
    expect(engine.uiStylePreference, kUiStyleMaterial);
    expect(find.text('液态玻璃质感'), findsNothing);
    expect(find.text('顶栏样式'), findsNothing);
    appWidget = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      appWidget.theme!.extension<MorphThemeData>()?.style,
      MorphUiStyle.material,
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AdaptiveMorphNavScaffold), findsOneWidget);
    expect(find.byType(MorphFloatingNavBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MorphFloatingNavBar),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(find.byType(MorphSegmentedControl<int>), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MorphSegmentedControl<int>),
        matching: find.byType(ClipRSuperellipse),
      ),
      findsNothing,
    );
  });

  testWidgets(
      'MorphFloatingNavBar compacts on downward vertical scroll and expands when scrolling back up',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    final today = getLocalTodayDateStr();
    final ym = today.substring(0, 7);
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: ym,
      poolId: 'POOL_DAILY',
      baseAllocation: '1500.00',
    );
    for (int i = 1; i <= 15; i++) {
      engine.recordManualTransaction(
        amount: '10.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '滚动测试消费 $i',
        txDate: today,
      );
    }

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<MorphFloatingNavBar>(find.byType(MorphFloatingNavBar)).compact,
      isFalse,
    );
    expect(
      MorphNavScope.isMinimizedOf(
        tester.element(find.byType(CustomScrollView)),
      ),
      isFalse,
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await tester.pumpAndSettle();

    expect(
      tester.widget<MorphFloatingNavBar>(find.byType(MorphFloatingNavBar)).compact,
      isTrue,
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byType(MorphFloatingComposer),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      0.0,
    );
    expect(
      MorphNavScope.isMinimizedOf(
        tester.element(find.byType(CustomScrollView)),
      ),
      isTrue,
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 180));
    await tester.pumpAndSettle();

    expect(
      tester.widget<MorphFloatingNavBar>(find.byType(MorphFloatingNavBar)).compact,
      isFalse,
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byType(MorphFloatingComposer),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      1.0,
    );
    expect(
      MorphNavScope.isMinimizedOf(
        tester.element(find.byType(CustomScrollView)),
      ),
      isFalse,
    );
  });

  testWidgets(
      'Reselecting active tab scrolls list back to top and overview badge tracks pending actions',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    final today = getLocalTodayDateStr();
    final ym = today.substring(0, 7);
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: ym,
      poolId: 'POOL_DAILY',
      baseAllocation: '1500.00',
    );
    for (int i = 1; i <= 15; i++) {
      engine.recordManualTransaction(
        amount: '10.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '回顶测试消费 $i',
        txDate: today,
      );
    }

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // Pending overview badge starts hidden, then appears when a recurring rule is due
    final badgeFinder =
        find.byKey(const ValueKey<String>('overview_pending_badge'));
    expect(badgeFinder, findsNothing);

    final rule = engine.upsertRecurringRule(
      title: '校园网月费',
      cronCycle: 'MONTHLY',
      triggerDay: 1,
      currency: 'CNY',
      amount: '30.00',
      budgetPoolId: 'POOL_DAILY',
    );
    await tester.pumpAndSettle();
    expect(badgeFinder, findsOneWidget);
    expect(
      find.descendant(of: badgeFinder, matching: find.text('1')),
      findsOneWidget,
    );

    // Dismissing the rule clears the pending badge reactively
    engine.dismissRecurringRule(rule['id'] as int);
    await tester.pumpAndSettle();
    expect(badgeFinder, findsNothing);

    // Navigate to Timeline, scroll down into compact mode, and reselect active tab to scroll to top
    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await tester.pumpAndSettle();

    final scrollView =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    expect(scrollView.controller, isNotNull);
    expect(scrollView.controller!.offset, greaterThan(0));

    await tester.tap(find.byIcon(Icons.receipt_long));
    await tester.pumpAndSettle();
    expect(scrollView.controller!.offset, equals(0.0));
  });

  testWidgets(
      'Cupertino QuickRecordSheet keeps state across keyboard insets and places Material inside superellipse overlays (morph_ui v0.4.2)',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    addTearDown(tester.view.resetViewInsets);

    final engine = FlutterLedgerEngine();
    engine.updateAppearanceSettings(uiStyle: kUiStyleCupertino);
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // Open QuickRecordSheet in Cupertino mode and verify Material sits inside ClipRSuperellipse
    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphSheetScaffold), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MorphSheetScaffold),
        matching: find.byType(MorphPill),
      ),
      findsAtLeastNWidgets(1),
    );
    final sheetSuperellipse = find
        .ancestor(
          of: find.byType(MorphSheetScaffold),
          matching: find.byType(ClipRSuperellipse),
        )
        .first;
    expect(
      find.descendant(
        of: sheetSuperellipse,
        matching: find.byType(Material),
      ),
      findsAtLeastNWidgets(1),
    );

    // Simulate keyboard rising -> switch to income & enter amount -> keyboard closing: state must persist
    tester.view.viewInsets = FakeViewPadding(
      bottom: 300.0 * tester.view.devicePixelRatio,
    );
    await tester.pumpAndSettle();

    expect(find.text('交易金额'), findsOneWidget);
    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(TextField),
          )
          .first,
      '42',
    );
    await tester.pumpAndSettle();

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('收入金额'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);

    // Dismiss sheet
    await tester.tapAt(const Offset(180, 40));
    await tester.pumpAndSettle();

    // Open MonthPickerDialog in Cupertino mode and verify Material sits inside ClipRSuperellipse
    await tester.tap(find.text(getLocalTodayDateStr().substring(0, 7)));
    await tester.pumpAndSettle();
    final dialogFinder = find.byType(MorphAlertDialog);
    expect(dialogFinder, findsOneWidget);
    final dialogSuperellipse = find.descendant(
      of: dialogFinder,
      matching: find.byType(ClipRSuperellipse),
    );
    expect(dialogSuperellipse, findsAtLeastNWidgets(1));
    expect(
      find.descendant(
        of: dialogSuperellipse.first,
        matching: find.byType(Material),
      ),
      findsAtLeastNWidgets(1),
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'P4/v0.8.0 MorphAppBar floating islands, classic variant, MorphAppBarTitleButton, and MorphToast work across Material and Cupertino styles',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    engine.updateAppearanceSettings(uiStyle: kUiStyleCupertino);
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    final homeBarFinder = find.byType(MorphAppBar);
    expect(homeBarFinder, findsOneWidget);
    final titleBtnFinder = find.byType(MorphAppBarTitleButton);
    expect(titleBtnFinder, findsOneWidget);
    expect(
      tester.widget<MorphAppBarTitleButton>(titleBtnFinder).useGlass,
      isNull,
    );
    final titleGlassFinder = find.descendant(
      of: titleBtnFinder,
      matching: find.byType(MorphGlassSurface),
    );
    expect(titleGlassFinder, findsOneWidget);
    expect(tester.getSize(titleGlassFinder).height, 44.0);
    final homeGroupFinder = find.descendant(
      of: homeBarFinder,
      matching: find.byType(MorphAppBarGroup),
    );
    expect(homeGroupFinder, findsOneWidget);
    final homeGroupGlassFinder = find.descendant(
      of: homeGroupFinder,
      matching: find.byType(MorphGlassSurface),
    );
    expect(homeGroupGlassFinder, findsOneWidget);
    expect(
      tester.widget<MorphGlassSurface>(homeGroupGlassFinder).isCircle,
      isFalse,
    );
    expect(tester.getSize(homeGroupGlassFinder).height, 44.0);
    expect(
      find.descendant(
        of: homeGroupFinder,
        matching: find.byType(MorphAppBarButton),
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: homeBarFinder,
        matching: find.byType(MorphStatusPill),
      ),
      findsNothing,
    );
    expect(tester.getTopLeft(titleBtnFinder).dx, 16.0);
    expect(tester.getTopRight(homeGroupFinder).dx, 344.0);

    // Tapping MorphAppBarTitleButton opens MonthPickerDialog
    await tester.tap(titleBtnFinder);
    await tester.pumpAndSettle();
    expect(find.byType(MorphAlertDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // Persistent formula composer triggers MorphToast floating above composer & MorphFloatingNavBar
    final composerFinder = find.byType(MorphFloatingComposer);
    await tester.tap(composerFinder);
    await tester.pumpAndSettle();
    await tester.enterText(composerFinder, '奶茶 15');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('立即入账'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final toastFinder = find.byType(MorphToast);
    expect(toastFinder, findsOneWidget);
    final toastRect = tester.getRect(toastFinder);
    final composerRect = tester.getRect(composerFinder);
    final navRect = tester.getRect(find.byType(MorphFloatingNavBar));
    expect(toastRect.bottom, lessThanOrEqualTo(composerRect.top));
    expect(toastRect.bottom, lessThanOrEqualTo(navRect.top));

    MorphToast.dismissActive();
    await tester.pumpAndSettle();

    // SettingsPage uses floating MorphAppBar with circular 44x44 Cupertino back orb
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final settingsBarFinder = find.byType(MorphAppBar);
    expect(settingsBarFinder, findsOneWidget);
    final settingsBackBtnFinder = find.descendant(
      of: settingsBarFinder,
      matching: find.byType(MorphAppBarButton),
    );
    expect(settingsBackBtnFinder, findsOneWidget);
    expect(find.byIcon(Icons.chevron_left_rounded), findsOneWidget);
    final settingsBackGlassFinder = find.descendant(
      of: settingsBackBtnFinder,
      matching: find.byType(MorphGlassSurface),
    );
    expect(
      tester.widget<MorphGlassSurface>(settingsBackGlassFinder).isCircle,
      isTrue,
    );
    expect(tester.getSize(settingsBackGlassFinder), const Size(44, 44));

    // Verify content starts strictly below MorphAppBar at scroll offset 0
    expect(
      tester.getTopLeft(find.text('外观与主题')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(settingsBarFinder).dy + 10.0,
      ),
    );

    // Top scrim fades from 0.0 at rest to 1.0 after scrolling underneath floating MorphAppBar
    final scrimOpacityFinder = find.descendant(
      of: settingsBarFinder,
      matching: find.byType(AnimatedOpacity),
    );
    expect(scrimOpacityFinder, findsOneWidget);
    expect(tester.widget<AnimatedOpacity>(scrimOpacityFinder).opacity, 0.0);

    final settingsScroll = find
        .descendant(
          of: find.byType(Scaffold).last,
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(settingsScroll, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(scrimOpacityFinder).opacity, 1.0);

    // Switch 顶栏样式 to 经典通栏 and verify full-width classic frosted glass
    final classicToggle = find.text('经典通栏');
    await Scrollable.ensureVisible(
      tester.element(classicToggle),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(classicToggle);
    await tester.pumpAndSettle();
    expect(engine.cupertinoAppBarVariantPreference, kAppBarVariantClassic);

    await tester.drag(settingsScroll, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: settingsBarFinder,
        matching: find.byType(BackdropGroup),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: settingsBarFinder,
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(MorphAppBarTitleButton), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MorphAppBarTitleButton),
        matching: find.byType(MorphGlassSurface),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(MorphAppBar),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(MorphAppBar),
        matching: find.byType(MorphStatusPill),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
      'P5 MorphMonthPickerDialog, MorphFilterChipBar, MorphSelectField, and showMorphDatePicker work in Cupertino mode',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    engine.updateAppearanceSettings(uiStyle: kUiStyleCupertino);
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // Month picker uses MorphMonthPickerDialog
    await tester.tap(find.byType(MorphAppBarTitleButton));
    await tester.pumpAndSettle();
    expect(find.byType(MorphMonthPickerDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // Timeline filter strip uses MorphFilterChipBar
    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphFilterChipBar<String>), findsOneWidget);
    await tester.tap(find.text('支出'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // QuickRecordSheet directly opens VisualRecordForm using MorphSelectField, MorphFilterChipBar, and showMorphDatePicker
    await tester.tap(find.byTooltip('记一笔'));
    await tester.pumpAndSettle();
    expect(find.byType(MorphSelectField<String>), findsOneWidget);
    expect(find.byType(MorphFilterChipBar<String>), findsWidgets);

    await tester.tap(find.byTooltip('选择账单日期'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('选择账单日期'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Wave 2: destructive clear confirmation, desktop platform preservation, and EditTransactionDialog date picker',
      (WidgetTester tester) async {
    await setPhoneViewport(tester);
    final engine = FlutterLedgerEngine();
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '高频饮食池',
      poolType: 'DAILY',
      isMonthlyBudget: true,
    );
    engine.recordManualTransaction(
      amount: '25.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '测试午餐',
      txDate: getLocalTodayDateStr(),
    );

    // 1. Desktop Windows platform preserves non-iOS platform shortcuts in Cupertino mode
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final desktopTheme = buildLedgerTheme(
      brightness: Brightness.light,
      uiStyle: kUiStyleCupertino,
      useMonet: false,
      monetSeedArgb: null,
    );
    expect(desktopTheme.platform, isNot(TargetPlatform.iOS));
    debugDefaultTargetPlatformOverride = null;

    await tester.pumpWidget(GeekLedgerApp(engine: engine));
    await tester.pumpAndSettle();

    // 2. EditTransactionDialog date picker suffix icon opens showMorphDatePicker
    await tester.tap(find.text('流水与周期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试午餐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑主账单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('选择日期'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();

    // 3. SettingsPage clear-local-data requires confirmation & popping dismisses active toast
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    final settingsScroll = find
        .descendant(
          of: find.byType(Scaffold).last,
          matching: find.byType(Scrollable),
        )
        .first;
    final clearBtn = find.text('清空本地数据');
    await tester.scrollUntilVisible(
      clearBtn,
      300,
      scrollable: settingsScroll,
    );
    await tester.pumpAndSettle();
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();

    expect(find.text('确认清空本地数据？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(engine.budgetPools, hasLength(1));

    await tester.tap(clearBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();
    expect(engine.budgetPools, isEmpty);
    expect(find.byType(MorphToast), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(MorphToast), findsNothing);
  });
}

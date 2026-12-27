import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import 'app_theme.dart';
import 'budgets_tab.dart';
import 'ledger_engine.dart';
import 'overview_tab.dart';
import 'quick_record_sheet.dart';
import 'settings_page.dart';
import 'timeline_tab.dart';

Future<void> _noopAsync() async {}

Future<void> _noopSettleFx(Map<String, dynamic> _) async {}

void _noopVoid() {}

void _noopTag(String _) {}

FlutterLedgerEngine _createSampleEngine({String uiStyle = kUiStyleMaterial}) {
  final engine = FlutterLedgerEngine(seedDemoData: true);
  engine.settings['ui_style'] = uiStyle;
  final today = getLocalTodayDateStr();
  final ym = today.substring(0, 7);
  engine.ensureAutoRolloverForMonth(ym);

  // Add realistic current-month entries so every tab has live content.
  engine.recordManualTransaction(
    txDate: '$ym-01',
    amount: '86.00',
    categoryId: 'CAT_TELECOM',
    budgetPoolId: 'POOL_FIXED',
    merchantOrNote: '每月固定话费（移动+电信+联通）',
  );
  engine.recordManualTransaction(
    txDate: today,
    amount: '24.50',
    discount: '3.00',
    categoryId: 'CAT_FOOD',
    budgetPoolId: 'POOL_DAILY',
    merchantOrNote: '食堂午餐 + 牛奶',
  );
  engine.recordFromDsl(
    '华莱士炸鸡 28 + 芬达 4 - 5',
    txDate: today,
  );
  engine.recordManualTransaction(
    txDate: today,
    amount: '12.99',
    currency: 'USD',
    categoryId: 'CAT_FLEX',
    budgetPoolId: 'POOL_FLEX',
    merchantOrNote: 'Cloud Server 预授权 (USD)',
  );
  engine.recordManualTransaction(
    txDate: today,
    amount: '550.00',
    categoryId: 'CAT_EXAM_CERT',
    budgetPoolId: 'POOL_FLEX',
    projectTagId: 'TAG_JLPT_N2',
    merchantOrNote: 'JLPT N2 考试报名费',
  );
  return engine;
}

class _PreviewThemeShell extends StatelessWidget {
  const _PreviewThemeShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildLedgerTheme(
        brightness: brightness,
        uiStyle: kUiStyleMaterial,
        useMonet: true,
        monetSeedArgb: null,
      ),
      home: child,
    );
  }
}

@Preview(
  group: '完整应用',
  name: '完整 App (Material)',
  size: Size(412, 915),
)
Widget previewAppMaterial() => GeekLedgerApp(engine: _createSampleEngine());

@Preview(
  group: '完整应用',
  name: '完整 App (Cupertino)',
  size: Size(412, 915),
)
Widget previewAppCupertino() => GeekLedgerApp(
      engine: _createSampleEngine(uiStyle: kUiStyleCupertino),
    );

@Preview(
  group: '页面预览',
  name: '总览页 Overview',
  size: Size(412, 915),
)
Widget previewOverviewTab() {
  final engine = _createSampleEngine();
  final ym = getLocalTodayDateStr().substring(0, 7);
  return _PreviewThemeShell(
    child: Scaffold(
      body: OverviewTab(
        engine: engine,
        selectedMonth: ym,
        onSettleFx: _noopSettleFx,
        onPullSync: _noopAsync,
        onEngineChanged: _noopVoid,
      ),
    ),
  );
}

@Preview(
  group: '页面预览',
  name: '明细与周期页 Timeline',
  size: Size(412, 915),
)
Widget previewTimelineTab() {
  final engine = _createSampleEngine();
  final ym = getLocalTodayDateStr().substring(0, 7);
  return _PreviewThemeShell(
    child: Scaffold(
      body: TimelineAndRecurringTab(
        engine: engine,
        selectedMonth: ym,
        onSettleFx: _noopSettleFx,
        onPullSync: _noopAsync,
        onEngineChanged: _noopVoid,
      ),
    ),
  );
}

@Preview(
  group: '页面预览',
  name: '预算与项目页 Budgets',
  size: Size(412, 915),
)
Widget previewBudgetsTab() {
  final engine = _createSampleEngine();
  final ym = getLocalTodayDateStr().substring(0, 7);
  return _PreviewThemeShell(
    child: Scaffold(
      body: BudgetsTab(
        engine: engine,
        selectedMonth: ym,
        onPullSync: _noopAsync,
        onEngineChanged: _noopVoid,
        onFilterByProject: _noopTag,
      ),
    ),
  );
}

@Preview(
  group: '页面预览',
  name: '设置页 Settings',
  size: Size(412, 915),
)
Widget previewSettingsPage() {
  final engine = _createSampleEngine();
  return _PreviewThemeShell(
    child: SettingsPage(
      engine: engine,
      onEngineChanged: _noopVoid,
      onAppearanceChanged: _noopVoid,
    ),
  );
}

@Preview(
  group: '核心弹窗',
  name: '快速记账 (DSL)',
  size: Size(412, 760),
)
Widget previewQuickRecordSheet() {
  final engine = _createSampleEngine();
  return _PreviewThemeShell(
    child: Scaffold(
      body: SafeArea(
        child: QuickRecordSheet(
          engine: engine,
          initialMode: 'dsl',
          initialDsl: '食堂 18 + 牛奶 6 - 3',
        ),
      ),
    ),
  );
}

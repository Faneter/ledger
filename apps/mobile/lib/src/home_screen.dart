import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTabBar;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'budgets_tab.dart';
import 'ledger_engine.dart';
import 'overview_tab.dart';
import 'platform_backup.dart';
import 'quick_record_sheet.dart';
import 'settings_page.dart';
import 'timeline_tab.dart';
import 'ui_helpers.dart';
import 'widgets/month_picker_dialog.dart';

class LedgerHomeScreen extends StatefulWidget {
  const LedgerHomeScreen({
    super.key,
    required this.engine,
    required this.onAppearanceChanged,
    this.monetSeedArgb,
    this.onPickBackupFile,
    this.onSaveBackupFile,
  });

  final FlutterLedgerEngine engine;
  final VoidCallback onAppearanceChanged;
  final int? monetSeedArgb;
  final JsonFilePicker? onPickBackupFile;
  final JsonFileSaver? onSaveBackupFile;

  @override
  State<LedgerHomeScreen> createState() => _LedgerHomeScreenState();
}

class _LedgerHomeScreenState extends State<LedgerHomeScreen> {
  int _tabIndex = 0;
  late String _selectedMonth;
  String? _projectFilterTagId;
  int _projectFilterNonce = 0;
  late EngineChangeNotifier _engineNotifier;

  @override
  void initState() {
    super.initState();
    _selectedMonth = _resolveInitialMonth(widget.engine);
    widget.engine.ensureAutoRolloverForMonth(_selectedMonth);
    _engineNotifier = EngineChangeNotifier(widget.engine);
  }

  @override
  void didUpdateWidget(covariant LedgerHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      _engineNotifier.dispose();
      _engineNotifier = EngineChangeNotifier(widget.engine);
    }
  }

  @override
  void dispose() {
    _engineNotifier.dispose();
    super.dispose();
  }

  static String _resolveInitialMonth(FlutterLedgerEngine engine) {
    final todayYm = getLocalTodayDateStr().substring(0, 7);
    final hasTodayBudget =
        engine.monthlyBudgets.any((b) => b['year_month'] == todayYm);
    final hasTodayTx = engine.transactions.any((tx) {
      final h = tx['header'] as Map<String, dynamic>;
      return h['is_deleted'] != true &&
          ((h['tx_date'] as String?) ?? '').startsWith(todayYm);
    });
    if (hasTodayBudget || hasTodayTx) {
      return todayYm;
    }
    if (engine.monthlyBudgets.isNotEmpty) {
      return (engine.monthlyBudgets.last['year_month'] as String?) ?? todayYm;
    }
    return todayYm;
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {});
  }

  void _jumpToProjectTimeline(String tagId) {
    setState(() {
      _projectFilterTagId = tagId;
      _projectFilterNonce += 1;
      _tabIndex = 1;
    });
  }

  Future<void> _openQuickRecordSheet({
    String initialMode = 'dsl',
  }) async {
    final engine = widget.engine;
    final tx = await showQuickRecordModal(
      context,
      engine,
      initialMode: initialMode,
    );
    if (tx == null || !mounted) return;
    final h = tx['header'] as Map<String, dynamic>;
    setState(() {
      _selectedMonth = (h['tx_date'] as String).substring(0, 7);
    });
    showLedgerSnackBar(
      context,
      '已记账: ${h['merchant_or_note']} ¥${h['total_net']}',
    );
  }

  Future<void> _showSettleFxDialog(Map<String, dynamic> tx) async {
    final engine = widget.engine;
    final h = tx['header'] as Map<String, dynamic>;
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => SettleFxDialog(
        merchantOrNote: (h['merchant_or_note'] as String?) ?? '',
        originalCurrency: (h['original_currency'] as String?) ?? 'USD',
        originalAmount: (h['original_amount'] as String?) ?? '',
        holdAmountCny: (h['total_gross'] as String?) ?? '0.00',
        initialSettledAmount: (h['total_gross'] as String?) ?? '',
        initialCashbackRate: (h['fx_cashback_rate'] as String?) ??
            (engine.settings['fx_default_cashback_rate'] ?? '0.0100'),
      ),
    );
    if (result == null || !mounted) return;
    final settledAmt = result['settledAmountCny'];
    if (settledAmt == null || settledAmt.isEmpty) return;

    try {
      final updated = engine.settleMastercardTransaction(
        h['id'] as String,
        settledAmt,
        cashbackRate: result['cashbackRate'],
      );
      final uh = updated['header'] as Map<String, dynamic>;
      _refresh();
      if (mounted) {
        showLedgerSnackBar(
          context,
          '外币清算完成 · 实付净额 ¥${uh['total_net']}',
        );
      }
    } catch (e) {
      if (mounted) {
        showLedgerSnackBar(context, '清算失败: $e', isError: true);
      }
    }
  }

  Future<void> _pullSync() async {
    final engine = widget.engine;
    final res = await engine.syncWithServer();
    engine.ensureAutoRolloverForMonth(_selectedMonth);
    _refresh();
    if (!mounted) return;
    if (res['success'] == true) {
      showLedgerSnackBar(
        context,
        '云端 HLC 同步完成（推送 ${res['pushedCount']} 条 · 累计 ${res['totalOplogCount']} 条）',
      );
    } else {
      showLedgerSnackBar(
        context,
        (res['message'] as String?) ?? '同步未完成',
        isError: res['skipped'] != true,
      );
    }
  }

  Future<void> _openSettings({bool focusSync = false}) async {
    final engine = widget.engine;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (ctx) => SettingsPage(
          engine: engine,
          monetSeedArgb: widget.monetSeedArgb,
          focusSyncSection: focusSync,
          onEngineChanged: _refresh,
          onAppearanceChanged: widget.onAppearanceChanged,
          onPickBackupFile: widget.onPickBackupFile,
          onSaveBackupFile: widget.onSaveBackupFile,
        ),
      ),
    );
    if (mounted) {
      _selectedMonth = engine.monthlyBudgets.any(
        (b) => b['year_month'] == _selectedMonth,
      )
          ? _selectedMonth
          : _resolveInitialMonth(engine);
      engine.ensureAutoRolloverForMonth(_selectedMonth);
      _refresh();
    }
  }

  Future<void> _openMonthPickerDialog() async {
    final engine = widget.engine;
    final months = <String>{
      _selectedMonth,
      getLocalTodayDateStr().substring(0, 7),
      for (final b in engine.monthlyBudgets)
        if (b['year_month'] is String) b['year_month'] as String,
      for (final tx in engine.transactions)
        ((tx['header'] as Map<String, dynamic>)['tx_date'] as String)
            .substring(0, 7),
    }.toList()
      ..sort((a, b) => b.compareTo(a));

    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => MonthPickerDialog(
        initialMonth: _selectedMonth,
        months: months,
      ),
    );
    if (chosen != null && mounted) {
      engine.ensureAutoRolloverForMonth(chosen);
      setState(() {
        _selectedMonth = chosen;
      });
    }
  }

  static void _noopEngineChanged() {}

  Widget _buildTabBody(FlutterLedgerEngine engine) {
    return IndexedStack(
      index: _tabIndex,
      children: <Widget>[
        _VisibilityGatedTab(
          listenable: _engineNotifier,
          isVisible: _tabIndex == 0,
          builder: (context) => OverviewTab(
            engine: engine,
            selectedMonth: _selectedMonth,
            onSettleFx: _showSettleFxDialog,
            onPullSync: _pullSync,
            onEngineChanged: _noopEngineChanged,
          ),
        ),
        _VisibilityGatedTab(
          listenable: _engineNotifier,
          isVisible: _tabIndex == 1,
          builder: (context) => TimelineAndRecurringTab(
            engine: engine,
            selectedMonth: _selectedMonth,
            onSettleFx: _showSettleFxDialog,
            onPullSync: _pullSync,
            onEngineChanged: _noopEngineChanged,
            externalProjectFilter: _projectFilterTagId,
            externalFilterNonce: _projectFilterNonce,
          ),
        ),
        _VisibilityGatedTab(
          listenable: _engineNotifier,
          isVisible: _tabIndex == 2,
          builder: (context) => BudgetsTab(
            engine: engine,
            selectedMonth: _selectedMonth,
            onPullSync: _pullSync,
            onEngineChanged: _noopEngineChanged,
            onFilterByProject: _jumpToProjectTimeline,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final cs = Theme.of(context).colorScheme;
    final isCupertino = isCupertinoUi(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        centerTitle: false,
        titleSpacing: 12,
        title: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: _openMonthPickerDialog,
          child: Tooltip(
            message: '切换账单月份',
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.calendar_month_outlined, size: 15),
                  const SizedBox(width: 5),
                  Text(
                    _selectedMonth,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(Icons.arrow_drop_down, size: 16),
                ],
              ),
            ),
          ),
        ),
        actions: <Widget>[
          ListenableBuilder(
            listenable: _engineNotifier,
            builder: (context, _) => SyncStatusPill(
              engine: engine,
              onTap: () => _openSettings(focusSync: true),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.all(4),
            tooltip: '设置',
            icon: const Icon(Icons.settings_outlined, size: 20),
            onPressed: () => _openSettings(),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: _buildTabBody(engine),
      floatingActionButton: isCupertino
          ? FloatingActionButton.extended(
              onPressed: () => _openQuickRecordSheet(),
              shape: const StadiumBorder(),
              elevation: 2,
              highlightElevation: 3,
              backgroundColor: cs.primary,
              foregroundColor: cs.onPrimary,
              splashColor: Colors.transparent,
              icon: const Icon(Icons.add),
              label: const Text('记一笔'),
            )
          : FloatingActionButton.extended(
              onPressed: () => _openQuickRecordSheet(),
              icon: const Icon(Icons.add),
              label: const Text('记一笔'),
            ),
      bottomNavigationBar: isCupertino
          ? CupertinoTabBar(
              currentIndex: _tabIndex,
              onTap: (idx) => setState(() => _tabIndex = idx),
              activeColor: cs.primary,
              inactiveColor: cs.onSurfaceVariant,
              backgroundColor: isDark
                  ? const Color(0xCC1C1C1E)
                  : const Color(0xCCF9F9F9),
              iconSize: 24,
              items: const <BottomNavigationBarItem>[
                BottomNavigationBarItem(
                  icon: Icon(Icons.today_outlined),
                  activeIcon: Icon(Icons.today),
                  label: '今日看板',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.receipt_long_outlined),
                  activeIcon: Icon(Icons.receipt_long),
                  label: '流水与周期',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.pie_chart_outline),
                  activeIcon: Icon(Icons.pie_chart),
                  label: '预算与专项',
                ),
              ],
            )
          : NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
              destinations: const <NavigationDestination>[
                NavigationDestination(
                  icon: Icon(Icons.today_outlined),
                  selectedIcon: Icon(Icons.today),
                  label: '今日看板',
                ),
                NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: '流水与周期',
                ),
                NavigationDestination(
                  icon: Icon(Icons.pie_chart_outline),
                  selectedIcon: Icon(Icons.pie_chart),
                  label: '预算与专项',
                ),
              ],
            ),
    );
  }
}

class _VisibilityGatedTab extends StatefulWidget {
  const _VisibilityGatedTab({
    required this.listenable,
    required this.isVisible,
    required this.builder,
  });

  final Listenable listenable;
  final bool isVisible;
  final WidgetBuilder builder;

  @override
  State<_VisibilityGatedTab> createState() => _VisibilityGatedTabState();
}

class _VisibilityGatedTabState extends State<_VisibilityGatedTab> {
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_handleChange);
  }

  @override
  void didUpdateWidget(covariant _VisibilityGatedTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_handleChange);
      widget.listenable.addListener(_handleChange);
    }
    if (!oldWidget.isVisible && widget.isVisible && _dirty) {
      _dirty = false;
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_handleChange);
    super.dispose();
  }

  void _handleChange() {
    if (!mounted) return;
    if (widget.isVisible) {
      _dirty = false;
      setState(() {});
    } else {
      _dirty = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context);
  }
}

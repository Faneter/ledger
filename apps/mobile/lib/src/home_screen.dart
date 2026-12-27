import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart';

import 'budgets_tab.dart';
import 'ledger_engine.dart';
import 'overview_tab.dart';
import 'platform_backup.dart';
import 'quick_record/persistent_formula_composer.dart';
import 'quick_record_sheet.dart';
import 'settings_page.dart';
import 'timeline_tab.dart';
import 'ui_helpers.dart';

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
  final FormulaComposerController _composer = FormulaComposerController();
  late Listenable _shellListenable;
  final ScrollController _overviewScrollCtrl = ScrollController();
  final ValueNotifier<int> _timelineReselectSignal = ValueNotifier<int>(0);
  final ValueNotifier<int> _budgetsReselectSignal = ValueNotifier<int>(0);
  final GlobalKey _scaffoldBodyKey = GlobalKey();

  BuildContext get _toastContext => _scaffoldBodyKey.currentContext ?? context;

  List<MorphNavDestination> _buildNavDestinations(
    ColorScheme cs,
    int pendingOverviewCount,
  ) {
    Widget? overviewBadge;
    if (pendingOverviewCount > 0) {
      final badgeText =
          pendingOverviewCount > 99 ? '99+' : '$pendingOverviewCount';
      overviewBadge = ExcludeSemantics(
        child: Container(
          key: const ValueKey<String>('overview_pending_badge'),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: cs.error,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            badgeText,
            style: TextStyle(
              color: cs.onError,
              fontSize: 9,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    return <MorphNavDestination>[
      MorphNavDestination(
        icon: Icons.today_outlined,
        selectedIcon: Icons.today,
        label: '今日看板',
        badge: overviewBadge,
      ),
      const MorphNavDestination(
        icon: Icons.receipt_long_outlined,
        selectedIcon: Icons.receipt_long,
        label: '流水与周期',
      ),
      const MorphNavDestination(
        icon: Icons.pie_chart_outline,
        selectedIcon: Icons.pie_chart,
        label: '预算与专项',
      ),
    ];
  }

  void _handleDestinationReselected(int index) {
    if (index == 0) {
      if (_overviewScrollCtrl.hasClients && _overviewScrollCtrl.offset > 0) {
        _overviewScrollCtrl.animateTo(
          0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    } else if (index == 1) {
      _timelineReselectSignal.value += 1;
    } else if (index == 2) {
      _budgetsReselectSignal.value += 1;
    }
  }

  @override
  void initState() {
    super.initState();
    _selectedMonth = _resolveInitialMonth(widget.engine);
    widget.engine.ensureAutoRolloverForMonth(_selectedMonth);
    _engineNotifier = EngineChangeNotifier(widget.engine);
    _shellListenable = Listenable.merge(<Listenable>[_engineNotifier, _composer]);
  }

  @override
  void didUpdateWidget(covariant LedgerHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      _engineNotifier.dispose();
      _engineNotifier = EngineChangeNotifier(widget.engine);
      _shellListenable =
          Listenable.merge(<Listenable>[_engineNotifier, _composer]);
    }
  }

  @override
  void dispose() {
    _overviewScrollCtrl.dispose();
    _timelineReselectSignal.dispose();
    _budgetsReselectSignal.dispose();
    _composer.dispose();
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

  void _submitFormulaComposer() {
    final tx = _composer.submit(widget.engine);
    if (tx == null || !mounted) return;
    final h = tx['header'] as Map<String, dynamic>;
    setState(() {
      _selectedMonth = (h['tx_date'] as String).substring(0, 7);
    });
    showLedgerSnackBar(
      _toastContext,
      '已记账: ${h['merchant_or_note']} ¥${h['total_net']}',
      tone: MorphToastTone.success,
    );
  }

  Future<void> _pickComposerDate() async {
    final parsed =
        DateTime.tryParse('${_composer.txDate}T00:00:00') ?? DateTime.now();
    final picked = await showMorphDatePicker(
      context: context,
      initialDate: parsed,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      title: '选择账单日期',
      confirmLabel: '确定',
      cancelLabel: '取消',
      yearLabelBuilder: (y) => '$y年',
      monthLabelBuilder: (m) => '$m月',
      dayLabelBuilder: (d) => '$d日',
    );
    if (picked != null && mounted) {
      _composer.setTxDate(getLocalTodayDateStr(picked));
    }
  }

  Future<void> _pickComposerItemTarget(
    int index,
    Map<String, dynamic> item,
  ) async {
    final picked = await showTargetPickerSheet(
      context,
      widget.engine,
      currentPoolId: item['budget_pool_id'] as String?,
      currentProjectTagId: item['project_tag_id'] as String?,
      title: '调整「${item['item_name']}」归属',
    );
    if (picked != null && mounted) {
      _composer.setItemTargetOverride(index, picked);
    }
  }

  Future<void> _openQuickRecordSheet() async {
    if (_composer.isExpanded) {
      _composer.dismissComposer();
    }
    final engine = widget.engine;
    final tx = await showQuickRecordModal(context, engine);
    if (tx == null || !mounted) return;
    final h = tx['header'] as Map<String, dynamic>;
    setState(() {
      _selectedMonth = (h['tx_date'] as String).substring(0, 7);
    });
    showLedgerSnackBar(
      _toastContext,
      '已记账: ${h['merchant_or_note']} ¥${h['total_net']}',
      tone: MorphToastTone.success,
    );
  }

  Future<void> _showSettleFxDialog(Map<String, dynamic> tx) async {
    final engine = widget.engine;
    final h = tx['header'] as Map<String, dynamic>;
    final result = await showMorphDialog<Map<String, String>>(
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
          _toastContext,
          '外币清算完成 · 实付净额 ¥${uh['total_net']}',
          tone: MorphToastTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showLedgerSnackBar(_toastContext, '清算失败: $e', isError: true);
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
        _toastContext,
        '云端 HLC 同步完成（推送 ${res['pushedCount']} 条 · 累计 ${res['totalOplogCount']} 条）',
        tone: MorphToastTone.success,
      );
    } else {
      showLedgerSnackBar(
        _toastContext,
        (res['message'] as String?) ?? '同步未完成',
        isError: res['skipped'] != true,
      );
    }
  }

  Future<void> _openSettings({bool focusSync = false}) async {
    if (_composer.isExpanded) {
      _composer.dismissComposer();
    }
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
    final monthSet = <String>{
      _selectedMonth,
      getLocalTodayDateStr().substring(0, 7),
      for (final b in engine.monthlyBudgets)
        if (b['year_month'] is String) b['year_month'] as String,
      for (final tx in engine.transactions)
        ((tx['header'] as Map<String, dynamic>)['tx_date'] as String)
            .substring(0, 7),
    };
    final nowMonth =
        MorphMonth.tryParse(getLocalTodayDateStr().substring(0, 7)) ??
            MorphMonth.fromDateTime(DateTime.now());
    final initial = MorphMonth.tryParse(_selectedMonth) ?? nowMonth;

    final chosen = await showMorphMonthPicker(
      context: context,
      initialMonth: initial,
      currentMonth: nowMonth,
      firstYear: 2020,
      lastYear: 2035,
      title: '选择账单月份',
      todayActionLabel: '回到本月',
      cancelActionLabel: '取消',
      yearLabelBuilder: (y) => '$y 年',
      monthLabelBuilder: (m) => '$m月',
      hasDataIndicator: (m) => monthSet.contains(m.formatIso()),
    );
    if (chosen != null && mounted) {
      final ym = chosen.formatIso();
      engine.ensureAutoRolloverForMonth(ym);
      setState(() {
        _selectedMonth = ym;
      });
    }
  }

  static void _noopEngineChanged() {}

  Widget _buildTabBody(FlutterLedgerEngine engine) {
    return MorphLazyIndexedStack(
      index: _tabIndex,
      itemCount: 3,
      rebuildListenable: _engineNotifier,
      gateHiddenRebuilds: true,
      itemBuilder: (context, index) {
        switch (index) {
          case 0:
            return OverviewTab(
              engine: engine,
              selectedMonth: _selectedMonth,
              onSettleFx: _showSettleFxDialog,
              onPullSync: _pullSync,
              onEngineChanged: _noopEngineChanged,
              scrollController: _overviewScrollCtrl,
            );
          case 1:
            return TimelineAndRecurringTab(
              engine: engine,
              selectedMonth: _selectedMonth,
              onSettleFx: _showSettleFxDialog,
              onPullSync: _pullSync,
              onEngineChanged: _noopEngineChanged,
              externalProjectFilter: _projectFilterTagId,
              externalFilterNonce: _projectFilterNonce,
              scrollToTopSignal: _timelineReselectSignal,
            );
          case 2:
          default:
            return BudgetsTab(
              engine: engine,
              selectedMonth: _selectedMonth,
              onPullSync: _pullSync,
              onEngineChanged: _noopEngineChanged,
              onFilterByProject: _jumpToProjectTimeline,
              scrollToTopSignal: _budgetsReselectSignal,
            );
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final cs = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: _shellListenable,
      child: _buildTabBody(engine),
      builder: (context, tabBody) {
        final pendingOverviewCount =
            engine.getPendingFxTransactions().length +
                engine.getPendingRecurringRules(_selectedMonth).length;
        return AdaptiveMorphNavScaffold(
          extendBodyBehindAppBar: true,
          bottomAccessory: FormulaComposerBar(
            composer: _composer,
            onSubmit: _submitFormulaComposer,
          ),
          bottomAccessoryTray: FormulaComposerTray(
            engine: engine,
            composer: _composer,
            onPickDate: _pickComposerDate,
            onPickItemTarget: _pickComposerItemTarget,
          ),
          isBottomAccessoryExpanded: _composer.isExpanded,
          onDismissBottomAccessory: _composer.dismissComposer,
          hideAccessoryOnScroll: true,
          appBar: MorphAppBar(
            automaticallyImplyLeading: false,
            centerTitle: false,
            floatingPadding: const EdgeInsetsDirectional.fromSTEB(8, 0, 16, 0),
            scrolledUnderGlass: true,
            scrolledUnderResetKey: _tabIndex,
            title: MorphAppBarTitleButton(
              icon: Icons.calendar_month_outlined,
              label: _selectedMonth,
              tooltip: '切换账单月份',
              tabularFigures: true,
              onTap: _openMonthPickerDialog,
            ),
            actions: <Widget>[
              MorphAppBarGroup(
                children: <Widget>[
                  SyncStatusPill(
                    engine: engine,
                    onTap: () => _openSettings(focusSync: true),
                  ),
                  MorphAppBarButton.icon(
                    icon: Icons.settings_outlined,
                    tooltip: '设置',
                    onPressed: () => _openSettings(),
                  ),
                ],
              ),
            ],
          ),
          body: KeyedSubtree(
            key: _scaffoldBodyKey,
            child: tabBody!,
          ),
          destinations: _buildNavDestinations(cs, pendingOverviewCount),
          selectedIndex: _tabIndex,
          onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
          onDestinationReselected: _handleDestinationReselected,
          action: MorphNavAction(
            icon: Icons.add,
            tooltip: '记一笔',
            prominence: MorphNavActionProminence.primary,
            onPressed: () => _openQuickRecordSheet(),
          ),
        );
      },
    );
  }
}

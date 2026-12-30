import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphChromeInsetsScope,
        MorphEmptyState,
        MorphNavScope,
        MorphSectionHeader,
        MorphSegmentOption,
        MorphSegmentedControl,
        MorphToastTone,
        showMorphDialog;

import 'ledger_engine.dart';
import 'overview/pool_editor_dialog.dart';
import 'overview/pool_water_card.dart';
import 'overview/projects_section.dart';
import 'ui_helpers.dart';

/// Dedicated NavigationBar tab pairing Monthly Budget Pools and Detached Project Budgets.
class BudgetsTab extends StatefulWidget {
  const BudgetsTab({
    super.key,
    required this.engine,
    required this.selectedMonth,
    required this.onPullSync,
    required this.onEngineChanged,
    required this.onFilterByProject,
    this.scrollToTopSignal,
  });

  final FlutterLedgerEngine engine;
  final String selectedMonth;
  final Future<void> Function() onPullSync;
  final VoidCallback onEngineChanged;
  final void Function(String tagId) onFilterByProject;
  final ValueListenable<int>? scrollToTopSignal;

  @override
  State<BudgetsTab> createState() => _BudgetsTabState();
}

class _BudgetsTabState extends State<BudgetsTab> {
  int _segmentIndex = 0; // 0 = 月度预算池, 1 = 专项预算
  final ScrollController _poolsScrollCtrl = ScrollController();
  final ScrollController _projectsScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.scrollToTopSignal?.addListener(_handleScrollToTop);
  }

  @override
  void didUpdateWidget(covariant BudgetsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollToTopSignal != widget.scrollToTopSignal) {
      oldWidget.scrollToTopSignal?.removeListener(_handleScrollToTop);
      widget.scrollToTopSignal?.addListener(_handleScrollToTop);
    }
  }

  @override
  void dispose() {
    widget.scrollToTopSignal?.removeListener(_handleScrollToTop);
    _poolsScrollCtrl.dispose();
    _projectsScrollCtrl.dispose();
    super.dispose();
  }

  void _handleScrollToTop() {
    final ctrl = _segmentIndex == 0 ? _poolsScrollCtrl : _projectsScrollCtrl;
    if (!mounted || !ctrl.hasClients || ctrl.offset <= 0) return;
    ctrl.animateTo(
      0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _openPoolEditorDialog(
    BuildContext context, {
    Map<String, dynamic>? existingPoolStatus,
  }) async {
    final engine = widget.engine;
    final selectedMonth = widget.selectedMonth;
    final isEdit = existingPoolStatus != null;
    final poolId = isEdit
        ? existingPoolStatus['pool_id'] as String
        : 'POOL_${DateTime.now().millisecondsSinceEpoch}';
    final defList =
        engine.budgetPools.where((p) => p['id'] == poolId).toList();
    final def = defList.isNotEmpty ? defList.first : null;

    final result = await showMorphDialog<PoolDialogResult>(
      context: context,
      builder: (_) => PoolEditorDialog(
        isEdit: isEdit,
        selectedMonth: selectedMonth,
        initialName: isEdit ? (existingPoolStatus['pool_name'] as String) : '',
        initialAlloc: isEdit
            ? (existingPoolStatus['base_allocation'] as String)
            : '300.00',
        initialRollover: (def?['rollover_strategy'] as String?) ?? 'ACCUMULATE',
        initialDescription: (def?['description'] as String?) ?? '',
        initialKeywords: (def?['keywords'] as String?) ?? '',
      ),
    );

    if (result == null) return;
    try {
      engine.runBatch(() {
        engine.upsertBudgetPool(
          id: poolId,
          name: result.name,
          rolloverStrategy: result.rolloverStrategy,
          description: result.description.isEmpty ? null : result.description,
          keywords: result.keywords,
          isMonthlyBudget: true,
        );
        engine.setMonthlyBudget(
          yearMonth: selectedMonth,
          poolId: poolId,
          baseAllocation: result.baseAllocation,
        );
      });
      widget.onEngineChanged();
      if (context.mounted) {
        showLedgerSnackBar(
          context,
          isEdit
              ? '已更新【${result.name}】本月预算'
              : '已创建资金池【${result.name}】',
          tone: MorphToastTone.success,
        );
      }
    } catch (e) {
      if (context.mounted) {
        showLedgerSnackBar(context, '保存预算池失败: $e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final selectedMonth = widget.selectedMonth;
    final dashboard = engine.getMonthlyBudgetDashboard(selectedMonth);
    final dailySummary = engine.getDailyBudgetSummary(selectedMonth);
    final pools =
        (dashboard['pools'] as List<dynamic>).cast<Map<String, dynamic>>();
    final remDays = (dailySummary['remainingDays'] as num?)?.toInt() ?? 15;
    final monthTimeProgress = computeMonthTimeProgress(selectedMonth);

    final hPad = math.max(16.0, (MediaQuery.sizeOf(context).width - 760) / 2);

    return Column(
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(
            hPad,
            MorphChromeInsetsScope.topPaddingOf(context, extra: 12),
            hPad,
            8,
          ),
          child: MorphSegmentedControl<int>(
            options: const <MorphSegmentOption<int>>[
              MorphSegmentOption<int>(
                value: 0,
                icon: Icons.account_balance_wallet_outlined,
                label: '月度预算池',
              ),
              MorphSegmentOption<int>(
                value: 1,
                icon: Icons.flag_outlined,
                label: '专项预算',
              ),
            ],
            selectedValue: _segmentIndex,
            onChanged: (idx) {
              setState(() => _segmentIndex = idx);
            },
          ),
        ),
        Expanded(
          child: RefreshIndicator.adaptive(
            onRefresh: widget.onPullSync,
            child: _segmentIndex == 0
                ? ListView(
                    controller: _poolsScrollCtrl,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      hPad,
                      4,
                      hPad,
                      MorphNavScope.bottomPaddingOf(context, extra: 24),
                    ),
                    children: <Widget>[
                      MorphSectionHeader(
                        title: '月度预算池水位 (${pools.length})',
                        padding: const EdgeInsets.only(bottom: 6),
                        trailing: TextButton.icon(
                          onPressed: () => _openPoolEditorDialog(context),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('新增/调配'),
                        ),
                      ),
                      if (pools.isEmpty)
                        MorphEmptyState(
                          compact: true,
                          icon: Icons.account_balance_wallet_outlined,
                          title: '暂无月度预算池',
                          subtitle: '点击下方按钮创建预算池，或通过「+」按钮直接记账',
                          actionLabel: '新建预算池',
                          actionIcon: Icons.add,
                          onAction: () => _openPoolEditorDialog(context),
                        )
                      else
                        for (final pool in pools)
                          PoolWaterCard(
                            engine: engine,
                            pool: pool,
                            remainingDays: remDays,
                            totalDiscount: double.tryParse(
                                  (pool['total_saved_discount'] as String?) ??
                                      '',
                                ) ??
                                0.0,
                            timeProgress: monthTimeProgress,
                            onTap: () => _openPoolEditorDialog(
                              context,
                              existingPoolStatus: pool,
                            ),
                          ),
                    ],
                  )
                : ListView(
                    controller: _projectsScrollCtrl,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      hPad,
                      4,
                      hPad,
                      MorphNavScope.bottomPaddingOf(context, extra: 24),
                    ),
                    children: <Widget>[
                      ProjectsSection(
                        engine: engine,
                        onEngineChanged: widget.onEngineChanged,
                        onFilterByProject: widget.onFilterByProject,
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

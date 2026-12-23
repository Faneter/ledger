import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphEmptyState,
        MorphNavScope,
        MorphSegmentOption,
        MorphSegmentedControl,
        showMorphDialog;

import 'ledger_engine.dart';
import 'recurring/recurring_rules_view.dart';
import 'timeline/transaction_card.dart';
import 'timeline/transaction_dialogs.dart';
import 'ui_helpers.dart';
import 'widgets/common_ui.dart';

class TimelineAndRecurringTab extends StatefulWidget {
  const TimelineAndRecurringTab({
    super.key,
    required this.engine,
    required this.selectedMonth,
    required this.onSettleFx,
    required this.onPullSync,
    required this.onEngineChanged,
    this.externalProjectFilter,
    this.externalFilterNonce = 0,
    this.scrollToTopSignal,
  });

  final FlutterLedgerEngine engine;
  final String selectedMonth;
  final Future<void> Function(Map<String, dynamic> tx) onSettleFx;
  final Future<void> Function() onPullSync;
  final VoidCallback onEngineChanged;
  final String? externalProjectFilter;
  final int externalFilterNonce;
  final ValueListenable<int>? scrollToTopSignal;

  @override
  State<TimelineAndRecurringTab> createState() =>
      _TimelineAndRecurringTabState();
}

class _TimelineAndRecurringTabState extends State<TimelineAndRecurringTab> {
  int _segmentIndex = 0; // 0 = 按日流水, 1 = 周期扣款
  String _keyword = '';
  String _typeFilter = 'ALL'; // ALL | EXPENSE | INCOME | PENDING_HOLD
  String _targetFilter = 'ALL'; // ALL | POOL:<id> | PROJECT:<id>
  final Set<String> _expandedTxIds = <String>{};
  final Map<String, bool> _monthGroupExpanded = <String, bool>{};
  final Map<String, bool> _dateGroupExpanded = <String, bool>{};
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _timelineScrollCtrl = ScrollController();
  final ScrollController _recurringScrollCtrl = ScrollController();

  void _handleScrollToTop() {
    final ctrl =
        _segmentIndex == 0 ? _timelineScrollCtrl : _recurringScrollCtrl;
    if (!mounted || !ctrl.hasClients || ctrl.offset <= 0) return;
    ctrl.animateTo(
      0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  bool _isMonthExpanded(String monthKey, bool hasActiveFilter) {
    return _monthGroupExpanded[monthKey] ??
        (hasActiveFilter || monthKey == widget.selectedMonth);
  }

  bool _isGroupExpanded(String dateStr, String todayStr, bool hasActiveFilter) {
    return _dateGroupExpanded[dateStr] ??
        (hasActiveFilter || dateStr == todayStr);
  }

  void _setKeyword(String next) {
    final prevTrim = _keyword.trim();
    final nextTrim = next.trim();
    setState(() {
      _keyword = next;
      if (prevTrim != nextTrim) {
        _monthGroupExpanded.clear();
        _dateGroupExpanded.clear();
      }
    });
  }

  int _cachedTxVersion = -1;
  String _cachedKeyword = '';
  String _cachedTypeFilter = 'ALL';
  String _cachedTargetFilter = 'ALL';
  List<Map<String, dynamic>> _cachedFilteredTxs = const <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    if (widget.externalFilterNonce > 0 &&
        widget.externalProjectFilter != null) {
      _targetFilter = 'PROJECT:${widget.externalProjectFilter}';
      _segmentIndex = 0;
    }
    widget.scrollToTopSignal?.addListener(_handleScrollToTop);
  }

  @override
  void didUpdateWidget(covariant TimelineAndRecurringTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollToTopSignal != widget.scrollToTopSignal) {
      oldWidget.scrollToTopSignal?.removeListener(_handleScrollToTop);
      widget.scrollToTopSignal?.addListener(_handleScrollToTop);
    }
    if (widget.selectedMonth != oldWidget.selectedMonth) {
      _monthGroupExpanded.clear();
    }
    if (widget.externalFilterNonce != oldWidget.externalFilterNonce &&
        widget.externalProjectFilter != null) {
      _targetFilter = 'PROJECT:${widget.externalProjectFilter}';
      _monthGroupExpanded.clear();
      _dateGroupExpanded.clear();
      _segmentIndex = 0;
    }
  }

  @override
  void dispose() {
    widget.scrollToTopSignal?.removeListener(_handleScrollToTop);
    _timelineScrollCtrl.dispose();
    _recurringScrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _filteredTransactions() {
    final currentVersion = widget.engine.stateVersion;
    if (_cachedTxVersion == currentVersion &&
        _cachedKeyword == _keyword &&
        _cachedTypeFilter == _typeFilter &&
        _cachedTargetFilter == _targetFilter) {
      return _cachedFilteredTxs;
    }
    final all = widget.engine.getAllActiveTransactions();
    final result = all.where((tx) {
      final h = tx['header'] as Map<String, dynamic>;
      final items = (tx['items'] as List<dynamic>).cast<Map<String, dynamic>>();

      if (_keyword.trim().isNotEmpty) {
        final kw = _keyword.trim().toLowerCase();
        final note = ((h['merchant_or_note'] as String?) ?? '').toLowerCase();
        final raw = ((h['raw_input_text'] as String?) ?? '').toLowerCase();
        final itemHit = items.any(
          (it) =>
              ((it['item_name'] as String?) ?? '').toLowerCase().contains(kw),
        );
        if (!note.contains(kw) && !raw.contains(kw) && !itemHit) return false;
      }

      if (_typeFilter == 'EXPENSE') {
        if (h['tx_type'] != 'EXPENSE') {
          return false;
        }
      } else if (_typeFilter == 'INCOME') {
        if (h['tx_type'] != 'INCOME') return false;
      } else if (_typeFilter == 'PENDING_HOLD') {
        if (h['settlement_status'] != 'PENDING_HOLD') return false;
      }

      if (_targetFilter.startsWith('POOL:')) {
        final poolId = _targetFilter.substring(5);
        final hit = items.any(
          (it) =>
              it['budget_pool_id'] == poolId && it['project_tag_id'] == null,
        );
        if (!hit) return false;
      } else if (_targetFilter.startsWith('PROJECT:')) {
        final tagId = _targetFilter.substring(8);
        final hit = items.any((it) => it['project_tag_id'] == tagId);
        if (!hit) return false;
      }

      return true;
    }).toList();
    _cachedTxVersion = currentVersion;
    _cachedKeyword = _keyword;
    _cachedTypeFilter = _typeFilter;
    _cachedTargetFilter = _targetFilter;
    _cachedFilteredTxs = result;
    return result;
  }

  void _softDeleteTransaction(BuildContext context, Map<String, dynamic> tx) {
    final h = tx['header'] as Map<String, dynamic>;
    final txId = h['id'] as String;

    widget.engine.deleteTransaction(txId);
    _expandedTxIds.remove(txId);
    widget.onEngineChanged();

    showLedgerSnackBar(
      context,
      '已删除账单：${h['merchant_or_note']}',
      actionLabel: '撤销',
      onAction: () {
        widget.engine.restoreTransaction(txId);
        widget.onEngineChanged();
      },
    );
  }

  Future<void> _rebindTransactionItem(
    String txId,
    int index,
    Map<String, dynamic> it,
  ) async {
    final picked = await showTargetPickerSheet(
      context,
      widget.engine,
      currentPoolId: it['budget_pool_id'] as String?,
      currentProjectTagId: it['project_tag_id'] as String?,
      title: '改绑「${it['item_name']}」归属池/专项',
    );
    if (picked == null || !mounted) return;
    widget.engine.updateTransaction(txId, <String, dynamic>{
      'item_updates': <Map<String, dynamic>>[
        <String, dynamic>{
          'index': index,
          'id': it['id'],
          'budget_pool_id': picked['budget_pool_id'],
          'project_tag_id': picked['project_tag_id'],
        },
      ],
    });
    widget.onEngineChanged();
    showLedgerSnackBar(
      context,
      '已重算子项「${it['item_name']}」归属',
    );
  }

  Future<void> _openEditTransactionDialog(Map<String, dynamic> tx) async {
    final h = tx['header'] as Map<String, dynamic>;
    final result = await showMorphDialog<Map<String, String>>(
      context: context,
      builder: (_) => EditTransactionDialog(
        initialNote: (h['merchant_or_note'] as String?) ?? '',
        initialGross: (h['total_gross'] as String?) ?? '0.00',
        initialDiscount:
            (headerTotalDiscountCents(h) / 100).toStringAsFixed(2),
        initialDate: (h['tx_date'] as String?) ?? getLocalTodayDateStr(),
      ),
    );

    if (result != null) {
      try {
        widget.engine.updateTransaction(h['id'] as String, result);
        widget.onEngineChanged();
        if (mounted) showLedgerSnackBar(context, '账单已更新并重算分摊');
      } catch (e) {
        if (mounted) showLedgerSnackBar(context, '更新失败: $e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator.adaptive(
      onRefresh: widget.onPullSync,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: MorphSegmentedControl<int>(
              options: const <MorphSegmentOption<int>>[
                MorphSegmentOption<int>(
                  value: 0,
                  icon: Icons.receipt_long_outlined,
                  label: '按日流水',
                ),
                MorphSegmentOption<int>(
                  value: 1,
                  icon: Icons.event_repeat_outlined,
                  label: '周期扣款',
                ),
              ],
              selectedValue: _segmentIndex,
              onChanged: (idx) {
                setState(() => _segmentIndex = idx);
              },
            ),
          ),
          Expanded(
            child: _segmentIndex == 0
                ? _buildTimelineList(context)
                : RecurringRulesView(
                    engine: widget.engine,
                    onEngineChanged: widget.onEngineChanged,
                    scrollController: _recurringScrollCtrl,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineList(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final savedFg =
        isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);
    final savedBg = isDark
        ? const Color(0xFF065F46).withValues(alpha: 0.65)
        : const Color(0xFFD1FAE5);
    final holdBg = isDark
        ? Colors.amber.shade900.withValues(alpha: 0.45)
        : Colors.amber.shade100;
    final holdFg = isDark ? Colors.amber.shade200 : Colors.amber.shade900;
    final filtered = _filteredTransactions();

    var sumExpenseCents = 0;
    var sumIncomeCents = 0;
    var sumDiscountCents = 0;
    final monthGroups = <_MonthGroup>[];
    final monthIndexByKey = <String, int>{};

    for (final tx in filtered) {
      final h = tx['header'] as Map<String, dynamic>;
      final dateKey = (h['tx_date'] as String?) ?? '';
      final monthKey = dateKey.length >= 7 ? dateKey.substring(0, 7) : dateKey;
      final isIncome = h['tx_type'] == 'INCOME';
      final isPendingHold = h['settlement_status'] == 'PENDING_HOLD';
      final net = double.tryParse((h['total_net'] as String?) ?? '0') ?? 0;
      final netCents = (net * 100).round();
      final discCents = isIncome ? 0 : headerTotalDiscountCents(h);

      if (isIncome) {
        sumIncomeCents += netCents;
      } else {
        sumExpenseCents += netCents;
        if (discCents > 0) {
          sumDiscountCents += discCents;
        }
      }

      final existingMonthIdx = monthIndexByKey[monthKey];
      final _MonthGroup monthGroup;
      if (existingMonthIdx == null) {
        monthIndexByKey[monthKey] = monthGroups.length;
        monthGroup = _MonthGroup(monthKey: monthKey);
        monthGroups.add(monthGroup);
      } else {
        monthGroup = monthGroups[existingMonthIdx];
      }

      monthGroup.txCount += 1;
      if (isIncome) {
        monthGroup.incomeCents += netCents;
      } else {
        monthGroup.expenseCents += netCents;
        if (discCents > 0) {
          monthGroup.discountCents += discCents;
        }
      }
      if (isPendingHold) {
        monthGroup.pendingHoldCount += 1;
      }

      final dateExpenseCents = isIncome ? 0 : netCents;
      final existingDateIdx = monthGroup.dateIndexByKey[dateKey];
      if (existingDateIdx == null) {
        monthGroup.dateIndexByKey[dateKey] = monthGroup.dateGroups.length;
        monthGroup.dateGroups.add(
          _DateGroup(
            dateStr: dateKey,
            txs: <Map<String, dynamic>>[tx],
            netExpenseCents: dateExpenseCents,
            pendingHoldCount: isPendingHold ? 1 : 0,
          ),
        );
      } else {
        final dg = monthGroup.dateGroups[existingDateIdx];
        dg.txs.add(tx);
        dg.netExpenseCents += dateExpenseCents;
        if (isPendingHold) {
          dg.pendingHoldCount += 1;
        }
      }
    }

    final sumExpense = sumExpenseCents / 100;
    final sumIncome = sumIncomeCents / 100;
    final sumDiscount = sumDiscountCents / 100;

    final todayStr = getLocalTodayDateStr();
    final trimmedKw = _keyword.trim();
    final hasActiveFilter = trimmedKw.isNotEmpty ||
        _targetFilter != 'ALL' ||
        _typeFilter == 'PENDING_HOLD';

    final flatEntries = <Object>[];
    for (final monthGroup in monthGroups) {
      flatEntries.add(monthGroup);
      if (_isMonthExpanded(monthGroup.monthKey, hasActiveFilter)) {
        for (final dateGroup in monthGroup.dateGroups) {
          flatEntries.add(dateGroup);
          if (_isGroupExpanded(dateGroup.dateStr, todayStr, hasActiveFilter)) {
            flatEntries.addAll(dateGroup.txs);
          }
        }
      }
    }
    const tabularFigures = <FontFeature>[FontFeature.tabularFigures()];

    return CustomScrollView(
      controller: _timelineScrollCtrl,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: <Widget>[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Search & Filter strip
                TextField(
                  controller: _searchCtrl,
                  onChanged: _setKeyword,
                  decoration: InputDecoration(
                    hintText: '搜索商户名、算式或子商品...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    suffixIcon: _keyword.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              _setKeyword('');
                            },
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      for (final opt in const <(String, String)>[
                        ('ALL', '全部'),
                        ('EXPENSE', '支出'),
                        ('INCOME', '收入'),
                        ('PENDING_HOLD', '待清算'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(opt.$2),
                            selected: _typeFilter == opt.$1,
                            onSelected: (_) {
                              final next = opt.$1;
                              setState(() {
                                final involvesPending =
                                    _typeFilter == 'PENDING_HOLD' ||
                                        next == 'PENDING_HOLD';
                                _typeFilter = next;
                                if (involvesPending) {
                                  _monthGroupExpanded.clear();
                                  _dateGroupExpanded.clear();
                                }
                              });
                            },
                          ),
                        ),
                      if (_targetFilter != 'ALL')
                        InputChip(
                          visualDensity: VisualDensity.compact,
                          selected: true,
                          label: Text(
                            _targetFilter.startsWith('PROJECT:')
                                ? '#${projectTagNameById(widget.engine, _targetFilter.substring(8))}'
                                : poolNameById(
                                    widget.engine,
                                    _targetFilter.substring(5),
                                  ),
                          ),
                          onDeleted: () => setState(() {
                            _targetFilter = 'ALL';
                            _monthGroupExpanded.clear();
                            _dateGroupExpanded.clear();
                          }),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  key: const ValueKey<String>('timeline_summary_bar'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        '${filtered.length} 笔',
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: <Widget>[
                            Align(
                              alignment: Alignment.centerRight,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  '支出 ¥${sumExpense.toStringAsFixed(2)} · 收入 +¥${sumIncome.toStringAsFixed(2)}',
                                  maxLines: 1,
                                  softWrap: false,
                                  textAlign: TextAlign.end,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurfaceVariant,
                                    fontFeatures: tabularFigures,
                                  ),
                                ),
                              ),
                            ),
                            if (sumDiscountCents > 0) ...<Widget>[
                              const SizedBox(height: 4),
                              LedgerBadge(
                                key: const ValueKey<String>(
                                  'timeline_summary_saved_badge',
                                ),
                                label: '省 ¥${sumDiscount.toStringAsFixed(2)}',
                                backgroundColor: savedBg,
                                foregroundColor: savedFg,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                fontFeatures: tabularFigures,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (filtered.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                48,
                16,
                MorphNavScope.bottomPaddingOf(context, extra: 24),
              ),
              child: const MorphEmptyState(
                compact: true,
                showCard: false,
                icon: Icons.receipt_long_outlined,
                title: '暂无匹配的交易流水，点击右下角「+」开始记录',
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              MorphNavScope.bottomPaddingOf(context, extra: 24),
            ),
            sliver: SliverList.builder(
              itemCount: flatEntries.length,
              itemBuilder: (context, index) {
                final entry = flatEntries[index];
                if (entry is _MonthGroup) {
                  final isSelectedMonth =
                      entry.monthKey == widget.selectedMonth;
                  final isMonthExpanded =
                      _isMonthExpanded(entry.monthKey, hasActiveFilter);
                  final summaryText = formatMonthGroupSummary(
                    monthKey: entry.monthKey,
                    txCount: entry.txCount,
                    expenseCents: entry.expenseCents,
                    incomeCents: entry.incomeCents,
                    discountCents: entry.discountCents,
                  );
                  return Padding(
                    padding: EdgeInsets.fromLTRB(0, index == 0 ? 0 : 10, 0, 6),
                    child: Material(
                      color: cs.surfaceContainerHighest.withValues(
                        alpha: isSelectedMonth ? 0.72 : 0.45,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: isSelectedMonth
                            ? BorderSide(
                                color: cs.primary.withValues(alpha: 0.28),
                              )
                            : BorderSide.none,
                      ),
                      child: InkWell(
                        key: ValueKey<String>('month_group_${entry.monthKey}'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          setState(() {
                            _monthGroupExpanded[entry.monthKey] =
                                !isMonthExpanded;
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 9,
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                isMonthExpanded
                                    ? Icons.expand_more_rounded
                                    : Icons.chevron_right_rounded,
                                size: 20,
                                color: isSelectedMonth
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      summaryText,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: cs.onSurface,
                                        fontFeatures: tabularFigures,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (entry.pendingHoldCount > 0) ...<Widget>[
                                const SizedBox(width: 6),
                                LedgerBadge(
                                  key: ValueKey<String>(
                                    'month_pending_badge_${entry.monthKey}',
                                  ),
                                  label: '待清算 ${entry.pendingHoldCount}',
                                  backgroundColor: holdBg,
                                  foregroundColor: holdFg,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  fontFeatures: tabularFigures,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }
                if (entry is _DateGroup) {
                  final label = _formatDateGroupLabel(entry.dateStr);
                  final netText =
                      (entry.netExpenseCents / 100).toStringAsFixed(2);
                  final isExpanded = _isGroupExpanded(
                    entry.dateStr,
                    todayStr,
                    hasActiveFilter,
                  );
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(6, 4, 0, 4),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        setState(() {
                          _dateGroupExpanded[entry.dateStr] = !isExpanded;
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 4,
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              isExpanded
                                  ? Icons.expand_more_rounded
                                  : Icons.chevron_right_rounded,
                              size: 18,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 2),
                            Expanded(
                              child: Row(
                                children: <Widget>[
                                  Flexible(
                                    child: Text(
                                      '$label · ${entry.txs.length} 笔',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurfaceVariant,
                                        fontFeatures: tabularFigures,
                                      ),
                                    ),
                                  ),
                                  if (entry.pendingHoldCount > 0) ...<Widget>[
                                    const SizedBox(width: 6),
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        color: Colors.amber.shade700,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '净支 ¥$netText',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                                fontFeatures: tabularFigures,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                final tx = entry as Map<String, dynamic>;
                final h = tx['header'] as Map<String, dynamic>;
                final txId = h['id'] as String;
                final isExpanded = _expandedTxIds.contains(txId);
                return TransactionCard(
                  engine: widget.engine,
                  tx: tx,
                  isExpanded: isExpanded,
                  highlightKeyword: trimmedKw,
                  onToggleExpand: () {
                    setState(() {
                      if (isExpanded) {
                        _expandedTxIds.remove(txId);
                      } else {
                        _expandedTxIds.add(txId);
                      }
                    });
                  },
                  onDelete: () => _softDeleteTransaction(context, tx),
                  onEdit: () => _openEditTransactionDialog(tx),
                  onSettleFx: () => widget.onSettleFx(tx),
                  onRebindItem: (itemIdx, item) =>
                      _rebindTransactionItem(txId, itemIdx, item),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _MonthGroup {
  _MonthGroup({required this.monthKey});

  final String monthKey;
  int txCount = 0;
  int expenseCents = 0;
  int incomeCents = 0;
  int discountCents = 0;
  int pendingHoldCount = 0;
  final List<_DateGroup> dateGroups = <_DateGroup>[];
  final Map<String, int> dateIndexByKey = <String, int>{};
}

class _DateGroup {
  _DateGroup({
    required this.dateStr,
    required this.txs,
    required this.netExpenseCents,
    required this.pendingHoldCount,
  });

  final String dateStr;
  final List<Map<String, dynamic>> txs;
  int netExpenseCents;
  int pendingHoldCount;
}

const List<String> _weekdaysZh = <String>[
  '周一',
  '周二',
  '周三',
  '周四',
  '周五',
  '周六',
  '周日',
];

String formatMonthGroupLabel(String monthKey) {
  final parts = monthKey.split('-');
  if (parts.length == 2) {
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    if (year != null && month != null && month >= 1 && month <= 12) {
      return '${year.toString().padLeft(4, '0')}年${month.toString().padLeft(2, '0')}月';
    }
  }
  return monthKey;
}

String formatMonthGroupSummary({
  required String monthKey,
  required int txCount,
  required int expenseCents,
  required int incomeCents,
  required int discountCents,
}) {
  final buf = StringBuffer(formatMonthGroupLabel(monthKey))
    ..write(' · $txCount 笔');
  if (expenseCents == 0 && incomeCents > 0) {
    buf.write(' · 收 +¥${(incomeCents / 100).toStringAsFixed(2)}');
  } else {
    buf.write(' · 支 ¥${(expenseCents / 100).toStringAsFixed(2)}');
  }
  if (discountCents > 0) {
    buf.write(' · 省 ¥${(discountCents / 100).toStringAsFixed(2)}');
  }
  return buf.toString();
}

String _formatDateGroupLabel(String dateStr) {
  final dt = DateTime.tryParse(dateStr);
  if (dt == null) return dateStr;
  final mm = dt.month.toString().padLeft(2, '0');
  final dd = dt.day.toString().padLeft(2, '0');
  final weekday = _weekdaysZh[dt.weekday - 1];
  return '$mm月$dd日 $weekday';
}

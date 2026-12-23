import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart' show MorphNavScope;

import 'ledger_engine.dart';
import 'overview/daily_allowance_card.dart';
import 'overview/pool_water_card.dart' show PendingFxBanner;
import 'ui_helpers.dart';

class OverviewTab extends StatelessWidget {
  const OverviewTab({
    super.key,
    required this.engine,
    required this.selectedMonth,
    required this.onSettleFx,
    required this.onPullSync,
    required this.onEngineChanged,
    this.scrollController,
  });

  final FlutterLedgerEngine engine;
  final String selectedMonth;
  final Future<void> Function(Map<String, dynamic> tx) onSettleFx;
  final Future<void> Function() onPullSync;
  final VoidCallback onEngineChanged;
  final ScrollController? scrollController;

  void _showPendingHoldSheet(
    BuildContext context,
    List<Map<String, dynamic>> holdTxs,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '本月待清算外币预授权 (${holdTxs.length})',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              for (final tx in holdTxs)
                Builder(
                  builder: (_) {
                    final h = tx['header'] as Map<String, dynamic>;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  (h['merchant_or_note'] as String?) ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${h['original_currency']} ${h['original_amount']} · 冻结 ¥${h['hold_amount_cny']}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontFeatures: const <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              onSettleFx(tx);
                            },
                            child: const Text('去清算'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final todayMetrics = engine.getOverviewTodayMetrics(selectedMonth);
    final pendingFxTxs = engine.getPendingFxTransactions();
    final pendingRules = engine.getPendingRecurringRules(selectedMonth);
    final monthPendingFxTxs = pendingFxTxs.where((tx) {
      final h = tx['header'] as Map<String, dynamic>;
      final txDate = (h['tx_date'] as String?) ?? '';
      return txDate.startsWith(selectedMonth);
    }).toList();

    final totalMonthBudgetText =
        (todayMetrics['totalMonthlyBudget'] as String?) ?? '0.00';
    final totalMonthNetSpentText =
        (todayMetrics['totalMonthlySpent'] as String?) ?? '0.00';
    final totalMonthRemainingText =
        (todayMetrics['totalMonthlyRemaining'] as String?) ?? '0.00';
    final totalMonthSavedText =
        (todayMetrics['totalMonthlySaved'] as String?) ?? '0.00';
    final totalMonthRolloverText =
        (todayMetrics['totalMonthlyRollover'] as String?) ?? '0.00';

    final totalBudget = double.tryParse(totalMonthBudgetText) ?? 0.0;
    final totalSpent = double.tryParse(totalMonthNetSpentText) ?? 0.0;
    final totalRemaining = double.tryParse(totalMonthRemainingText) ?? 0.0;
    final totalSaved = double.tryParse(totalMonthSavedText) ?? 0.0;
    final totalRollover = double.tryParse(totalMonthRolloverText) ?? 0.0;

    final daysInMonth = (todayMetrics['daysInMonth'] as num?)?.toInt() ?? 30;
    final elapsedDays = (todayMetrics['elapsedDays'] as num?)?.toInt() ?? 0;
    final monthTimeProgress = (daysInMonth > 0 && elapsedDays > 0)
        ? (elapsedDays / daysInMonth).clamp(0.0, 1.0)
        : null;

    final remDays = (todayMetrics['remainingDays'] as num?)?.toInt() ?? 15;
    final dailyPoolRemainingText =
        (todayMetrics['todayDailyPoolRemaining'] as String?) ?? '0.00';
    final dailyPoolSavedText =
        (todayMetrics['todayDailyPoolSaved'] as String?) ?? '0.00';
    final pendingHoldTotalText =
        (todayMetrics['monthlyPendingHoldTotal'] as String?) ?? '0.00';

    return RefreshIndicator.adaptive(
      onRefresh: onPullSync,
      child: ListView(
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          MorphNavScope.bottomPaddingOf(context, extra: 24),
        ),
        children: <Widget>[
          // 1. Dynamic Pending Banner: Foreign Currency Pre-Auth Holds
          if (pendingFxTxs.isNotEmpty) ...<Widget>[
            PendingFxBanner(
              pendingFxTxs: pendingFxTxs,
              onSettleFx: onSettleFx,
            ),
            const SizedBox(height: 10),
          ],

          // 2. Dynamic Pending Banner: Recurring Rules due (swipe left to dismiss, tap to record)
          if (pendingRules.isNotEmpty) ...<Widget>[
            for (final rule in pendingRules)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Dismissible(
                  key: ValueKey<String>('pending_rule_${rule['id']}'),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 16),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text('左滑忽略'),
                  ),
                  onDismissed: (_) {
                    engine.dismissRecurringRule(rule['id'] as int);
                    onEngineChanged();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.event_repeat,
                          size: 18,
                          color: cs.onSecondaryContainer,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '本月固定账单待入账 · ${rule['title']}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                  color: cs.onSecondaryContainer,
                                ),
                              ),
                              Text(
                                '每月 ${rule['trigger_day']} 日 · ${rule['currency']} ${rule['amount']} (左滑忽略)',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSecondaryContainer
                                      .withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () {
                            final tx =
                                engine.executeRecurringRule(rule['id'] as int);
                            final h = tx['header'] as Map<String, dynamic>;
                            onEngineChanged();
                            showLedgerSnackBar(
                              context,
                              '固定账单已入账: ${h['merchant_or_note']} ¥${h['total_net']}',
                            );
                          },
                          child: const Text('一键入账'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],

          // 3. Top Hero Stacked Dual Cards: Monthly Overview + Today Decision
          DailyAllowanceCard(
            dailyAvailableAmount:
                (todayMetrics['dailyAllowance'] as String?) ?? '0.00',
            remainingDays: remDays,
            todaySpentText: (todayMetrics['todaySpent'] as String?) ?? '0.00',
            todayDailyPoolSpentText:
                (todayMetrics['todayDailyPoolSpent'] as String?) ?? '0.00',
            todayDailyPoolRemaining:
                double.tryParse(dailyPoolRemainingText) ?? 0.0,
            todayDailyPoolRemainingText: dailyPoolRemainingText,
            todayDailyPoolSaved: double.tryParse(dailyPoolSavedText) ?? 0.0,
            todayDailyPoolSavedText: dailyPoolSavedText,
            todayDailyOverBaselineText:
                (todayMetrics['todayDailyOverBaseline'] as String?) ?? '0.00',
            isTodayDailyOverBaseline:
                todayMetrics['isTodayDailyOverBaseline'] == true,
            yesterdayClosingRemainingText:
                todayMetrics['yesterdayClosingRemaining'] as String?,
            dailyPoolName: todayMetrics['dailyPoolName'] as String?,
            totalMonthBudget: totalBudget,
            totalMonthNetSpent: totalSpent,
            totalMonthRemaining: totalRemaining,
            totalMonthSaved: totalSaved,
            totalMonthBudgetText: totalMonthBudgetText,
            totalMonthNetSpentText: totalMonthNetSpentText,
            totalMonthSavedText: totalMonthSavedText,
            totalMonthRemainingText: totalMonthRemainingText,
            totalMonthRollover: totalRollover,
            hasMonthlyRollover: todayMetrics['hasMonthlyRollover'] == true,
            monthlyRemainingPercent:
                (todayMetrics['monthlyRemainingPercent'] as num?)?.toDouble(),
            monthlyVoucherSavedText:
                (todayMetrics['monthlyVoucherSaved'] as String?) ?? '0.00',
            monthlyOrderDiscountSavedText:
                (todayMetrics['monthlyOrderDiscountSaved'] as String?) ??
                    '0.00',
            monthlyPendingHoldTotal:
                double.tryParse(pendingHoldTotalText) ?? 0.0,
            monthlyPendingHoldTotalText: pendingHoldTotalText,
            monthlyPendingHoldCount:
                (todayMetrics['monthlyPendingHoldCount'] as num?)?.toInt() ?? 0,
            onTapPendingHold: monthPendingFxTxs.isNotEmpty
                ? () => _showPendingHoldSheet(context, monthPendingFxTxs)
                : null,
            timeProgress: monthTimeProgress,
          ),
        ],
      ),
    );
  }
}

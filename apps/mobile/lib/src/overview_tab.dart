import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show MorphChromeInsetsScope, MorphNavScope, MorphToastTone;

import 'ledger_engine.dart';
import 'overview/daily_allowance_card.dart';
import 'ui_helpers.dart';

class OverviewTab extends StatelessWidget {
  const OverviewTab({
    super.key,
    required this.engine,
    required this.selectedMonth,
    required this.onPullSync,
    required this.onEngineChanged,
    this.scrollController,
  });

  final FlutterLedgerEngine engine;
  final String selectedMonth;
  final Future<void> Function() onPullSync;
  final VoidCallback onEngineChanged;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final todayMetrics = engine.getOverviewTodayMetrics(selectedMonth);
    final pendingRules = engine.getPendingRecurringRules(selectedMonth);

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

    final hPad = math.max(16.0, (MediaQuery.sizeOf(context).width - 760) / 2);

    return RefreshIndicator.adaptive(
      edgeOffset: MorphChromeInsetsScope.topInsetOf(context),
      onRefresh: onPullSync,
      child: ListView(
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          hPad,
          MorphChromeInsetsScope.topPaddingOf(context, extra: 12),
          hPad,
          MorphNavScope.bottomPaddingOf(context, extra: 24),
        ),
        children: <Widget>[
          // Dynamic Pending Banner: Recurring Rules due (swipe left to dismiss for this month)
          if (pendingRules.isNotEmpty) ...<Widget>[
            for (final rule in pendingRules)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Dismissible(
                  key: ValueKey<String>(
                    'pending_rule_${selectedMonth}_${rule['id']}',
                  ),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 16),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text('左滑忽略本月'),
                  ),
                  onDismissed: (_) {
                    engine.dismissRecurringRule(
                      rule['id'] as int,
                      selectedMonth,
                    );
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
                                '${rule['cron_cycle'] == 'YEARLY' ? '每年' : '每月'} ${rule['trigger_day']} 日 · ¥${rule['amount']} (左滑忽略本月)',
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
                              tone: MorphToastTone.success,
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

          // Top Hero Stacked Dual Cards: Monthly Overview + Today Decision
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
            timeProgress: monthTimeProgress,
          ),
        ],
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphAlertDialog,
        MorphDialogAction,
        MorphEmptyState,
        MorphGroupedSection,
        MorphNavScope,
        MorphSectionHeader,
        MorphToastTone,
        showMorphDialog;

import '../ledger_engine.dart';
import '../ui_helpers.dart';
import 'add_rule_dialog.dart';

/// Recurring billing rules panel rendered inside TimelineAndRecurringTab.
class RecurringRulesView extends StatefulWidget {
  const RecurringRulesView({
    super.key,
    required this.engine,
    required this.onEngineChanged,
    this.scrollController,
  });

  final FlutterLedgerEngine engine;
  final VoidCallback onEngineChanged;
  final ScrollController? scrollController;

  @override
  State<RecurringRulesView> createState() => _RecurringRulesViewState();
}

class _RecurringRulesViewState extends State<RecurringRulesView> {
  Future<void> _showAddRuleDialog() async {
    final res = await showMorphDialog<AddRuleResult>(
      context: context,
      builder: (_) => AddRuleDialog(budgetPools: widget.engine.budgetPools),
    );
    if (res == null || !mounted) return;
    try {
      widget.engine.upsertRecurringRule(
        title: res.title,
        cronCycle: res.cronCycle,
        triggerDay: res.triggerDay,
        currency: res.currency,
        amount: res.amount,
        budgetPoolId: res.budgetPoolId,
      );
      widget.onEngineChanged();
      showLedgerSnackBar(
        context,
        '已新增周期规则【${res.title}】',
        tone: MorphToastTone.success,
      );
    } catch (e) {
      showLedgerSnackBar(context, '保存规则失败: $e', isError: true);
    }
  }

  Future<void> _confirmDeleteRule(Map<String, dynamic> rule) async {
    final title = rule['title'] as String;
    final confirmed = await showMorphDialog<bool>(
      context: context,
      builder: (ctx) => MorphAlertDialog(
        title: '删除周期规则？',
        content: Text('确认删除周期规则「$title」？已入账的历史账单不受影响。'),
        actions: <MorphDialogAction>[
          MorphDialogAction(
            label: '取消',
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          MorphDialogAction(
            label: '删除',
            isDestructive: true,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    widget.engine.deleteRecurringRule(rule['id'] as int);
    widget.onEngineChanged();
    showLedgerSnackBar(context, '已删除周期规则【$title】');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final engine = widget.engine;
    final hPad = math.max(16.0, (MediaQuery.sizeOf(context).width - 760) / 2);

    return ListView(
      controller: widget.scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        hPad,
        4,
        hPad,
        MorphNavScope.bottomPaddingOf(context, extra: 24),
      ),
      children: <Widget>[
        if (engine.recurringRules.isEmpty) ...<Widget>[
          MorphSectionHeader(
            title: '周期性扣款规则 (0)',
            padding: const EdgeInsets.only(bottom: 6),
            trailing: TextButton.icon(
              onPressed: _showAddRuleDialog,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新增规则'),
            ),
          ),
          MorphEmptyState(
            compact: true,
            icon: Icons.event_repeat_outlined,
            title: '暂无周期性扣款规则',
            subtitle: '设置房租、会员等定期支出，到期自动提醒入账',
            actionLabel: '创建周期规则',
            actionIcon: Icons.add,
            onAction: _showAddRuleDialog,
          ),
        ] else
          MorphGroupedSection(
            headerTitle: '周期性扣款规则 (${engine.recurringRules.length})',
            headerTrailing: TextButton.icon(
              onPressed: _showAddRuleDialog,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新增规则'),
            ),
            dividerIndent: 12,
            children: <Widget>[
              for (final rule in engine.recurringRules)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              rule['title'] as String,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Text(
                            '${rule['currency']} ${rule['amount']}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: cs.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${rule['cron_cycle'] == 'MONTHLY' ? '每月' : '每年'} 第 ${rule['trigger_day']} 日 · 归属 ${poolNameById(engine, rule['budget_pool_id'] as String?)}',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: <Widget>[
                          IconButton(
                            tooltip: '删除规则',
                            icon: const Icon(Icons.delete_outline, size: 19),
                            onPressed: () => _confirmDeleteRule(rule),
                          ),
                          const SizedBox(width: 4),
                          FilledButton.tonalIcon(
                            onPressed: () {
                              final tx =
                                  engine.executeRecurringRule(rule['id'] as int);
                              final h = tx['header'] as Map<String, dynamic>;
                              widget.onEngineChanged();
                              showLedgerSnackBar(
                                context,
                                '周期账单已入账: ${h['merchant_or_note']} ¥${h['total_net']}',
                                tone: MorphToastTone.success,
                              );
                            },
                            icon: const Icon(Icons.bolt_rounded, size: 16),
                            label: const Text('立即入账'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

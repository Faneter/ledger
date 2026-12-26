import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphAlertDialog,
        MorphDialogAction,
        MorphOptionItem,
        MorphSelectField;

import '../widgets/common_ui.dart';

class AddRuleResult {
  const AddRuleResult({
    required this.title,
    required this.cronCycle,
    required this.triggerDay,
    required this.currency,
    required this.amount,
    required this.budgetPoolId,
  });

  final String title;
  final String cronCycle;
  final int triggerDay;
  final String currency;
  final String amount;
  final String? budgetPoolId;
}

class AddRuleDialog extends StatefulWidget {
  const AddRuleDialog({super.key, required this.budgetPools});

  final List<Map<String, dynamic>> budgetPools;

  @override
  State<AddRuleDialog> createState() => _AddRuleDialogState();
}

class _AddRuleDialogState extends State<AddRuleDialog> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _amtCtrl = TextEditingController(text: '20.00');
  final TextEditingController _dayCtrl = TextEditingController(text: '1');
  String _cycle = 'MONTHLY';
  String _currency = 'CNY';
  String? _poolId;
  String? _error;

  @override
  void initState() {
    super.initState();
    final ids = widget.budgetPools.map((p) => p['id'] as String).toList();
    _poolId = ids.contains('POOL_FIXED')
        ? 'POOL_FIXED'
        : (ids.isNotEmpty ? ids.first : null);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _amtCtrl.dispose();
    _dayCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MorphAlertDialog(
      title: '新增周期性扣款规则',
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: '规则名称（如 校园宽带 / iCloud）',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _amtCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '金额',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: CurrencyDropdownField(
                    value: _currency,
                    currencies: const <String>['CNY', 'USD', 'JPY', 'EUR'],
                    onChanged: (v) {
                      if (v != null) setState(() => _currency = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: MorphSelectField<String>(
                    selectedValue: _cycle,
                    sheetTitle: '选择扣款周期',
                    tooltip: '周期',
                    semanticLabel:
                        '周期: ${_cycle == 'MONTHLY' ? '每月' : '每年'}',
                    options: const <MorphOptionItem<String>>[
                      MorphOptionItem<String>(value: 'MONTHLY', label: '每月'),
                      MorphOptionItem<String>(value: 'YEARLY', label: '每年'),
                    ],
                    onChanged: (v) => setState(() => _cycle = v),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _dayCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '触发日 (1-31)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            MorphSelectField<String>(
              label: '关联资金池',
              selectedValue: _poolId ?? '',
              options: <MorphOptionItem<String>>[
                const MorphOptionItem<String>(
                  value: '',
                  label: '暂不绑定预算池',
                ),
                ...widget.budgetPools.map(
                  (p) => MorphOptionItem<String>(
                    value: p['id'] as String,
                    label: p['name'] as String,
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _poolId = v.isEmpty ? null : v),
            ),
          ],
        ),
      errorMessage: _error,
      actions: <MorphDialogAction>[
        MorphDialogAction(
          label: '取消',
          onPressed: () => Navigator.of(context).pop(),
        ),
        MorphDialogAction(
          label: '保存规则',
          isDefault: true,
          onPressed: () {
            final title = _titleCtrl.text.trim();
            if (title.isEmpty) {
              setState(() => _error = '请输入规则名称');
              return;
            }
            if ((double.tryParse(_amtCtrl.text.trim()) ?? 0) <= 0) {
              setState(() => _error = '请输入大于 0 的有效金额');
              return;
            }
            Navigator.of(context).pop(
              AddRuleResult(
                title: title,
                cronCycle: _cycle,
                triggerDay: (int.tryParse(_dayCtrl.text.trim()) ?? 1)
                    .clamp(1, 31),
                currency: _currency,
                amount: _amtCtrl.text.trim(),
                budgetPoolId: _poolId,
              ),
            );
          },
        ),
      ],
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphAlertDialog,
        MorphDialogAction,
        MorphListTile,
        showMorphDatePicker;

import '../ledger_engine.dart' show getLocalTodayDateStr, normalizeStrictIsoDate;

Future<String?> _pickDate(
  BuildContext context,
  String current, {
  String title = '选择日期',
}) async {
  final normalized = normalizeStrictIsoDate(current, throwOnInvalid: false);
  final parsed = normalized != null
      ? (DateTime.tryParse('${normalized}T00:00:00') ?? DateTime.now())
      : DateTime.now();
  final picked = await showMorphDatePicker(
    context: context,
    initialDate: parsed,
    firstDate: DateTime(2020),
    lastDate: DateTime(2035),
    title: title,
    confirmLabel: '确定',
    cancelLabel: '取消',
    yearLabelBuilder: (y) => '$y年',
    monthLabelBuilder: (m) => '$m月',
    dayLabelBuilder: (d) => '$d日',
  );
  return picked != null ? getLocalTodayDateStr(picked) : null;
}

class EditTransactionDialog extends StatefulWidget {
  const EditTransactionDialog({
    super.key,
    required this.initialNote,
    required this.initialGross,
    required this.initialDiscount,
    required this.initialDate,
  });

  final String initialNote;
  final String initialGross;
  final String initialDiscount;
  final String initialDate;

  @override
  State<EditTransactionDialog> createState() => _EditTransactionDialogState();
}

class _EditTransactionDialogState extends State<EditTransactionDialog> {
  late final TextEditingController _noteCtrl;
  late final TextEditingController _grossCtrl;
  late final TextEditingController _discCtrl;
  late final TextEditingController _dateCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _noteCtrl = TextEditingController(text: widget.initialNote);
    _grossCtrl = TextEditingController(text: widget.initialGross);
    _discCtrl = TextEditingController(text: widget.initialDiscount);
    final normDate = normalizeStrictIsoDate(
      widget.initialDate,
      throwOnInvalid: false,
    );
    _dateCtrl = TextEditingController(text: normDate ?? getLocalTodayDateStr());
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    _grossCtrl.dispose();
    _discCtrl.dispose();
    _dateCtrl.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    final picked = await _pickDate(context, _dateCtrl.text, title: '选择交易日期');
    if (picked != null && mounted) {
      setState(() {
        _dateCtrl.text = picked;
        _error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MorphAlertDialog(
      title: '编辑账单明细',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: '商户 / 备注',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey<String>('edit_tx_date_field'),
            controller: _dateCtrl,
            readOnly: true,
            enableInteractiveSelection: false,
            onTap: _selectDate,
            decoration: InputDecoration(
              labelText: '交易日期',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: '选择日期',
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                onPressed: _selectDate,
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _grossCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '订单原价 (CNY)',
              prefixText: '¥ ',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _discCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '优惠 / 折扣 (CNY)',
              prefixText: '-¥ ',
              border: OutlineInputBorder(),
            ),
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
          label: '保存重算',
          isDefault: true,
          onPressed: () {
            final g = double.tryParse(_grossCtrl.text.trim()) ?? 0;
            if (g <= 0) {
              setState(() => _error = '请输入大于 0 的有效金额');
              return;
            }
            Navigator.of(context).pop(<String, String>{
              'tx_date': _dateCtrl.text.trim(),
              'merchant_or_note': _noteCtrl.text.trim(),
              'total_gross': _grossCtrl.text.trim(),
              'discount': _discCtrl.text.trim().isEmpty
                  ? '0.00'
                  : _discCtrl.text.trim(),
            });
          },
        ),
      ],
    );
  }
}

class ProjectDialogResult {
  const ProjectDialogResult({
    required this.name,
    required this.targetBudget,
    required this.startDate,
    required this.endDate,
    required this.isActive,
  });

  final String name;
  final String targetBudget;
  final String startDate;
  final String endDate;
  final bool isActive;
}

class ProjectEditorDialog extends StatefulWidget {
  const ProjectEditorDialog({
    super.key,
    required this.isEdit,
    required this.initialName,
    required this.initialBudget,
    required this.initialStartDate,
    required this.initialEndDate,
    required this.initialActive,
  });

  final bool isEdit;
  final String initialName;
  final String initialBudget;
  final String initialStartDate;
  final String initialEndDate;
  final bool initialActive;

  @override
  State<ProjectEditorDialog> createState() => _ProjectEditorDialogState();
}

class _ProjectEditorDialogState extends State<ProjectEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _budgetCtrl;
  late final TextEditingController _startCtrl;
  late final TextEditingController _endCtrl;
  late bool _isActive;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _budgetCtrl = TextEditingController(text: widget.initialBudget);
    _startCtrl = TextEditingController(
      text: normalizeStrictIsoDate(
            widget.initialStartDate,
            throwOnInvalid: false,
          ) ??
          '',
    );
    _endCtrl = TextEditingController(
      text: normalizeStrictIsoDate(
            widget.initialEndDate,
            throwOnInvalid: false,
          ) ??
          '',
    );
    _isActive = widget.initialActive;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _budgetCtrl.dispose();
    _startCtrl.dispose();
    _endCtrl.dispose();
    super.dispose();
  }

  Future<void> _selectStartDate() async {
    final picked =
        await _pickDate(context, _startCtrl.text, title: '选择开始日期');
    if (picked != null && mounted) {
      setState(() {
        _startCtrl.text = picked;
        _error = null;
      });
    }
  }

  Future<void> _selectEndDate() async {
    final picked = await _pickDate(context, _endCtrl.text, title: '选择截止日期');
    if (picked != null && mounted) {
      setState(() {
        _endCtrl.text = picked;
        _error = null;
      });
    }
  }

  Widget _buildReadOnlyDateField({
    required Key fieldKey,
    required TextEditingController controller,
    required String label,
    required VoidCallback onPick,
    required VoidCallback onClear,
  }) {
    final hasValue = controller.text.trim().isNotEmpty;
    return TextField(
      key: fieldKey,
      controller: controller,
      readOnly: true,
      enableInteractiveSelection: false,
      onTap: onPick,
      decoration: InputDecoration(
        labelText: label,
        hintText: '点击选择',
        border: const OutlineInputBorder(),
        isDense: true,
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (hasValue)
              IconButton(
                tooltip: '清除日期',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.close, size: 15),
                onPressed: onClear,
              ),
            IconButton(
              tooltip: '选择$label',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              onPressed: onPick,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MorphAlertDialog(
      title: widget.isEdit ? '编辑专项立项' : '新增跨期独立专项预算',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: '专项名称（如 寒假回家车票）',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _budgetCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '总预算目标 (CNY，留空为无限场景)',
              prefixText: '¥ ',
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
                child: _buildReadOnlyDateField(
                  fieldKey: const ValueKey<String>('project_start_date_field'),
                  controller: _startCtrl,
                  label: '开始日期',
                  onPick: _selectStartDate,
                  onClear: () => setState(() => _startCtrl.clear()),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildReadOnlyDateField(
                  fieldKey: const ValueKey<String>('project_end_date_field'),
                  controller: _endCtrl,
                  label: '截止日期',
                  onPick: _selectEndDate,
                  onClear: () => setState(() => _endCtrl.clear()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          MorphListTile.switchTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: '进行中 (勾选后在记账标签栏显示)',
            value: _isActive,
            onChanged: (v) => setState(() => _isActive = v),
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
          label: '保存',
          isDefault: true,
          onPressed: () {
            final cleanName = _nameCtrl.text.trim();
            if (cleanName.isEmpty) {
              setState(() => _error = '请输入专项名称');
              return;
            }
            final rawBudget = _budgetCtrl.text.trim();
            if (rawBudget.isNotEmpty) {
              final val = double.tryParse(rawBudget);
              if (val == null || val < 0) {
                setState(() => _error = '预算目标必须为有效非负数字');
                return;
              }
            }
            final s = _startCtrl.text.trim();
            final e = _endCtrl.text.trim();
            if (s.isNotEmpty && e.isNotEmpty && s.compareTo(e) > 0) {
              setState(() => _error = '开始日期不能晚于截止日期');
              return;
            }
            Navigator.of(context).pop(
              ProjectDialogResult(
                name: cleanName,
                targetBudget: rawBudget,
                startDate: s,
                endDate: e,
                isActive: _isActive,
              ),
            );
          },
        ),
      ],
    );
  }
}

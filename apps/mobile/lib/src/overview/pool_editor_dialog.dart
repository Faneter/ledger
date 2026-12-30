import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphAlertDialog,
        MorphDialogAction,
        MorphOptionItem,
        MorphSelectField;

class PoolDialogResult {
  const PoolDialogResult({
    required this.name,
    required this.baseAllocation,
    required this.rolloverStrategy,
    required this.description,
    this.keywords = '',
  });

  final String name;
  final String baseAllocation;
  final String rolloverStrategy;
  final String description;
  final String keywords;
}

class PoolEditorDialog extends StatefulWidget {
  const PoolEditorDialog({
    super.key,
    required this.isEdit,
    required this.selectedMonth,
    required this.initialName,
    required this.initialAlloc,
    required this.initialRollover,
    required this.initialDescription,
    this.initialKeywords = '',
  });

  final bool isEdit;
  final String selectedMonth;
  final String initialName;
  final String initialAlloc;
  final String initialRollover;
  final String initialDescription;
  final String initialKeywords;

  @override
  State<PoolEditorDialog> createState() => _PoolEditorDialogState();
}

class _PoolEditorDialogState extends State<PoolEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _allocCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _keywordsCtrl;
  late String _rollover;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _allocCtrl = TextEditingController(text: widget.initialAlloc);
    _descCtrl = TextEditingController(text: widget.initialDescription);
    _keywordsCtrl = TextEditingController(text: widget.initialKeywords);
    _rollover = widget.initialRollover;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _allocCtrl.dispose();
    _descCtrl.dispose();
    _keywordsCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MorphAlertDialog(
      title: widget.isEdit ? '调配预算池额度' : '新增月度预算池',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: '资金池名称',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _allocCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '${widget.selectedMonth} 基准预算 (CNY)',
              prefixText: '¥ ',
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 10),
          MorphSelectField<String>(
            label: '跨月结余策略',
            selectedValue: _rollover,
            options: const <MorphOptionItem<String>>[
              MorphOptionItem<String>(
                value: 'ACCUMULATE',
                label: '结余滚存下月',
              ),
              MorphOptionItem<String>(
                value: 'RESET',
                label: '月末清零',
              ),
            ],
            onChanged: (v) => setState(() => _rollover = v),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _descCtrl,
            decoration: const InputDecoration(
              labelText: '用途说明 (选填)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _keywordsCtrl,
            minLines: 1,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: '自动归池关键词 (选填)',
              hintText: '用逗号分隔，如：咖啡,外卖,奶茶（留空可清空）',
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
          label: '保存',
          isDefault: true,
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) {
              setState(() => _error = '请输入资金池名称');
              return;
            }
            final rawAlloc = _allocCtrl.text.trim().isEmpty
                ? '0.00'
                : _allocCtrl.text.trim();
            final parsed = double.tryParse(rawAlloc);
            if (parsed == null || parsed < 0) {
              setState(() => _error = '请输入有效的非负数字额度');
              return;
            }
            Navigator.of(context).pop(
              PoolDialogResult(
                name: name,
                baseAllocation: rawAlloc,
                rolloverStrategy: _rollover,
                description: _descCtrl.text.trim(),
                keywords: _keywordsCtrl.text.trim(),
              ),
            );
          },
        ),
      ],
    );
  }
}

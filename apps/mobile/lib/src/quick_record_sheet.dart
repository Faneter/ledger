import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphDialogErrorBanner,
        MorphPill,
        MorphPillSize,
        MorphPillTone,
        MorphSheetScaffold,
        showMorphBottomSheet,
        showMorphDatePicker;

import 'ledger_engine.dart';
import 'quick_record/visual_record_form.dart';
import 'ui_helpers.dart';

/// Opens the single-item visual transaction entry bottom sheet.
/// Returns the created transaction map when submitted, or `null` if dismissed.
Future<Map<String, dynamic>?> showQuickRecordModal(
  BuildContext context,
  FlutterLedgerEngine engine,
) {
  return showMorphBottomSheet<Map<String, dynamic>>(
    context: context,
    maxHeightFactor: 0.88,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => QuickRecordSheet(engine: engine),
  );
}

class QuickRecordSheet extends StatefulWidget {
  const QuickRecordSheet({
    super.key,
    required this.engine,
  });

  final FlutterLedgerEngine engine;

  @override
  State<QuickRecordSheet> createState() => _QuickRecordSheetState();
}

class _QuickRecordSheetState extends State<QuickRecordSheet> {
  late String _txDate;
  String? _errorMsg;

  // Visual mode state
  String _txType = 'EXPENSE';
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _discountCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  final TextEditingController _holdCnyCtrl = TextEditingController();
  late final TextEditingController _fxHoldPctCtrl;
  late final TextEditingController _fxCashbackPctCtrl;
  String _currency = 'CNY';
  String _targetType = 'NONE';
  String _targetId = '';

  @override
  void initState() {
    super.initState();
    _txDate = getLocalTodayDateStr();
    _fxHoldPctCtrl = TextEditingController(
      text: decimalRateToPercentText(
        widget.engine.settings['fx_default_hold_ratio'] ?? '1.020',
        decimals: 1,
      ),
    );
    _fxCashbackPctCtrl = TextEditingController(
      text: decimalRateToPercentText(
        widget.engine.settings['fx_default_cashback_rate'] ?? '0.0100',
      ),
    );
    if (widget.engine.budgetPools.isNotEmpty) {
      final daily = widget.engine.budgetPools
          .where((p) => p['id'] == 'POOL_DAILY')
          .toList();
      _targetType = 'POOL';
      _targetId = (daily.isNotEmpty
          ? daily.first['id']
          : widget.engine.budgetPools.first['id']) as String;
    } else {
      final activeTags = widget.engine.projectTags
          .where((t) => t['is_active'] != false)
          .toList();
      if (activeTags.isNotEmpty) {
        _targetType = 'PROJECT';
        _targetId = activeTags.first['id'] as String;
      }
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _discountCtrl.dispose();
    _noteCtrl.dispose();
    _holdCnyCtrl.dispose();
    _fxHoldPctCtrl.dispose();
    _fxCashbackPctCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final parsed = DateTime.tryParse('${_txDate}T00:00:00') ?? DateTime.now();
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
      setState(() {
        _txDate = getLocalTodayDateStr(picked);
      });
    }
  }

  void _submitVisual() {
    final amtNum = double.tryParse(_amountCtrl.text.trim());
    if (amtNum == null || amtNum <= 0) {
      setState(() => _errorMsg = '请输入大于 0 的有效金额');
      return;
    }
    try {
      final note = _noteCtrl.text.trim().isNotEmpty
          ? _noteCtrl.text.trim()
          : (_txType == 'INCOME'
              ? '日常收入'
              : _targetType == 'PROJECT'
                  ? (projectTagNameById(widget.engine, _targetId) ?? '专项支出')
                  : _targetType == 'POOL'
                      ? poolNameById(widget.engine, _targetId)
                      : '日常支出');

      String? poolId;
      String? tagId;
      if (_targetType == 'PROJECT' && _targetId.isNotEmpty) {
        tagId = _targetId;
        poolId = widget.engine.budgetPools.any((p) => p['id'] == 'POOL_FLEX')
            ? 'POOL_FLEX'
            : null;
      } else if (_targetType == 'POOL' && _targetId.isNotEmpty) {
        poolId = _targetId;
      }

      final holdRatioPct = double.tryParse(_fxHoldPctCtrl.text.trim()) ?? 102.0;
      final cashbackPct =
          double.tryParse(_fxCashbackPctCtrl.text.trim()) ?? 1.0;

      final tx = widget.engine.recordManualTransaction(
        txType: _txType,
        txDate: _txDate,
        amount: _amountCtrl.text.trim(),
        discount: _txType == 'EXPENSE' && _discountCtrl.text.trim().isNotEmpty
            ? _discountCtrl.text.trim()
            : '0.00',
        budgetPoolId: poolId,
        projectTagId: tagId,
        merchantOrNote: note,
        currency: _txType == 'EXPENSE' ? _currency : 'CNY',
        holdAmountCny: _holdCnyCtrl.text.trim().isNotEmpty
            ? _holdCnyCtrl.text.trim()
            : null,
        fxHoldRatio: (holdRatioPct / 100).toStringAsFixed(3),
        fxCashbackRate: (cashbackPct / 100).toStringAsFixed(4),
      );
      Navigator.of(context).pop(tx);
    } catch (e) {
      setState(() => _errorMsg = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return MorphSheetScaffold(
      title: '记一笔',
      showCloseButton: false,
      trailing: MorphPill(
        icon: Icons.calendar_today_outlined,
        label: _txDate.substring(5),
        size: MorphPillSize.compact,
        tone: MorphPillTone.neutral,
        tabularFigures: true,
        tooltip: '选择账单日期',
        onTap: _pickDate,
      ),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      body: VisualRecordForm(
        engine: widget.engine,
        txType: _txType,
        currency: _currency,
        targetType: _targetType,
        targetId: _targetId,
        amountCtrl: _amountCtrl,
        discountCtrl: _discountCtrl,
        holdCnyCtrl: _holdCnyCtrl,
        fxHoldPctCtrl: _fxHoldPctCtrl,
        fxCashbackPctCtrl: _fxCashbackPctCtrl,
        noteCtrl: _noteCtrl,
        onTxTypeChanged: (next) {
          setState(() {
            _txType = next;
            _errorMsg = null;
          });
        },
        onCurrencyChanged: (next) => setState(() => _currency = next),
        onTargetChanged: (type, id) {
          setState(() {
            _targetType = type;
            _targetId = id;
          });
        },
        onSubmit: _submitVisual,
      ),
      footer: _errorMsg != null
          ? Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: MorphDialogErrorBanner(
                message: _errorMsg,
                topSpacing: 0,
              ),
            )
          : null,
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphComposerTray,
        MorphDialogErrorBanner,
        MorphFloatingComposer,
        MorphGlassEffect,
        MorphPill,
        MorphPillSize,
        MorphPillTone;

import '../ledger_engine.dart';
import '../ui_helpers.dart';
import '../widgets/common_ui.dart';
import 'dsl_accessory_bar.dart';
import 'dsl_preview_card.dart';

/// State holder for the persistent bottom formula composer & upward tray.
///
/// Decouples editing-session expansion ([isExpanded]) from raw [FocusNode]
/// focus so secondary pickers (date picker, pool/project sheet) keep the tray
/// open when returning.
class FormulaComposerController extends ChangeNotifier {
  static const Object tapRegionGroupId = 'ledger_formula_composer_group';

  final TextEditingController textController = TextEditingController();
  final FocusNode focusNode = FocusNode(debugLabel: 'LedgerFormulaComposer');

  String _txDate = getLocalTodayDateStr();
  bool _isExpanded = false;
  bool _showTagBar = false;
  int? _primaryItemOverrideIndex;
  final Map<int, Map<String, String?>> _itemTargetOverrides =
      <int, Map<String, String?>>{};
  String? _errorMsg;
  String? _cachedPreviewKey;
  Map<String, dynamic>? _cachedPreviewResult;

  String get txDate => _txDate;
  bool get isExpanded => _isExpanded;
  bool get showTagBar => _showTagBar;
  String? get errorMsg => _errorMsg;
  bool get hasDraft => textController.text.isNotEmpty;
  bool get isCustomDate => _txDate != getLocalTodayDateStr();

  void openComposer() {
    if (_isExpanded) return;
    _isExpanded = true;
    notifyListeners();
  }

  /// Exits the editing session and collapses the tray while preserving draft
  /// text, custom date, and per-item overrides.
  void dismissComposer() {
    focusNode.unfocus();
    if (!_isExpanded && !_showTagBar) return;
    _isExpanded = false;
    _showTagBar = false;
    notifyListeners();
  }

  void clearDraft() {
    textController.clear();
    _primaryItemOverrideIndex = null;
    _itemTargetOverrides.clear();
    _errorMsg = null;
    notifyListeners();
  }

  void onTextChanged(String _) {
    _errorMsg = null;
    notifyListeners();
  }

  void insertToken(String token) {
    final text = textController.text;
    final sel = textController.selection;
    final int start;
    final int end;
    if (sel.isValid && sel.start >= 0 && sel.end <= text.length) {
      start = sel.start;
      end = sel.end;
    } else {
      start = text.length;
      end = text.length;
    }
    final nextText = text.replaceRange(start, end, token);
    textController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    focusNode.requestFocus();
    _isExpanded = true;
    _errorMsg = null;
    notifyListeners();
  }

  void toggleTagBar() {
    _showTagBar = !_showTagBar;
    notifyListeners();
  }

  void setPrimaryItemOverride(int nextIndex) {
    _primaryItemOverrideIndex = nextIndex;
    notifyListeners();
  }

  void setItemTargetOverride(int index, Map<String, String?> picked) {
    _itemTargetOverrides[index] = picked;
    notifyListeners();
  }

  void setTxDate(String ymd) {
    _txDate = ymd;
    notifyListeners();
  }

  String _buildPreviewCacheKey(FlutterLedgerEngine engine, String raw) {
    final sortedKeys = _itemTargetOverrides.keys.toList()..sort();
    final overrideSig = sortedKeys
        .map((k) {
          final m = _itemTargetOverrides[k]!;
          return '$k:${m['budget_pool_id'] ?? ''}:${m['project_tag_id'] ?? ''}';
        })
        .join(',');
    return '${engine.stateVersion}|$raw|$_primaryItemOverrideIndex|$overrideSig';
  }

  Map<String, dynamic>? compilePreview(FlutterLedgerEngine engine) {
    final raw = textController.text.trim();
    if (raw.isEmpty) {
      _cachedPreviewKey = null;
      _cachedPreviewResult = null;
      return null;
    }
    final cacheKey = _buildPreviewCacheKey(engine, raw);
    if (_cachedPreviewKey == cacheKey) {
      return _cachedPreviewResult;
    }
    try {
      final result = engine.previewDsl(
        raw,
        primaryItemOverrideIndex: _primaryItemOverrideIndex,
        itemTargetOverrides:
            _itemTargetOverrides.isEmpty ? null : _itemTargetOverrides,
      );
      _cachedPreviewKey = cacheKey;
      _cachedPreviewResult = result;
      return result;
    } catch (_) {
      _cachedPreviewKey = cacheKey;
      _cachedPreviewResult = null;
      return null;
    }
  }

  /// Attempts to commit the current formula to [engine].
  /// Returns the created transaction map on success, or `null` on error while
  /// keeping the tray open and keyboard focused.
  Map<String, dynamic>? submit(FlutterLedgerEngine engine) {
    final raw = textController.text.trim();
    if (raw.isEmpty) {
      _errorMsg = '请输入记账算式，例如：牛奶 28 + 晾衣架 12 + 排针 15 = 50';
      _isExpanded = true;
      focusNode.requestFocus();
      notifyListeners();
      return null;
    }
    try {
      final tx = engine.recordFromDsl(
        raw,
        txDate: _txDate,
        primaryItemOverrideIndex: _primaryItemOverrideIndex,
        itemTargetOverrides:
            _itemTargetOverrides.isEmpty ? null : _itemTargetOverrides,
      );
      textController.clear();
      _primaryItemOverrideIndex = null;
      _itemTargetOverrides.clear();
      _errorMsg = null;
      _showTagBar = false;
      _txDate = getLocalTodayDateStr();
      _isExpanded = false;
      focusNode.unfocus();
      notifyListeners();
      return tx;
    } catch (e) {
      _errorMsg = e.toString();
      _isExpanded = true;
      focusNode.requestFocus();
      notifyListeners();
      return null;
    }
  }

  @override
  void dispose() {
    textController.dispose();
    focusNode.dispose();
    super.dispose();
  }
}

/// Persistent floating capsule formula input bar docked above the bottom nav.
class FormulaComposerBar extends StatelessWidget {
  const FormulaComposerBar({
    super.key,
    required this.composer,
    required this.onSubmit,
  });

  final FormulaComposerController composer;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final Widget? leading = !composer.isExpanded && composer.isCustomDate
        ? MorphPill(
            size: MorphPillSize.compact,
            tone: MorphPillTone.primary,
            label: composer.txDate.substring(5),
            tabularFigures: true,
          )
        : null;

    return MorphFloatingComposer(
      controller: composer.textController,
      focusNode: composer.focusNode,
      tapRegionGroupId: FormulaComposerController.tapRegionGroupId,
      glassEffect:
          (composer.isExpanded || composer.hasDraft) ? MorphGlassEffect.blur : null,
      hintText: '快速记一笔',
      semanticLabel: '极速算式记账输入框',
      leading: leading,
      trailing: composer.hasDraft
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  tooltip: '清空',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: cs.onSurfaceVariant,
                  ),
                  onPressed: composer.clearDraft,
                ),
                IconButton(
                  tooltip: '立即入账',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  icon: Icon(
                    Icons.arrow_upward_rounded,
                    size: 18,
                    color: cs.primary,
                  ),
                  onPressed: onSubmit,
                ),
              ],
            )
          : null,
      onTap: composer.openComposer,
      onChanged: composer.onTextChanged,
      onSubmitted: (_) => onSubmit(),
    );
  }
}

/// Upward-growing floating tray shown above [FormulaComposerBar] while editing.
class FormulaComposerTray extends StatelessWidget {
  const FormulaComposerTray({
    super.key,
    required this.engine,
    required this.composer,
    required this.onPickDate,
    required this.onPickItemTarget,
  });

  final FlutterLedgerEngine engine;
  final FormulaComposerController composer;
  final VoidCallback onPickDate;
  final Future<void> Function(int index, Map<String, dynamic> item)
      onPickItemTarget;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final preview = composer.compilePreview(engine);
    final parsed = preview?['parsed'] as Map<String, dynamic>?;
    final parsedItems = parsed?['items'] as List<dynamic>? ?? const <dynamic>[];
    final hasItems = parsed != null && parsedItems.isNotEmpty;
    final hasPreview = preview?['is_fx_detected'] == true || hasItems;
    final hasError = composer.errorMsg != null;
    final hasDiscount =
        (parsed?['payment_discount'] as String? ?? '0.00') != '0.00';
    final isMultiItem = parsedItems.length > 1;
    final rawText = composer.textController.text;
    final isFxContext = preview?['is_fx_detected'] == true ||
        rawText.contains('\$') ||
        RegExp(
          r'\b(USD|JPY|EUR|GBP|HKD|CAD|AUD|SGD|KRW)\b',
          caseSensitive: false,
        ).hasMatch(rawText);

    final headerRow = Row(
      children: <Widget>[
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              MorphPill(
                size: MorphPillSize.regular,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
                tone: composer.isCustomDate
                    ? MorphPillTone.primary
                    : MorphPillTone.neutral,
                icon: Icons.calendar_today_outlined,
                label: composer.isCustomDate
                    ? composer.txDate.substring(5)
                    : '今天',
                tabularFigures: true,
                tooltip: '选择账单日期',
                onTap: onPickDate,
              ),
              if (hasItems && (isMultiItem || hasDiscount))
                LedgerBadge(
                  label: formatAllocationMode(
                    parsed['allocation_mode'] as String?,
                  ),
                  backgroundColor: cs.secondaryContainer,
                  foregroundColor: cs.onSecondaryContainer,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                ),
            ],
          ),
        ),
        if (hasItems) ...<Widget>[
          const SizedBox(width: 8),
          Text(
            '实付 ¥${parsed['total_net']}',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: cs.primary,
                ),
          ),
        ],
      ],
    );

    return MorphComposerTray(
      tapRegionGroupId: FormulaComposerController.tapRegionGroupId,
      maxHeightFactor: 0.55,
      useGlass: true,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      footerPadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      footer: DslAccessoryBar(
        engine: engine,
        showTagBar: composer.showTagBar,
        showFxFreeze: isFxContext,
        onToggleTagBar: composer.toggleTagBar,
        onInsertToken: composer.insertToken,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          headerRow,
          if (hasError || hasPreview) const SizedBox(height: 8),
          if (hasError)
            MorphDialogErrorBanner(
              message: composer.errorMsg,
              topSpacing: 0,
            ),
          if (hasError && hasPreview) const SizedBox(height: 8),
          if (hasPreview)
            DslSplitPreviewSection(
              engine: engine,
              preview: preview,
              onTogglePrimaryItem: composer.setPrimaryItemOverride,
              onPickItemTarget: onPickItemTarget,
            ),
        ],
      ),
    );
  }
}

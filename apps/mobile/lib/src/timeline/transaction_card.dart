import 'package:material_ui/material_ui.dart';

import '../ledger_engine.dart';
import '../ui_helpers.dart';
import '../widgets/common_ui.dart';

const List<FontFeature> _tabularFigures = <FontFeature>[
  FontFeature.tabularFigures(),
];

/// Expandable timeline transaction card with swipe-to-delete and child split-item rebinding.
class TransactionCard extends StatelessWidget {
  const TransactionCard({
    super.key,
    required this.engine,
    required this.tx,
    required this.isExpanded,
    required this.onToggleExpand,
    required this.onDelete,
    required this.onEdit,
    required this.onSettleFx,
    required this.onRebindItem,
    this.highlightKeyword = '',
  });

  final FlutterLedgerEngine engine;
  final Map<String, dynamic> tx;
  final bool isExpanded;
  final VoidCallback onToggleExpand;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback onSettleFx;
  final Future<void> Function(int index, Map<String, dynamic> item) onRebindItem;
  final String highlightKeyword;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final h = tx['header'] as Map<String, dynamic>;
    final txId = h['id'] as String;
    final items = (tx['items'] as List<dynamic>).cast<Map<String, dynamic>>();
    final isPendingFx = h['settlement_status'] == 'PENDING_HOLD';
    final isIncome = h['tx_type'] == 'INCOME';
    final totalDiscountCents = headerTotalDiscountCents(h);
    final hasDiscount = !isIncome && totalDiscountCents > 0;
    final kw = highlightKeyword.trim();
    final hasHighlight = kw.isNotEmpty;
    final kwLower = kw.toLowerCase();
    final noteText = (h['merchant_or_note'] as String?) ?? '';
    final rawText = (h['raw_input_text'] as String?) ?? '';
    final matchBg = isDark
        ? Colors.amber.shade700.withValues(alpha: 0.5)
        : const Color(0xFFFDE68A);
    final matchFg = isDark ? Colors.amber.shade100 : const Color(0xFF78350F);
    final noteMatched = hasHighlight && noteText.toLowerCase().contains(kwLower);
    final anyMultiItemMatched = hasHighlight &&
        items.length > 1 &&
        items.any(
          (it) =>
              ((it['item_name'] as String?) ?? '').toLowerCase().contains(kwLower),
        );
    final fallbackMatchedItem =
        (hasHighlight && !isExpanded && !noteMatched && !anyMultiItemMatched)
            ? items.cast<Map<String, dynamic>?>().firstWhere(
                  (it) => ((it?['item_name'] as String?) ?? '')
                      .toLowerCase()
                      .contains(kwLower),
                  orElse: () => null,
                )
            : null;
    final showRawFallback = hasHighlight &&
        !isExpanded &&
        !noteMatched &&
        !anyMultiItemMatched &&
        rawText.isNotEmpty &&
        rawText.toLowerCase().contains(kwLower);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Dismissible(
        key: ValueKey<String>('tx_dismiss_$txId'),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(Icons.delete_outline, color: cs.onErrorContainer),
        ),
        onDismissed: (_) => onDelete(),
        child: Card(
          margin: EdgeInsets.zero,
          shape: hasHighlight
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: cs.primary.withValues(alpha: 0.6),
                    width: 1.2,
                  ),
                )
              : null,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onToggleExpand,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  LayoutBuilder(
                    builder: (context, rowConstraints) => Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              _HighlightedText(
                                text: noteText,
                                keyword: kw,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                              if (isPendingFx) ...<Widget>[
                                const SizedBox(height: 3),
                                Text(
                                  '待清算 (冻结 ¥${h['hold_amount_cny']})',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: cs.onSurfaceVariant,
                                        fontFeatures: _tabularFigures,
                                      ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: rowConstraints.maxWidth * 0.68,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: <Widget>[
                                Text(
                                  isIncome
                                      ? '+¥${h['total_net']}'
                                      : '¥${h['total_net']}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                    color:
                                        isIncome ? Colors.green.shade700 : null,
                                    fontFeatures: _tabularFigures,
                                  ),
                                ),
                                if (hasDiscount) ...<Widget>[
                                  const SizedBox(height: 2),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(
                                        '原价 ¥${h['total_gross']}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              fontSize: 11,
                                              color: cs.onSurfaceVariant,
                                              fontFeatures: _tabularFigures,
                                            ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '省 ¥${(totalDiscountCents / 100).toStringAsFixed(2)}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.green.shade700,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: _tabularFigures,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (isPendingFx)
                          IconButton(
                            tooltip: '外币清算',
                            icon: const Icon(Icons.currency_exchange, size: 20),
                            onPressed: onSettleFx,
                          ),
                      ],
                    ),
                  ),

                  // Collapsed allocation pills (parent-child capsule summary)
                  if (items.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        if (items.length > 1)
                          for (final it in items)
                            Builder(
                              builder: (context) {
                                final itemMatched = hasHighlight &&
                                    ((it['item_name'] as String?) ?? '')
                                        .toLowerCase()
                                        .contains(kwLower);
                                return LedgerBadge(
                                  label: '${it['item_name']} ¥${it['item_net']}',
                                  backgroundColor: itemMatched
                                      ? matchBg
                                      : cs.secondaryContainer
                                          .withValues(alpha: 0.7),
                                  foregroundColor: itemMatched
                                      ? matchFg
                                      : cs.onSecondaryContainer,
                                  fontSize: 11,
                                  fontWeight: itemMatched
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  fontFeatures: _tabularFigures,
                                );
                              },
                            )
                        else if (items.length == 1)
                          LedgerBadge(
                            label: items[0]['project_tag_id'] != null
                                ? '🎯 #${projectTagNameById(engine, items[0]['project_tag_id'] as String?)}'
                                : '💰 ${poolNameById(engine, items[0]['budget_pool_id'] as String?)}',
                            backgroundColor: cs.surfaceContainerHighest,
                            foregroundColor: cs.onSurfaceVariant,
                            fontSize: 11,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                          ),
                      ],
                    ),
                  ],

                  // Collapsed fallback snippet when search hits a hidden field
                  if (showRawFallback) ...<Widget>[
                    const SizedBox(height: 6),
                    _HighlightedText(
                      text: '❯_ $rawText',
                      keyword: kw,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ] else if (fallbackMatchedItem != null) ...<Widget>[
                    const SizedBox(height: 6),
                    _HighlightedText(
                      text: '子项：${fallbackMatchedItem['item_name']}',
                      keyword: kw,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],

                  // In-place Expanded Split Details Drawer
                  if (isExpanded) ...<Widget>[
                    const Divider(height: 20),
                    if (h['raw_input_text'] != null &&
                        h['raw_input_text'] != h['merchant_or_note']) ...<Widget>[
                      _HighlightedText(
                        text: '❯_ ${h['raw_input_text']}',
                        keyword: kw,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    for (var i = 0; i < items.length; i++)
                      _buildExpandedChildRow(context, i, items[i], kw),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton.icon(
                          onPressed: onEdit,
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text('编辑主账单'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedChildRow(
    BuildContext context,
    int index,
    Map<String, dynamic> it,
    String keyword,
  ) {
    final cs = Theme.of(context).colorScheme;
    final poolId = it['budget_pool_id'] as String?;
    final tagId = it['project_tag_id'] as String?;
    final tagName = projectTagNameById(engine, tagId);
    final label = tagName != null
        ? '🎯 #$tagName'
        : '💰 ${poolNameById(engine, poolId)}';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _HighlightedText(
                  text:
                      '${it['item_name']}${it['is_primary_item'] == true ? ' (★ 主商品)' : ''}',
                  keyword: keyword,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                Text(
                  '原价 ¥${it['item_gross']} · 分摊省 ¥${it['allocated_discount']} · 净 ¥${it['item_net']}',
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurfaceVariant,
                    fontFeatures: _tabularFigures,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => onRebindItem(index, it),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$label ▾',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: cs.onPrimaryContainer,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.keyword,
    this.style,
    this.maxLines,
    this.overflow,
  });

  final String text;
  final String keyword;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final kw = keyword.trim();
    if (kw.isEmpty) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
      );
    }
    final lowerText = text.toLowerCase();
    final lowerKw = kw.toLowerCase();
    if (!lowerText.contains(lowerKw)) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final matchStyle = TextStyle(
      backgroundColor: isDark
          ? Colors.amber.shade700.withValues(alpha: 0.5)
          : const Color(0xFFFDE68A),
      color: isDark ? Colors.amber.shade100 : const Color(0xFF78350F),
      fontWeight: FontWeight.w800,
    );

    final spans = <TextSpan>[];
    var start = 0;
    while (start < text.length) {
      final idx = lowerText.indexOf(lowerKw, start);
      if (idx < 0) {
        spans.add(TextSpan(text: text.substring(start)));
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: text.substring(start, idx)));
      }
      spans.add(
        TextSpan(
          text: text.substring(idx, idx + kw.length),
          style: matchStyle,
        ),
      );
      start = idx + kw.length;
    }

    return Text.rich(
      TextSpan(children: spans),
      style: style,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}

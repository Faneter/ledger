import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart' show MorphPill, MorphPillSize;

import '../ledger_engine.dart';
import '../ui_helpers.dart';
import '../widgets/common_ui.dart';

/// Displays FX pre-auth warning and live split preview sandbox.
class DslSplitPreviewSection extends StatelessWidget {
  const DslSplitPreviewSection({
    super.key,
    required this.engine,
    required this.preview,
    required this.onTogglePrimaryItem,
    required this.onPickItemTarget,
  });

  final FlutterLedgerEngine engine;
  final Map<String, dynamic>? preview;
  final ValueChanged<int> onTogglePrimaryItem;
  final Future<void> Function(int index, Map<String, dynamic> item)
      onPickItemTarget;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final parsed = preview?['parsed'] as Map<String, dynamic>?;
    final parsedItems = parsed != null
        ? (parsed['items'] as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
            .toList()
        : <Map<String, dynamic>>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (preview?['is_fx_detected'] == true) ...<Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.orange.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.currency_exchange,
                  size: 16,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.orange.shade300
                      : Colors.orange.shade800,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '已识别外币消费 (${parsed?['original_currency']} ${parsed?['original_amount']})，将按预授权冻结 ¥${parsed?['hold_amount_cny']} 挂起待清算',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.orange.shade200
                          : Colors.orange.shade900,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // Live Split Preview Sandbox
        if (parsed != null && parsedItems.isNotEmpty) ...<Widget>[
          if (preview?['is_fx_detected'] == true) const SizedBox(height: 10),
          Builder(
            builder: (context) {
              final hasDiscount =
                  (parsed['payment_discount'] as String? ?? '0.00') != '0.00';
              final isMultiItem = parsedItems.length > 1;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              '实时拆单沙盒',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: cs.primary,
                                  ),
                            ),
                            if (isMultiItem || hasDiscount)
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
                      const SizedBox(width: 8),
                      Text(
                        '实付 ¥${parsed['total_net']}',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: cs.primary,
                            ),
                      ),
                    ],
                  ),
                  if (hasDiscount || isMultiItem) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      hasDiscount
                          ? '原价 ¥${parsed['total_gross']} · 优惠 -¥${parsed['payment_discount']}${isMultiItem ? ' · 点商品名设主商品' : ''}'
                          : '点击商品名设 * 主商品，点击池子改绑',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant, fontSize: 11),
                    ),
                  ],
                  const SizedBox(height: 10),
                  for (var i = 0; i < parsedItems.length; i++)
                    _DslPreviewItemTile(
                      engine: engine,
                      index: i,
                      item: parsedItems[i],
                      isLast: i == parsedItems.length - 1,
                      showPrimaryBadge: isMultiItem,
                      showGrossSubtitle: hasDiscount ||
                          (parsedItems[i]['allocated_discount'] as String? ??
                                  '0.00') !=
                              '0.00',
                      onTogglePrimary: () {
                        final isPrimary =
                            parsedItems[i]['is_primary_item'] == true;
                        onTogglePrimaryItem(isPrimary ? -1 : i);
                      },
                      onPickTarget: () => onPickItemTarget(i, parsedItems[i]),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class _DslPreviewItemTile extends StatelessWidget {
  const _DslPreviewItemTile({
    required this.engine,
    required this.index,
    required this.item,
    required this.isLast,
    required this.showPrimaryBadge,
    required this.showGrossSubtitle,
    required this.onTogglePrimary,
    required this.onPickTarget,
  });

  final FlutterLedgerEngine engine;
  final int index;
  final Map<String, dynamic> item;
  final bool isLast;
  final bool showPrimaryBadge;
  final bool showGrossSubtitle;
  final VoidCallback onTogglePrimary;
  final VoidCallback onPickTarget;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isPrimary = showPrimaryBadge && item['is_primary_item'] == true;
    final poolId = item['budget_pool_id'] as String?;
    final projectTagId = item['project_tag_id'] as String?;
    final projectTagName = projectTagNameById(engine, projectTagId);
    final poolLabel = projectTagName != null
        ? '🎯 #$projectTagName'
        : '💰 ${poolNameById(engine, poolId)}';
    final allocDiscount = item['allocated_discount'] as String? ?? '0.00';

    final containerDecoration = BoxDecoration(
      color: isPrimary
          ? cs.primaryContainer.withValues(alpha: 0.38)
          : cs.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        width: 0.6,
        color: isPrimary
            ? cs.primary.withValues(alpha: 0.65)
            : cs.outlineVariant.withValues(alpha: 0.55),
      ),
    );

    if (!showPrimaryBadge && !showGrossSubtitle) {
      return Container(
        margin: EdgeInsets.only(bottom: isLast ? 0 : 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: containerDecoration,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                item['item_name'] as String,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            MorphPill(
              label: '$poolLabel ▾',
              size: MorphPillSize.compact,
              backgroundColor: cs.secondaryContainer.withValues(alpha: 0.7),
              foregroundColor: cs.onSecondaryContainer,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              onTap: onPickTarget,
            ),
            const SizedBox(width: 8),
            Text(
              '¥${item['item_net']}',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: cs.primary,
              ),
            ),
          ],
        ),
      );
    }

    final nameBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Flexible(
              child: Text(
                item['item_name'] as String,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (showPrimaryBadge) ...<Widget>[
              const SizedBox(width: 6),
              LedgerBadge(
                label: isPrimary ? '★ 主商品' : '设为主商品',
                backgroundColor:
                    isPrimary ? cs.primary : cs.surfaceContainerHighest,
                foregroundColor:
                    isPrimary ? cs.onPrimary : cs.onSurfaceVariant,
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 1,
                ),
              ),
            ],
          ],
        ),
        if (showGrossSubtitle) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            '原价 ¥${item['item_gross']}'
            '${allocDiscount != '0.00' ? ' · 省 ¥$allocDiscount' : ''}',
            style: TextStyle(
              fontSize: 11,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );

    return Container(
      margin: EdgeInsets.only(bottom: isLast ? 0 : 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: containerDecoration,
      child: Row(
        children: <Widget>[
          Expanded(
            child: showPrimaryBadge
                ? InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: onTogglePrimary,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: nameBlock,
                    ),
                  )
                : nameBlock,
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                '¥${item['item_net']}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: cs.primary,
                ),
              ),
              const SizedBox(height: 4),
              MorphPill(
                label: '$poolLabel ▾',
                size: MorphPillSize.compact,
                backgroundColor: cs.secondaryContainer.withValues(alpha: 0.7),
                foregroundColor: cs.onSecondaryContainer,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                onTap: onPickTarget,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show MorphPill, MorphPillSize, MorphPillTone;

import '../ledger_engine.dart';
import '../ui_helpers.dart';

/// Compact keyboard accessory toolbar providing bill date selection and quick
/// DSL syntax / `#tag` insertion inside `MorphComposerTray.footer`.
class DslAccessoryBar extends StatelessWidget {
  const DslAccessoryBar({
    super.key,
    required this.engine,
    required this.txDate,
    required this.showTagBar,
    required this.onPickDate,
    required this.onToggleTagBar,
    required this.onInsertToken,
  });

  final FlutterLedgerEngine engine;
  final String txDate;
  final bool showTagBar;
  final VoidCallback onPickDate;
  final VoidCallback onToggleTagBar;
  final ValueChanged<String> onInsertToken;

  @override
  Widget build(BuildContext context) {
    final activeTags =
        engine.projectTags.where((t) => t['is_active'] != false).toList();
    final isCustomDate = txDate != getLocalTodayDateStr();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (showTagBar)
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 0, 6, 8),
              children: <Widget>[
                if (engine.budgetPools.isEmpty && activeTags.isEmpty)
                  Center(
                    child: MorphPill(
                      size: MorphPillSize.regular,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                      tone: MorphPillTone.neutral,
                      label: '暂无预算池或专项标签',
                      onTap: onToggleTagBar,
                    ),
                  ),
                for (final pool in engine.budgetPools)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Center(
                      child: MorphPill(
                        size: MorphPillSize.regular,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                        tone: MorphPillTone.neutral,
                        label: dslTagForPool(pool),
                        onTap: () {
                          onInsertToken(' ${dslTagForPool(pool)} ');
                          onToggleTagBar();
                        },
                      ),
                    ),
                  ),
                for (final tag in activeTags)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Center(
                      child: MorphPill(
                        size: MorphPillSize.regular,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                        tone: MorphPillTone.primary,
                        icon: Icons.flag_outlined,
                        label: '#${tag['name']}',
                        onTap: () {
                          onInsertToken(' #${tag['name']} ');
                          onToggleTagBar();
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 12, right: 6),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Center(
                  child: MorphPill(
                    size: MorphPillSize.regular,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                    tone: isCustomDate
                        ? MorphPillTone.primary
                        : MorphPillTone.neutral,
                    icon: Icons.calendar_today_outlined,
                    label: txDate.substring(5),
                    tabularFigures: true,
                    tooltip: '选择账单日期',
                    onTap: onPickDate,
                  ),
                ),
              ),
              _operatorKey(context, '+', () => onInsertToken('+')),
              _operatorKey(context, '-', () => onInsertToken('-')),
              _operatorKey(context, '*', () => onInsertToken('*')),
              _operatorKey(context, '=', () => onInsertToken('=')),
              _tokenPill(
                '#标签',
                onToggleTagBar,
                highlighted: showTagBar,
              ),
              _tokenPill('\$外币', () => onInsertToken('\$')),
              _tokenPill('冻结', () => onInsertToken('冻结')),
            ],
          ),
        ),
      ],
    );
  }

  Widget _operatorKey(
    BuildContext context,
    String symbol,
    VoidCallback onTap,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Center(
        child: Material(
          color: cs.surfaceContainerHighest.withValues(
            alpha: isDark ? 0.72 : 0.84,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              width: 0.6,
              color: cs.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: 34,
              height: 34,
              child: Center(
                child: Text(
                  symbol,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tokenPill(
    String label,
    VoidCallback onTap, {
    bool highlighted = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Center(
        child: MorphPill(
          size: MorphPillSize.regular,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
          tone: highlighted ? MorphPillTone.primary : MorphPillTone.neutral,
          label: label,
          onTap: onTap,
        ),
      ),
    );
  }
}

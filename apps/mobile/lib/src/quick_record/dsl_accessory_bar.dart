import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show MorphPill, MorphPillSize, MorphPillTone;

import '../ledger_engine.dart';
import '../ui_helpers.dart';

/// Compact keyboard accessory toolbar providing uniform-height DSL operator
/// keys, contextual FX freeze shortcut, and expandable `#tag` insertion inside
/// `MorphComposerTray.footer`.
class DslAccessoryBar extends StatelessWidget {
  const DslAccessoryBar({
    super.key,
    required this.engine,
    required this.showTagBar,
    this.showFxFreeze = false,
    required this.onToggleTagBar,
    required this.onInsertToken,
  });

  final FlutterLedgerEngine engine;
  final bool showTagBar;
  final bool showFxFreeze;
  final VoidCallback onToggleTagBar;
  final ValueChanged<String> onInsertToken;

  static const double _keyHeight = 34.0;
  static const double _keyRadius = 10.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final activeTags =
        engine.projectTags.where((t) => t['is_active'] != false).toList();
    final opGap = showFxFreeze ? 4.0 : 6.0;
    final dividerPad = showFxFreeze ? 6.0 : 8.0;
    final actionHPad = showFxFreeze ? 8.0 : 10.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (showTagBar)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(bottom: 8),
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
          height: _keyHeight,
          child: Row(
            children: <Widget>[
              Expanded(child: _symbolKey(context, '+', () => onInsertToken('+'))),
              SizedBox(width: opGap),
              Expanded(child: _symbolKey(context, '-', () => onInsertToken('-'))),
              SizedBox(width: opGap),
              Expanded(child: _symbolKey(context, '*', () => onInsertToken('*'))),
              SizedBox(width: opGap),
              Expanded(child: _symbolKey(context, '=', () => onInsertToken('='))),
              SizedBox(width: opGap),
              Expanded(
                child: _symbolKey(context, '\$', () => onInsertToken('\$')),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: dividerPad),
                child: SizedBox(
                  width: 0.7,
                  height: 20,
                  child: ColoredBox(
                    color: cs.outlineVariant.withValues(alpha: 0.55),
                  ),
                ),
              ),
              if (showFxFreeze) ...<Widget>[
                _actionKey(
                  context,
                  label: '冻结',
                  horizontalPadding: actionHPad,
                  onTap: () => onInsertToken('冻结'),
                ),
                SizedBox(width: opGap),
              ],
              _actionKey(
                context,
                label: '#标签',
                horizontalPadding: actionHPad,
                highlighted: showTagBar,
                onTap: onToggleTagBar,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _symbolKey(
    BuildContext context,
    String symbol,
    VoidCallback onTap,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: cs.surfaceContainerHighest.withValues(
        alpha: isDark ? 0.72 : 0.84,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_keyRadius),
        side: BorderSide(
          width: 0.6,
          color: cs.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: _keyHeight,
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
    );
  }

  Widget _actionKey(
    BuildContext context, {
    required String label,
    required double horizontalPadding,
    required VoidCallback onTap,
    bool highlighted = false,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: highlighted
          ? cs.primaryContainer
          : cs.surfaceContainerHighest.withValues(alpha: isDark ? 0.72 : 0.84),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_keyRadius),
        side: BorderSide(
          width: 0.6,
          color: highlighted
              ? cs.primary.withValues(alpha: 0.45)
              : cs.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: _keyHeight,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: highlighted ? cs.onPrimaryContainer : cs.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

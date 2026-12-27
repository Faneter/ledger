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
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 0, 6, 6),
              children: <Widget>[
                if (engine.budgetPools.isEmpty && activeTags.isEmpty)
                  Center(
                    child: MorphPill(
                      size: MorphPillSize.compact,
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
                        size: MorphPillSize.compact,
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
                        size: MorphPillSize.compact,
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
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 12, right: 6),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Center(
                  child: MorphPill(
                    size: MorphPillSize.compact,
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
              _tokenPill('+', () => onInsertToken(' + ')),
              _tokenPill('-', () => onInsertToken('-')),
              _tokenPill('*', () => onInsertToken(' *')),
              _tokenPill('=', () => onInsertToken(' = ')),
              _tokenPill('-=', () => onInsertToken(' -= ')),
              _tokenPill('*=', () => onInsertToken(' *= ')),
              _tokenPill('+=', () => onInsertToken(' += ')),
              _tokenPill(
                '#标签',
                onToggleTagBar,
                highlighted: showTagBar,
              ),
              _tokenPill('\$外币', () => onInsertToken(' \$')),
              _tokenPill('冻结', () => onInsertToken(' 冻结')),
            ],
          ),
        ),
      ],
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
          size: MorphPillSize.compact,
          tone: highlighted ? MorphPillTone.primary : MorphPillTone.neutral,
          label: label,
          onTap: onTap,
        ),
      ),
    );
  }
}

import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';

/// Descriptor for a top-level destination inside [FloatingLedgerNavBar].
class FloatingNavDestination {
  const FloatingNavDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// Unified dual-island floating navigation dock:
/// a pill-shaped tab bar on the left and a circular quick-record orb on the right.
///
/// Adapts its material finish and motion between iOS Liquid Glass (`cupertino`)
/// and MD3 Expressive tonal elevation (`material`).
class FloatingLedgerNavBar extends StatefulWidget {
  const FloatingLedgerNavBar({
    super.key,
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    required this.onActionPressed,
    this.actionIcon = Icons.add,
    this.actionTooltip = '记一笔',
  });

  final int selectedIndex;
  final List<FloatingNavDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onActionPressed;
  final IconData actionIcon;
  final String actionTooltip;

  static const double barHeight = 62.0;
  static const double actionButtonSize = 58.0;
  static const double topPadding = 6.0;
  static const double bottomMargin = 12.0;
  static const double horizontalMargin = 14.0;
  static const double islandGap = 10.0;
  static const double dockHeight = barHeight + topPadding + bottomMargin;

  /// Bottom scroll padding required so the final list item clears the floating dock.
  static double listBottomPadding(
    BuildContext context, {
    double extra = 28.0,
  }) {
    return dockHeight + MediaQuery.paddingOf(context).bottom + extra;
  }

  @override
  State<FloatingLedgerNavBar> createState() => _FloatingLedgerNavBarState();
}

class _FloatingLedgerNavBarState extends State<FloatingLedgerNavBar> {
  int? _pressedTabIndex;
  bool _actionPressed = false;

  void _handleDragUpdate(DragUpdateDetails details, double itemWidth) {
    if (itemWidth <= 0 || widget.destinations.isEmpty) return;
    final nextIdx = (details.localPosition.dx / itemWidth)
        .floor()
        .clamp(0, widget.destinations.length - 1);
    if (nextIdx != widget.selectedIndex) {
      widget.onDestinationSelected(nextIdx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isCupertino = isCupertinoUi(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final scaffoldBg = theme.scaffoldBackgroundColor;

    final navPillInner = _buildPillContent(
      cs: cs,
      isDark: isDark,
      isCupertino: isCupertino,
      reduceMotion: reduceMotion,
    );

    final Widget navIsland;
    if (isCupertino) {
      navIsland = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.10),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? <Color>[
                          const Color(0xB82C2C2E),
                          const Color(0xA61C1C1E),
                        ]
                      : <Color>[
                          const Color(0xCCFFFFFF),
                          const Color(0xB3F6F6F9),
                        ],
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.85),
                  width: 0.75,
                ),
              ),
              child: navPillInner,
            ),
          ),
        ),
      );
    } else {
      navIsland = Material(
        shape: StadiumBorder(
          side: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.45),
            width: 0.8,
          ),
        ),
        color: cs.surfaceContainerHigh,
        elevation: 3,
        shadowColor: cs.shadow.withValues(alpha: isDark ? 0.45 : 0.18),
        clipBehavior: Clip.antiAlias,
        child: navPillInner,
      );
    }

    final actionOrb = _buildActionOrb(
      cs: cs,
      isDark: isDark,
      isCupertino: isCupertino,
      reduceMotion: reduceMotion,
    );

    return RepaintBoundary(
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      scaffoldBg.withValues(alpha: 0.0),
                      scaffoldBg.withValues(alpha: isCupertino ? 0.62 : 0.76),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                FloatingLedgerNavBar.horizontalMargin,
                FloatingLedgerNavBar.topPadding,
                FloatingLedgerNavBar.horizontalMargin,
                FloatingLedgerNavBar.bottomMargin,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(
                    child: SizedBox(
                      height: FloatingLedgerNavBar.barHeight,
                      child: navIsland,
                    ),
                  ),
                  const SizedBox(width: FloatingLedgerNavBar.islandGap),
                  actionOrb,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPillContent({
    required ColorScheme cs,
    required bool isDark,
    required bool isCupertino,
    required bool reduceMotion,
  }) {
    final destinations = widget.destinations;
    final clampedIndex =
        widget.selectedIndex.clamp(0, destinations.length - 1);

    return Padding(
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final itemWidth = constraints.maxWidth / destinations.length;

          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragUpdate: (details) =>
                _handleDragUpdate(details, itemWidth),
            child: Stack(
              children: <Widget>[
                AnimatedPositioned(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  left: clampedIndex * itemWidth,
                  top: 0,
                  bottom: 0,
                  width: itemWidth,
                  child: DecoratedBox(
                    decoration: isCupertino
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.16)
                                : Colors.white.withValues(alpha: 0.88),
                            border: Border.all(
                              color: Colors.white
                                  .withValues(alpha: isDark ? 0.14 : 0.92),
                              width: 0.6,
                            ),
                            boxShadow: isDark
                                ? const <BoxShadow>[]
                                : <BoxShadow>[
                                    BoxShadow(
                                      color:
                                          Colors.black.withValues(alpha: 0.06),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                          )
                        : BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: cs.secondaryContainer,
                          ),
                  ),
                ),
                Row(
                  children: <Widget>[
                    for (int i = 0; i < destinations.length; i++)
                      Expanded(
                        child: _buildTabItem(
                          index: i,
                          destination: destinations[i],
                          isSelected: i == clampedIndex,
                          cs: cs,
                          isDark: isDark,
                          isCupertino: isCupertino,
                          reduceMotion: reduceMotion,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTabItem({
    required int index,
    required FloatingNavDestination destination,
    required bool isSelected,
    required ColorScheme cs,
    required bool isDark,
    required bool isCupertino,
    required bool reduceMotion,
  }) {
    final Color fgColor;
    if (isCupertino) {
      fgColor = isSelected
          ? cs.primary
          : cs.onSurface.withValues(alpha: isDark ? 0.70 : 0.62);
    } else {
      fgColor = isSelected ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    }

    final inner = Semantics(
      selected: isSelected,
      button: true,
      label: destination.label,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              isSelected ? destination.selectedIcon : destination.icon,
              size: 22,
              color: fgColor,
            ),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                destination.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.1,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: fgColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (isCupertino) {
      final isPressed = _pressedTabIndex == index;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressedTabIndex = index),
        onTapUp: (_) {
          if (_pressedTabIndex == index) {
            setState(() => _pressedTabIndex = null);
          }
        },
        onTapCancel: () {
          if (_pressedTabIndex == index) {
            setState(() => _pressedTabIndex = null);
          }
        },
        onTap: () => widget.onDestinationSelected(index),
        child: AnimatedScale(
          scale: isPressed && !reduceMotion ? 0.94 : 1.0,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: inner,
        ),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => widget.onDestinationSelected(index),
        child: inner,
      ),
    );
  }

  Widget _buildActionOrb({
    required ColorScheme cs,
    required bool isDark,
    required bool isCupertino,
    required bool reduceMotion,
  }) {
    final size = FloatingLedgerNavBar.actionButtonSize;

    final Widget orb;
    if (isCupertino) {
      orb = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _actionPressed = true),
        onTapUp: (_) => setState(() => _actionPressed = false),
        onTapCancel: () => setState(() => _actionPressed = false),
        onTap: widget.onActionPressed,
        child: AnimatedScale(
          scale: _actionPressed && !reduceMotion ? 0.92 : 1.0,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: cs.primary.withValues(alpha: isDark ? 0.42 : 0.30),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: ClipOval(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: SizedBox(
                  width: size,
                  height: size,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          cs.primary.withValues(alpha: 0.94),
                          cs.primary.withValues(alpha: 0.80),
                        ],
                      ),
                      border: Border.all(
                        color: Colors.white
                            .withValues(alpha: isDark ? 0.28 : 0.48),
                        width: 0.85,
                      ),
                    ),
                    child: Center(
                      child: Icon(
                        widget.actionIcon,
                        size: 26,
                        color: cs.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    } else {
      orb = SizedBox(
        width: size,
        height: size,
        child: Material(
          shape: const CircleBorder(),
          color: cs.primaryContainer,
          elevation: 3,
          shadowColor: cs.shadow.withValues(alpha: isDark ? 0.45 : 0.20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: widget.onActionPressed,
            child: Center(
              child: Icon(
                widget.actionIcon,
                size: 26,
                color: cs.onPrimaryContainer,
              ),
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: widget.actionTooltip,
      child: Semantics(
        button: true,
        label: widget.actionTooltip,
        child: orb,
      ),
    );
  }
}

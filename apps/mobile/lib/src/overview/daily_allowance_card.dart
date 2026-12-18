import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../ui_helpers.dart';
import '../widgets/common_ui.dart';
import 'pool_water_card.dart';

const List<FontFeature> _tabularFigures = <FontFeature>[
  FontFeature.tabularFigures(),
];

String _formatSignedCurrency(double value, String absOrRawText) {
  if (value < 0) {
    return '-¥${value.abs().toStringAsFixed(2)}';
  }
  return '¥$absOrRawText';
}

String _formatCompactSignedCurrency(double value) {
  final sign = value < 0 ? '-' : '+';
  final absVal = value.abs();
  final fixed = absVal.toStringAsFixed(2);
  final compact = fixed.endsWith('.00')
      ? fixed.substring(0, fixed.length - 3)
      : fixed;
  return '$sign¥$compact';
}

/// Progress bar for Today's Decision Card comparing today's daily-pool spend
/// against today's non-negative daily baseline, switching to warning + overflow
/// segments with a baseline redline marker when overspent.
class DailyBudgetProgressBar extends StatelessWidget {
  const DailyBudgetProgressBar({
    super.key,
    required this.label,
    required this.spentAmount,
    required this.baselineAmount,
    required this.normalColor,
    required this.warningColor,
    required this.overflowColor,
    required this.trackColor,
    this.barHeight = 10.0,
    this.markerOverhang = 2.5,
  });

  final String label;
  final double spentAmount;
  final double baselineAmount;
  final Color normalColor;
  final Color warningColor;
  final Color overflowColor;
  final Color trackColor;
  final double barHeight;
  final double markerOverhang;

  bool get isOverspent => spentAmount > 0 && spentAmount > baselineAmount;

  double get fillRatio =>
      baselineAmount > 0 ? (spentAmount / baselineAmount).clamp(0.0, 1.0) : 0.0;

  double get baselineMarkerRatio {
    if (!isOverspent || baselineAmount <= 0) return 0.0;
    return (baselineAmount / spentAmount).clamp(0.15, 0.90);
  }

  double get overflowSegmentRatio {
    if (!isOverspent) return 0.0;
    if (baselineAmount <= 0) return 1.0;
    return (1.0 - baselineMarkerRatio).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final semanticPct = baselineAmount > 0
        ? (spentAmount / baselineAmount * 100).clamp(0, 999).round()
        : (spentAmount > 0 ? 100 : 0);

    return Semantics(
      label: label,
      value: '$semanticPct%',
      child: ExcludeSemantics(
        child: SizedBox(
          height: barHeight + markerOverhang * 2,
          width: double.infinity,
          child: CustomPaint(
            painter: _DailyBudgetProgressPainter(
              isOverspent: isOverspent,
              fillRatio: fillRatio,
              baselineMarkerRatio: baselineMarkerRatio,
              hasPositiveBaseline: baselineAmount > 0,
              normalColor: normalColor,
              warningColor: warningColor,
              overflowColor: overflowColor,
              trackColor: trackColor,
              markerColor: cs.onSurface.withValues(alpha: 0.78),
              markerHaloColor: cs.surface.withValues(alpha: 0.9),
              barHeight: barHeight,
              markerOverhang: markerOverhang,
            ),
          ),
        ),
      ),
    );
  }
}

class _DailyBudgetProgressPainter extends CustomPainter {
  const _DailyBudgetProgressPainter({
    required this.isOverspent,
    required this.fillRatio,
    required this.baselineMarkerRatio,
    required this.hasPositiveBaseline,
    required this.normalColor,
    required this.warningColor,
    required this.overflowColor,
    required this.trackColor,
    required this.markerColor,
    required this.markerHaloColor,
    required this.barHeight,
    required this.markerOverhang,
  });

  final bool isOverspent;
  final double fillRatio;
  final double baselineMarkerRatio;
  final bool hasPositiveBaseline;
  final Color normalColor;
  final Color warningColor;
  final Color overflowColor;
  final Color trackColor;
  final Color markerColor;
  final Color markerHaloColor;
  final double barHeight;
  final double markerOverhang;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || barHeight <= 0) return;
    final radius = Radius.circular(barHeight / 2);
    final trackRect = Rect.fromLTWH(0, markerOverhang, size.width, barHeight);
    final trackRRect = RRect.fromRectAndRadius(trackRect, radius);

    canvas.drawRRect(trackRRect, Paint()..color = trackColor);

    canvas.save();
    canvas.clipRRect(trackRRect);

    if (!isOverspent) {
      final fillWidth = size.width * fillRatio;
      if (fillWidth > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(0, markerOverhang, fillWidth, barHeight),
            topRight: radius,
            bottomRight: radius,
          ),
          Paint()..color = normalColor,
        );
      }
    } else if (!hasPositiveBaseline) {
      canvas.drawRect(trackRect, Paint()..color = overflowColor);
    } else {
      final splitX = size.width * baselineMarkerRatio;
      if (splitX > 0) {
        canvas.drawRect(
          Rect.fromLTWH(0, markerOverhang, splitX, barHeight),
          Paint()..color = warningColor,
        );
      }
      if (splitX < size.width) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(
              splitX,
              markerOverhang,
              size.width - splitX,
              barHeight,
            ),
            topRight: radius,
            bottomRight: radius,
          ),
          Paint()..color = overflowColor,
        );
      }
    }

    canvas.restore();

    if (isOverspent && hasPositiveBaseline) {
      final maxMarkerX = math.max<double>(1.5, size.width - 1.5);
      final markerX =
          (size.width * baselineMarkerRatio).clamp(1.5, maxMarkerX).toDouble();
      final top = Offset(markerX, 1.0);
      final bottom = Offset(markerX, size.height - 1.0);
      canvas.drawLine(
        top,
        bottom,
        Paint()
          ..color = markerHaloColor
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        top,
        bottom,
        Paint()
          ..color = markerColor
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DailyBudgetProgressPainter oldDelegate) {
    return isOverspent != oldDelegate.isOverspent ||
        fillRatio != oldDelegate.fillRatio ||
        baselineMarkerRatio != oldDelegate.baselineMarkerRatio ||
        hasPositiveBaseline != oldDelegate.hasPositiveBaseline ||
        normalColor != oldDelegate.normalColor ||
        warningColor != oldDelegate.warningColor ||
        overflowColor != oldDelegate.overflowColor ||
        trackColor != oldDelegate.trackColor ||
        markerColor != oldDelegate.markerColor ||
        markerHaloColor != oldDelegate.markerHaloColor ||
        barHeight != oldDelegate.barHeight ||
        markerOverhang != oldDelegate.markerOverhang;
  }
}

/// Card 1: Full-Month Overview Card focusing on water-level cushion, rollover
/// carryover badge, clickable savings pill, full-width segmented progress bar
/// with elapsed-day time anchor, and optional pending FX hold badge.
class MonthlyOverviewCard extends StatelessWidget {
  const MonthlyOverviewCard({
    super.key,
    required this.remainingDays,
    required this.totalMonthBudget,
    required this.totalMonthNetSpent,
    required this.totalMonthRemaining,
    required this.totalMonthSaved,
    required this.totalMonthBudgetText,
    required this.totalMonthNetSpentText,
    required this.totalMonthSavedText,
    this.totalMonthRemainingText,
    this.totalMonthRollover = 0.0,
    this.hasMonthlyRollover = false,
    this.monthlyRemainingPercent,
    this.monthlyVoucherSavedText = '0.00',
    this.monthlyOrderDiscountSavedText = '0.00',
    this.monthlyPendingHoldTotal = 0.0,
    this.monthlyPendingHoldTotalText = '0.00',
    this.monthlyPendingHoldCount = 0,
    this.onTapPendingHold,
    this.timeProgress,
  });

  final int remainingDays;
  final double totalMonthBudget;
  final double totalMonthNetSpent;
  final double totalMonthRemaining;
  final double totalMonthSaved;
  final String totalMonthBudgetText;
  final String totalMonthNetSpentText;
  final String totalMonthSavedText;
  final String? totalMonthRemainingText;
  final double totalMonthRollover;
  final bool hasMonthlyRollover;
  final double? monthlyRemainingPercent;
  final String monthlyVoucherSavedText;
  final String monthlyOrderDiscountSavedText;
  final double monthlyPendingHoldTotal;
  final String monthlyPendingHoldTotalText;
  final int monthlyPendingHoldCount;
  final VoidCallback? onTapPendingHold;
  final double? timeProgress;

  void _showSavingsBreakdownSheet(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final savedGreenText =
        isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '本月已省明细',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              _BreakdownRow(
                label: '累计已省',
                valueText: '¥$totalMonthSavedText',
                valueColor: savedGreenText,
                isBold: true,
              ),
              const Divider(height: 20),
              _BreakdownRow(
                label: '券核销 / 平台满减',
                valueText: '¥$monthlyVoucherSavedText',
                valueColor: cs.onSurface,
              ),
              const SizedBox(height: 10),
              _BreakdownRow(
                label: '订单直减 / 凑单返现',
                valueText: '¥$monthlyOrderDiscountSavedText',
                valueColor: cs.onSurface,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final mutedColor = cs.onPrimaryContainer.withValues(alpha: 0.78);
    final mintBarColor = isDark
        ? const Color(0xFF34D399).withValues(alpha: 0.85)
        : const Color(0xFF6EE7B7);
    final savedGreenText =
        isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);
    final mintPillBg = isDark
        ? const Color(0xFF065F46).withValues(alpha: 0.65)
        : const Color(0xFFD1FAE5);
    final rolloverBadgeBg =
        cs.onPrimaryContainer.withValues(alpha: isDark ? 0.16 : 0.10);
    final trackColor = cs.surface.withValues(alpha: isDark ? 0.35 : 0.55);
    final barSpentColor = poolHealthColor(
      context,
      remaining: totalMonthRemaining,
      totalAvailable: totalMonthBudget,
    );

    final totalRemainingDisplay = _formatSignedCurrency(
      totalMonthRemaining,
      totalMonthRemainingText ?? totalMonthRemaining.toStringAsFixed(2),
    );
    final pctValue = monthlyRemainingPercent ??
        (totalMonthBudget > 0
            ? (totalMonthRemaining / totalMonthBudget) * 100.0
            : 0.0);
    final String remainingPercentLabel;
    if (totalMonthRemaining < 0) {
      remainingPercentLabel = totalMonthBudget > 0
          ? '超支 ${pctValue.abs().toStringAsFixed(1)}%'
          : '已超支';
    } else {
      remainingPercentLabel = totalMonthBudget > 0
          ? '剩 ${pctValue.toStringAsFixed(1)}%'
          : '剩 0.0%';
    }

    final spentRatio = totalMonthBudget > 0
        ? (totalMonthNetSpent / totalMonthBudget).clamp(0.0, 1.0)
        : (totalMonthNetSpent > 0 ? 1.0 : 0.0);
    final discountRatio = (totalMonthBudget > 0 && totalMonthSaved > 0)
        ? (totalMonthSaved / totalMonthBudget)
            .clamp(0.0, (1.0 - spentRatio).clamp(0.0, 1.0))
        : 0.0;

    final showRolloverBadge =
        hasMonthlyRollover && totalMonthRollover.abs() >= 0.005;
    final rolloverBadgeLabel = totalMonthRollover >= 0
        ? '含滚存 ${_formatCompactSignedCurrency(totalMonthRollover)}'
        : '含抵扣 ${_formatCompactSignedCurrency(totalMonthRollover)}';

    final showPendingHold =
        monthlyPendingHoldCount > 0 && monthlyPendingHoldTotal > 0;
    final holdBg = isDark
        ? Colors.amber.shade900.withValues(alpha: 0.45)
        : Colors.amber.shade100;
    final holdFg = isDark ? Colors.amber.shade200 : Colors.amber.shade900;

    return Semantics(
      container: true,
      label:
          '全月总览，剩 $remainingDays 天，余 $totalRemainingDisplay，总额 ¥$totalMonthBudgetText，$remainingPercentLabel，已支净额 ¥$totalMonthNetSpentText',
      child: Card(
        margin: EdgeInsets.zero,
        color: cs.primaryContainer,
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 1. Top Row: Title + optional rollover badge (left) | Savings pill (right)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          '全月总览 · 剩 $remainingDays 天',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: cs.onPrimaryContainer,
                            fontFeatures: _tabularFigures,
                          ),
                        ),
                        if (showRolloverBadge)
                          LedgerBadge(
                            label: rolloverBadgeLabel,
                            backgroundColor: rolloverBadgeBg,
                            foregroundColor: cs.onPrimaryContainer,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            fontFeatures: _tabularFigures,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _showSavingsBreakdownSheet(context),
                      child: LedgerBadge(
                        label: '本月已省 ¥$totalMonthSavedText',
                        backgroundColor: mintPillBg,
                        foregroundColor: savedGreenText,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        fontFeatures: _tabularFigures,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 2. Full-Width Layered Progress Bar with Time Anchor
              SegmentedBudgetProgressBar(
                label: '全月总预算已用比例',
                spentRatio: spentRatio,
                discountRatio: discountRatio,
                spentColor: barSpentColor,
                discountColor: mintBarColor,
                trackColor: trackColor,
                timeProgress: timeProgress,
                barHeight: 10.0,
                markerOverhang: 3.0,
              ),
              const SizedBox(height: 12),

              // 3. Bottom Row: Remaining / Total (%) (left) | Net Spent (right)
              Row(
                children: <Widget>[
                  Expanded(
                    flex: 64,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '余 $totalRemainingDisplay / ¥$totalMonthBudgetText ($remainingPercentLabel)',
                          maxLines: 1,
                          softWrap: false,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: totalMonthRemaining < 0
                                ? cs.error
                                : cs.onPrimaryContainer,
                            fontFeatures: _tabularFigures,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 36,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          '已支净额 ¥$totalMonthNetSpentText',
                          maxLines: 1,
                          softWrap: false,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12,
                            color: mutedColor,
                            fontFeatures: _tabularFigures,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              if (showPendingHold) ...<Widget>[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: onTapPendingHold,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: holdBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.hourglass_top_rounded,
                              size: 12,
                              color: holdFg,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '含冻结 ¥$monthlyPendingHoldTotalText',
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: holdFg,
                                fontFeatures: _tabularFigures,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({
    required this.label,
    required this.valueText,
    required this.valueColor,
    this.isBold = false,
  });

  final String label;
  final String valueText;
  final Color valueColor;
  final bool isBold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        Text(
          valueText,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
            color: valueColor,
            fontFeatures: _tabularFigures,
          ),
        ),
      ],
    );
  }
}

/// Card 2: Today's Decision Card focusing on today's living baseline,
/// methodology explanation dialog, daily-pool spend/remaining/savings,
/// full-width daily progress bar, and optional on-demand overspend badge.
class TodayDecisionCard extends StatelessWidget {
  const TodayDecisionCard({
    super.key,
    required this.dailyAvailableAmount,
    required this.remainingDays,
    required this.todayDailyPoolSpentText,
    required this.todayDailyPoolRemaining,
    required this.todayDailyPoolRemainingText,
    this.todayDailyPoolSaved = 0.0,
    this.todayDailyPoolSavedText = '0.00',
    this.todayDailyOverBaselineText = '0.00',
    this.isTodayDailyOverBaseline = false,
    this.yesterdayClosingRemainingText,
    this.dailyPoolName,
    this.warningBadgeSlot,
  });

  final String dailyAvailableAmount;
  final int remainingDays;
  final String todayDailyPoolSpentText;
  final double todayDailyPoolRemaining;
  final String todayDailyPoolRemainingText;
  final double todayDailyPoolSaved;
  final String todayDailyPoolSavedText;
  final String todayDailyOverBaselineText;
  final bool isTodayDailyOverBaseline;
  final String? yesterdayClosingRemainingText;
  final String? dailyPoolName;
  final Widget? warningBadgeSlot;

  void _showMethodologyDialog(BuildContext context) {
    final poolLabel = (dailyPoolName != null && dailyPoolName!.trim().isNotEmpty)
        ? dailyPoolName!
        : '日常预算池';
    final rawYesterday = yesterdayClosingRemainingText;
    final parsedYesterday =
        rawYesterday != null ? double.tryParse(rawYesterday) : null;
    final clampedStr = parsedYesterday != null
        ? (parsedYesterday < 0 ? '0.00' : parsedYesterday.toStringAsFixed(2))
        : null;

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('今日生活日均口径说明'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '计算公式：(日常池剩余 ÷ 剩余天数)',
              style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: _tabularFigures,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              '• 基准锁定：按昨日结算后「$poolLabel」可用余额（负数时按 ¥0.00 钳制，避免负数除以天数）÷ 本月剩余 $remainingDays 天（含今日），全天内保持固定。',
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    fontFeatures: _tabularFigures,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              '• 专项隔离：仅统计常规日常支出，自动排除绑定专项的支出（即仅计入 project_tag_id IS NULL 的日常消费）。',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            if (clampedStr != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                '当前参考：¥$clampedStr ÷ $remainingDays 天 = ¥$dailyAvailableAmount/天',
                style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                      color: Theme.of(ctx).colorScheme.primary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: _tabularFigures,
                    ),
              ),
            ],
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final mutedColor = cs.onSurfaceVariant;
    final overBaselineOrange =
        isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
    final savedGreenText =
        isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);
    final trackColor = cs.surfaceContainerHighest;

    final dailyBaseline =
        math.max(0.0, double.tryParse(dailyAvailableAmount) ?? 0.0);
    final todayDailySpent =
        math.max(0.0, double.tryParse(todayDailyPoolSpentText) ?? 0.0);

    final todayRemainingDisplay = _formatSignedCurrency(
      todayDailyPoolRemaining,
      todayDailyPoolRemainingText,
    );

    final baseTopStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      color: mutedColor,
      fontFeatures: _tabularFigures,
    );
    final spentStyle = isTodayDailyOverBaseline
        ? baseTopStyle?.copyWith(
            fontWeight: FontWeight.w700,
            color: overBaselineOrange,
          )
        : baseTopStyle?.copyWith(
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          );
    final remainingStyle = todayDailyPoolRemaining < 0
        ? baseTopStyle?.copyWith(
            fontWeight: FontWeight.w700,
            color: cs.error,
          )
        : baseTopStyle;
    final savedStyle = baseTopStyle?.copyWith(
      fontWeight: FontWeight.w600,
      color: savedGreenText,
    );

    final Widget? rightFooterBadge = warningBadgeSlot ??
        (isTodayDailyOverBaseline
            ? LedgerBadge(
                label: '超支 ¥$todayDailyOverBaselineText',
                backgroundColor: cs.errorContainer,
                foregroundColor: cs.onErrorContainer,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 2,
                ),
                fontFeatures: _tabularFigures,
              )
            : null);

    return Semantics(
      container: true,
      label:
          '今日决策，基准线 ¥$dailyAvailableAmount 每天，今日已花 ¥$todayDailyPoolSpentText，今日余 $todayRemainingDisplay',
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.65),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 1. Top Row: 今日生活日均 ⓘ (left) | 今日已花 · 今日余 [· 今省] (right)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _showMethodologyDialog(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              '今日生活日均',
                              maxLines: 1,
                              softWrap: false,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.info_outline_rounded,
                              size: 15,
                              color: mutedColor,
                              semanticLabel: '口径说明',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              '今日已花 ¥$todayDailyPoolSpentText',
                              maxLines: 1,
                              softWrap: false,
                              style: spentStyle,
                            ),
                            Text(
                              ' · ',
                              maxLines: 1,
                              softWrap: false,
                              style: baseTopStyle,
                            ),
                            Text(
                              '今日余 $todayRemainingDisplay',
                              maxLines: 1,
                              softWrap: false,
                              style: remainingStyle,
                            ),
                            if (todayDailyPoolSaved > 0) ...<Widget>[
                              Text(
                                ' · ',
                                maxLines: 1,
                                softWrap: false,
                                style: baseTopStyle,
                              ),
                              Text(
                                '今省 ¥$todayDailyPoolSavedText',
                                maxLines: 1,
                                softWrap: false,
                                style: savedStyle,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 2. Full-Width Daily Progress Bar
              DailyBudgetProgressBar(
                label: '今日日常预算已用比例',
                spentAmount: todayDailySpent,
                baselineAmount: dailyBaseline,
                normalColor: cs.primary,
                warningColor: overBaselineOrange,
                overflowColor: cs.error,
                trackColor: trackColor,
                barHeight: 10.0,
                markerOverhang: 2.5,
              ),
              const SizedBox(height: 12),

              // 3. Bottom Row: Baseline (left) | Empty by default, minimal badge only on demand (right)
              Row(
                children: <Widget>[
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '基准线 ¥$dailyAvailableAmount/天',
                          maxLines: 1,
                          softWrap: false,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: mutedColor,
                            fontFeatures: _tabularFigures,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (rightFooterBadge != null) ...<Widget>[
                    const SizedBox(width: 8),
                    rightFooterBadge,
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Overview Hero Stacked Dual-Card Widget combining [MonthlyOverviewCard]
/// and [TodayDecisionCard] with consistent spacing and a slot for urgent banners.
class DailyAllowanceCard extends StatelessWidget {
  const DailyAllowanceCard({
    super.key,
    required this.dailyAvailableAmount,
    required this.remainingDays,
    this.todaySpentText = '0.00',
    this.todayDailyPoolSpentText = '0.00',
    this.todayDailyPoolRemaining,
    this.todayDailyPoolRemainingText,
    this.todayDailyPoolSaved = 0.0,
    this.todayDailyPoolSavedText = '0.00',
    this.todayDailyOverBaselineText = '0.00',
    this.isTodayDailyOverBaseline = false,
    this.yesterdayClosingRemainingText,
    this.dailyPoolName,
    required this.totalMonthBudget,
    required this.totalMonthNetSpent,
    required this.totalMonthRemaining,
    required this.totalMonthSaved,
    required this.totalMonthBudgetText,
    required this.totalMonthNetSpentText,
    required this.totalMonthSavedText,
    this.totalMonthRemainingText,
    this.totalMonthRollover = 0.0,
    this.hasMonthlyRollover = false,
    this.monthlyRemainingPercent,
    this.monthlyVoucherSavedText = '0.00',
    this.monthlyOrderDiscountSavedText = '0.00',
    this.monthlyPendingHoldTotal = 0.0,
    this.monthlyPendingHoldTotalText = '0.00',
    this.monthlyPendingHoldCount = 0,
    this.onTapPendingHold,
    this.timeProgress,
    this.middleBannerSlot,
    this.warningBadgeSlot,
  });

  final String dailyAvailableAmount;
  final int remainingDays;
  final String todaySpentText;
  final String todayDailyPoolSpentText;
  final double? todayDailyPoolRemaining;
  final String? todayDailyPoolRemainingText;
  final double todayDailyPoolSaved;
  final String todayDailyPoolSavedText;
  final String todayDailyOverBaselineText;
  final bool isTodayDailyOverBaseline;
  final String? yesterdayClosingRemainingText;
  final String? dailyPoolName;
  final double totalMonthBudget;
  final double totalMonthNetSpent;
  final double totalMonthRemaining;
  final double totalMonthSaved;
  final String totalMonthBudgetText;
  final String totalMonthNetSpentText;
  final String totalMonthSavedText;
  final String? totalMonthRemainingText;
  final double totalMonthRollover;
  final bool hasMonthlyRollover;
  final double? monthlyRemainingPercent;
  final String monthlyVoucherSavedText;
  final String monthlyOrderDiscountSavedText;
  final double monthlyPendingHoldTotal;
  final String monthlyPendingHoldTotalText;
  final int monthlyPendingHoldCount;
  final VoidCallback? onTapPendingHold;
  final double? timeProgress;
  final Widget? middleBannerSlot;
  final Widget? warningBadgeSlot;

  @override
  Widget build(BuildContext context) {
    final baselineVal =
        math.max(0.0, double.tryParse(dailyAvailableAmount) ?? 0.0);
    final dailySpentVal =
        math.max(0.0, double.tryParse(todayDailyPoolSpentText) ?? 0.0);
    final effectiveDailyRem =
        todayDailyPoolRemaining ?? (baselineVal - dailySpentVal);
    final effectiveDailyRemText =
        todayDailyPoolRemainingText ?? effectiveDailyRem.toStringAsFixed(2);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        MonthlyOverviewCard(
          remainingDays: remainingDays,
          totalMonthBudget: totalMonthBudget,
          totalMonthNetSpent: totalMonthNetSpent,
          totalMonthRemaining: totalMonthRemaining,
          totalMonthSaved: totalMonthSaved,
          totalMonthBudgetText: totalMonthBudgetText,
          totalMonthNetSpentText: totalMonthNetSpentText,
          totalMonthSavedText: totalMonthSavedText,
          totalMonthRemainingText: totalMonthRemainingText,
          totalMonthRollover: totalMonthRollover,
          hasMonthlyRollover: hasMonthlyRollover,
          monthlyRemainingPercent: monthlyRemainingPercent,
          monthlyVoucherSavedText: monthlyVoucherSavedText,
          monthlyOrderDiscountSavedText: monthlyOrderDiscountSavedText,
          monthlyPendingHoldTotal: monthlyPendingHoldTotal,
          monthlyPendingHoldTotalText: monthlyPendingHoldTotalText,
          monthlyPendingHoldCount: monthlyPendingHoldCount,
          onTapPendingHold: onTapPendingHold,
          timeProgress: timeProgress,
        ),
        const SizedBox(height: 12),
        if (middleBannerSlot != null) ...<Widget>[
          middleBannerSlot!,
          const SizedBox(height: 12),
        ],
        TodayDecisionCard(
          dailyAvailableAmount: dailyAvailableAmount,
          remainingDays: remainingDays,
          todayDailyPoolSpentText: todayDailyPoolSpentText,
          todayDailyPoolRemaining: effectiveDailyRem,
          todayDailyPoolRemainingText: effectiveDailyRemText,
          todayDailyPoolSaved: todayDailyPoolSaved,
          todayDailyPoolSavedText: todayDailyPoolSavedText,
          todayDailyOverBaselineText: todayDailyOverBaselineText,
          isTodayDailyOverBaseline: isTodayDailyOverBaseline,
          yesterdayClosingRemainingText: yesterdayClosingRemainingText,
          dailyPoolName: dailyPoolName,
          warningBadgeSlot: warningBadgeSlot,
        ),
      ],
    );
  }
}

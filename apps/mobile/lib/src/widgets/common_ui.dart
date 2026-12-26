import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show MorphOptionItem, MorphPill, MorphPillSize, MorphSelectField;

/// Compact rounded badge/pill shared across timeline, budgets, and preview cards.
class LedgerBadge extends StatelessWidget {
  const LedgerBadge({
    super.key,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    this.fontSize = 10,
    this.fontWeight = FontWeight.w600,
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    this.borderRadius = 999,
    this.fontFeatures,
    this.onTap,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final double fontSize;
  final FontWeight fontWeight;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final List<FontFeature>? fontFeatures;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MorphPill(
      label: label,
      size: MorphPillSize.compact,
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      showBorder: false,
      padding: padding,
      onTap: onTap,
      textStyle: TextStyle(
        fontSize: fontSize,
        fontWeight: fontWeight,
        fontFeatures: fontFeatures,
      ),
    );
  }
}

/// Accessible linear progress indicator exposing semantic label and percentage without
/// hijacking ancestor card semantics.
class AccessibleProgressBar extends StatelessWidget {
  const AccessibleProgressBar({
    super.key,
    required this.label,
    required this.value,
    required this.color,
    this.backgroundColor,
    this.minHeight = 6,
  });

  final String label;
  final double value;
  final Color color;
  final Color? backgroundColor;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      value: '${(value * 100).clamp(0, 999).round()}%',
      child: ExcludeSemantics(
        child: LinearProgressIndicator(
          value: value,
          minHeight: minHeight,
          borderRadius: BorderRadius.circular(4),
          color: color,
          backgroundColor: backgroundColor,
        ),
      ),
    );
  }
}

/// Shared currency dropdown field for FX rules and visual transaction entry.
class CurrencyDropdownField extends StatelessWidget {
  const CurrencyDropdownField({
    super.key,
    required this.value,
    required this.currencies,
    required this.onChanged,
    this.labelText = '币种',
  });

  final String value;
  final List<String> currencies;
  final ValueChanged<String?> onChanged;
  final String labelText;

  @override
  Widget build(BuildContext context) {
    return MorphSelectField<String>(
      selectedValue: value,
      sheetTitle: '选择$labelText',
      tooltip: labelText,
      semanticLabel: '$labelText: $value',
      options: currencies
          .map(
            (code) => MorphOptionItem<String>(
              value: code,
              label: code,
            ),
          )
          .toList(),
      onChanged: onChanged,
    );
  }
}


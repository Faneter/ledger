import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphGroupedSection,
        MorphListTile,
        MorphSegmentOption,
        MorphSegmentedControl;

import '../app_theme.dart';
import '../ledger_engine.dart';

/// Appearance preferences section: system/light/dark mode and Material You Monet toggle.
class AppearanceSettingsSection extends StatelessWidget {
  const AppearanceSettingsSection({
    super.key,
    required this.engine,
    required this.monetSeedArgb,
    required this.onAppearanceChanged,
    required this.onLocalChanged,
  });

  final FlutterLedgerEngine engine;
  final int? monetSeedArgb;
  final VoidCallback onAppearanceChanged;
  final VoidCallback onLocalChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final currentThemePref = engine.themeModePreference;
    final currentUiStyle = engine.uiStylePreference;
    final currentNavScroll = engine.navScrollBehaviorPreference;
    final currentGlassEffect = engine.cupertinoGlassEffectPreference;
    final currentAppBarVariant = engine.cupertinoAppBarVariantPreference;
    final isCupertino = currentUiStyle == kUiStyleCupertino;
    final useMonet = engine.useMonetColor;
    final monetAvailable = monetSeedArgb != null;
    final defaultThemeLabel = isCupertino ? '默认 iOS 蓝主题' : '默认青绿主题';
    final previewColor = resolveThemeSeedColor(
      uiStyle: currentUiStyle,
      useMonet: useMonet,
      monetSeedArgb: monetSeedArgb,
      brightness: theme.brightness,
    );

    return MorphGroupedSection(
      headerTitle: '外观与主题',
      headerIcon: Icons.palette_outlined,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
                Text(
                  '明暗模式',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 8),
                MorphSegmentedControl<String>(
                  showSelectedIcon: false,
                  iconSize: 17,
                  options: const <MorphSegmentOption<String>>[
                    MorphSegmentOption<String>(
                      value: 'system',
                      icon: Icons.brightness_auto_outlined,
                      label: '自动',
                    ),
                    MorphSegmentOption<String>(
                      value: 'light',
                      icon: Icons.light_mode_outlined,
                      label: '浅色',
                    ),
                    MorphSegmentOption<String>(
                      value: 'dark',
                      icon: Icons.dark_mode_outlined,
                      label: '深色',
                    ),
                  ],
                  selectedValue: currentThemePref,
                  onChanged: (mode) {
                    engine.updateAppearanceSettings(themeMode: mode);
                    onLocalChanged();
                    onAppearanceChanged();
                  },
                ),
                const SizedBox(height: 14),
                Text(
                  '设计风格',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                MorphSegmentedControl<String>(
                  showSelectedIcon: false,
                  iconSize: 17,
                  options: const <MorphSegmentOption<String>>[
                    MorphSegmentOption<String>(
                      value: kUiStyleMaterial,
                      icon: Icons.android_outlined,
                      label: 'Material',
                    ),
                    MorphSegmentOption<String>(
                      value: kUiStyleCupertino,
                      icon: Icons.phone_iphone_outlined,
                      label: 'Cupertino',
                    ),
                  ],
                  selectedValue: currentUiStyle,
                  onChanged: (style) {
                    engine.updateAppearanceSettings(uiStyle: style);
                    onLocalChanged();
                    onAppearanceChanged();
                  },
                ),
                if (isCupertino) ...<Widget>[
                  const SizedBox(height: 14),
                  Text(
                    '液态玻璃质感',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  MorphSegmentedControl<String>(
                    showSelectedIcon: false,
                    iconSize: 17,
                    options: const <MorphSegmentOption<String>>[
                      MorphSegmentOption<String>(
                        value: kGlassEffectShader,
                        icon: Icons.auto_awesome_outlined,
                        label: '光学折射',
                      ),
                      MorphSegmentOption<String>(
                        value: kGlassEffectBlur,
                        icon: Icons.blur_on_outlined,
                        label: '高斯模糊',
                      ),
                    ],
                    selectedValue: currentGlassEffect,
                    onChanged: (effect) {
                      engine.updateAppearanceSettings(
                        cupertinoGlassEffect: effect,
                      );
                      onLocalChanged();
                      onAppearanceChanged();
                    },
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '顶栏样式',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  MorphSegmentedControl<String>(
                    showSelectedIcon: false,
                    iconSize: 17,
                    options: const <MorphSegmentOption<String>>[
                      MorphSegmentOption<String>(
                        value: kAppBarVariantFloating,
                        icon: Icons.layers_outlined,
                        label: '悬浮岛',
                      ),
                      MorphSegmentOption<String>(
                        value: kAppBarVariantClassic,
                        icon: Icons.web_asset_outlined,
                        label: '经典通栏',
                      ),
                    ],
                    selectedValue: currentAppBarVariant,
                    onChanged: (variant) {
                      engine.updateAppearanceSettings(
                        cupertinoAppBarVariant: variant,
                      );
                      onLocalChanged();
                      onAppearanceChanged();
                    },
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  '导航栏滚动',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                MorphSegmentedControl<String>(
                  showSelectedIcon: false,
                  iconSize: 17,
                  options: const <MorphSegmentOption<String>>[
                    MorphSegmentOption<String>(
                      value: kNavScrollNone,
                      icon: Icons.push_pin_outlined,
                      label: '常驻',
                    ),
                    MorphSegmentOption<String>(
                      value: kNavScrollCompact,
                      icon: Icons.unfold_less_outlined,
                      label: '精简',
                    ),
                    MorphSegmentOption<String>(
                      value: kNavScrollHide,
                      icon: Icons.visibility_off_outlined,
                      label: '隐藏',
                    ),
                  ],
                  selectedValue: currentNavScroll,
                  onChanged: (behavior) {
                    engine.updateAppearanceSettings(
                      navScrollBehavior: behavior,
                    );
                    onLocalChanged();
                    onAppearanceChanged();
                  },
                ),
            ],
          ),
        ),
        MorphListTile.switchTile(
          icon: Icons.palette_outlined,
          titleWidget: Row(
            children: <Widget>[
              const Flexible(child: Text('莫奈取色 (Material You)')),
              const SizedBox(width: 8),
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: previewColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: cs.outlineVariant,
                    width: 1,
                  ),
                ),
              ),
            ],
          ),
          subtitle: monetAvailable
              ? (useMonet
                  ? '已从系统壁纸提取动态主题色'
                  : '已关闭壁纸取色，当前使用$defaultThemeLabel')
              : '当前设备暂未提供壁纸取色接口，使用$defaultThemeLabel',
          value: useMonet,
          onChanged: (v) {
            engine.updateAppearanceSettings(useMonetColor: v);
            onLocalChanged();
            onAppearanceChanged();
          },
        ),
      ],
    );
  }
}

/// Foreign-currency default hold & cashback parameters section.
class FxSettingsSection extends StatelessWidget {
  const FxSettingsSection({
    super.key,
    required this.holdPctCtrl,
    required this.cashbackPctCtrl,
    required this.onSave,
  });

  final TextEditingController holdPctCtrl;
  final TextEditingController cashbackPctCtrl;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return MorphGroupedSection(
      headerTitle: '外币默认参数',
      headerIcon: Icons.currency_exchange_outlined,
      footerText: '跨月结余滚存已在切换或进入新月份时自动计算并继承。',
      padding: const EdgeInsets.all(14),
      showDividers: false,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: holdPctCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '冻结比例',
                  suffixText: '%',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: cashbackPctCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '返现比例',
                  suffixText: '%',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: onSave,
              child: const Text('保存'),
            ),
          ],
        ),
      ],
    );
  }
}

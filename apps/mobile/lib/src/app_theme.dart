import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder, CupertinoThemeData;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphAppBarVariant,
        MorphGlassEffect,
        MorphNavScrollBehavior,
        MorphNavThemeData,
        MorphThemeData,
        MorphThemePresets,
        MorphUiStyle;

const String kUiStyleMaterial = 'material';
const String kUiStyleCupertino = 'cupertino';

const String kNavScrollNone = 'none';
const String kNavScrollCompact = 'compact';
const String kNavScrollHide = 'hide';

const String kGlassEffectShader = 'shader';
const String kGlassEffectBlur = 'blur';

const String kAppBarVariantFloating = 'floating';
const String kAppBarVariantClassic = 'classic';

const Color kMaterialDefaultSeedColor = Color(0xFF0F766E);
const Color kCupertinoLightAccentColor = Color(0xFF007AFF);
const Color kCupertinoDarkAccentColor = Color(0xFF0A84FF);

Color resolveThemeSeedColor({
  required String uiStyle,
  required bool useMonet,
  required int? monetSeedArgb,
  Brightness brightness = Brightness.light,
}) {
  if (useMonet && monetSeedArgb != null) {
    return Color(monetSeedArgb);
  }
  if (uiStyle == kUiStyleCupertino) {
    return brightness == Brightness.dark
        ? kCupertinoDarkAccentColor
        : kCupertinoLightAccentColor;
  }
  return kMaterialDefaultSeedColor;
}

MorphNavScrollBehavior resolveNavScrollBehavior(String preference) {
  switch (preference) {
    case kNavScrollNone:
      return MorphNavScrollBehavior.none;
    case kNavScrollHide:
      return MorphNavScrollBehavior.hide;
    case kNavScrollCompact:
    default:
      return MorphNavScrollBehavior.compact;
  }
}

MorphGlassEffect resolveGlassEffect(String preference) {
  return preference == kGlassEffectBlur
      ? MorphGlassEffect.blur
      : MorphGlassEffect.shader;
}

MorphAppBarVariant resolveAppBarVariant(String preference) {
  return preference == kAppBarVariantClassic
      ? MorphAppBarVariant.classic
      : MorphAppBarVariant.floating;
}

ThemeData buildLedgerTheme({
  required Brightness brightness,
  required String uiStyle,
  required bool useMonet,
  required int? monetSeedArgb,
  String navScrollBehavior = kNavScrollCompact,
  String cupertinoGlassEffect = kGlassEffectShader,
  String cupertinoAppBarVariant = kAppBarVariantFloating,
}) {
  final resolvedScrollBehavior = resolveNavScrollBehavior(navScrollBehavior);
  final seedColor = resolveThemeSeedColor(
    uiStyle: uiStyle,
    useMonet: useMonet,
    monetSeedArgb: monetSeedArgb,
    brightness: brightness,
  );
  final baseScheme = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: brightness,
  );

  if (uiStyle != kUiStyleCupertino) {
    const morphTheme = MorphThemeData(
      style: MorphUiStyle.material,
      useSuperellipse: true,
    );
    return ThemeData(
      colorScheme: baseScheme,
      useMaterial3: true,
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(morphTheme.cardRadius),
          side: BorderSide(
            color: baseScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      extensions: <ThemeExtension<dynamic>>[
        morphTheme,
        MorphNavThemeData(
          scrollBehavior: resolvedScrollBehavior,
        ),
      ],
    );
  }

  final isDark = brightness == Brightness.dark;
  final useDynamicSeed = useMonet && monetSeedArgb != null;
  final morphTheme = MorphThemeData(
    style: MorphUiStyle.cupertino,
    glassEffect: resolveGlassEffect(cupertinoGlassEffect),
    appBarVariant: resolveAppBarVariant(cupertinoAppBarVariant),
    useSuperellipse: true,
  );
  final pageTransitionsTheme = PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      for (final TargetPlatform p in TargetPlatform.values)
        p: const CupertinoPageTransitionsBuilder(),
    },
  );
  final scheme = baseScheme.copyWith(
    primary: useDynamicSeed
        ? baseScheme.primary
        : (isDark ? kCupertinoDarkAccentColor : kCupertinoLightAccentColor),
    onPrimary: Colors.white,
    surface: isDark ? const Color(0xFF000000) : const Color(0xFFF2F2F7),
    surfaceContainerLowest:
        isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
    surfaceContainerLow:
        isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF),
    surfaceContainer:
        isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF),
    surfaceContainerHigh:
        isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
    surfaceContainerHighest:
        isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
    outlineVariant:
        isDark ? const Color(0xFF38383A) : const Color(0xFFC6C6C8),
    error: isDark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30),
  );
  final cupertinoBase = MorphThemePresets.applyCupertinoDefaults(
    ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
    ),
    morphTheme: morphTheme,
    pageTransitionsTheme: pageTransitionsTheme,
  );
  final isMobilePlatform = defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(
      color: scheme.outlineVariant.withValues(alpha: 0.5),
    ),
  );

  return cupertinoBase.copyWith(
    platform: isMobilePlatform ? TargetPlatform.iOS : null,
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: brightness,
      primaryColor: scheme.primary,
      barBackgroundColor:
          isDark ? const Color(0xCC1C1C1E) : const Color(0xCCF9F9F9),
      scaffoldBackgroundColor: scheme.surface,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: buttonShape,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: scheme.primary,
          width: 1.5,
        ),
      ),
    ),
    extensions: <ThemeExtension<dynamic>>[
      morphTheme,
      MorphNavThemeData(
        scrollBehavior: resolvedScrollBehavior,
      ),
    ],
  );
}

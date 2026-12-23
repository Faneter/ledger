import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder, CupertinoThemeData;
import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphGlassEffect,
        MorphNavScrollBehavior,
        MorphNavThemeData,
        MorphThemeData,
        MorphThemePresets,
        MorphUiStyle,
        isMorphCupertino;

const String kUiStyleMaterial = 'material';
const String kUiStyleCupertino = 'cupertino';

const String kNavScrollNone = 'none';
const String kNavScrollCompact = 'compact';
const String kNavScrollHide = 'hide';

const String kGlassEffectShader = 'shader';
const String kGlassEffectBlur = 'blur';

const Color kMaterialDefaultSeedColor = Color(0xFF0F766E);
const Color kCupertinoLightAccentColor = Color(0xFF007AFF);
const Color kCupertinoDarkAccentColor = Color(0xFF0A84FF);

bool isCupertinoUi(BuildContext context) {
  return isMorphCupertino(context);
}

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

ThemeData buildLedgerTheme({
  required Brightness brightness,
  required String uiStyle,
  required bool useMonet,
  required int? monetSeedArgb,
  String navScrollBehavior = kNavScrollCompact,
  String cupertinoGlassEffect = kGlassEffectShader,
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
    useSuperellipse: true,
  );
  final pageTransitionsTheme = PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      for (final TargetPlatform p in TargetPlatform.values)
        p: const CupertinoPageTransitionsBuilder(),
    },
  );
  final cupertinoBase = MorphThemePresets.applyCupertinoDefaults(
    ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: baseScheme,
    ),
    morphTheme: morphTheme,
    pageTransitionsTheme: pageTransitionsTheme,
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

  final barBg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF9F9F9);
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
    platform: TargetPlatform.iOS,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: brightness,
      primaryColor: scheme.primary,
      barBackgroundColor:
          isDark ? const Color(0xCC1C1C1E) : const Color(0xCCF9F9F9),
      scaffoldBackgroundColor: scheme.surface,
    ),
    appBarTheme: AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: barBg,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      shape: Border(
        bottom: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
          width: morphTheme.hairlineWidth,
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(morphTheme.cardRadius),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.25),
          width: morphTheme.hairlineWidth,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(morphTheme.dialogRadius),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedSuperellipseBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(morphTheme.sheetRadius)),
      ),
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
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(morphTheme.cardRadius),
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

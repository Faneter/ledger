import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show MorphAppBar, MorphLiquidGlassShader;

import 'src/app_theme.dart';
import 'src/home_screen.dart';
import 'src/ledger_engine.dart';
import 'src/platform_backup.dart';
import 'src/ui_helpers.dart';

export 'src/home_screen.dart' show LedgerHomeScreen;

void main() {
  runApp(const GeekLedgerApp());
}

class GeekLedgerApp extends StatefulWidget {
  const GeekLedgerApp({
    super.key,
    this.engine,
    this.monetSeedArgb,
    this.onPickBackupFile,
    this.onSaveBackupFile,
  });

  final FlutterLedgerEngine? engine;
  final int? monetSeedArgb;
  final JsonFilePicker? onPickBackupFile;
  final JsonFileSaver? onSaveBackupFile;

  @override
  State<GeekLedgerApp> createState() => _GeekLedgerAppState();
}

class _GeekLedgerAppState extends State<GeekLedgerApp>
    with WidgetsBindingObserver {
  FlutterLedgerEngine? _ownedEngine;
  EngineChangeNotifier? _engineNotifier;
  String? _initError;
  int? _monetSeedArgb;
  String _lastThemePref = 'system';
  bool _lastUseMonet = true;
  String _lastUiStyle = kUiStyleMaterial;
  String _lastNavScrollBehavior = kNavScrollCompact;
  String _lastGlassEffect = kGlassEffectShader;
  String _lastAppBarVariant = kAppBarVariantFloating;
  String? _cachedThemeKey;
  ThemeData? _cachedLightTheme;
  ThemeData? _cachedDarkTheme;

  FlutterLedgerEngine? get _activeEngine => widget.engine ?? _ownedEngine;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _monetSeedArgb =
        widget.monetSeedArgb ?? MobilePlatformBridge.getMonetSeedColorSync();
    if (widget.engine == null) {
      _initOwnedEngineSync();
    }
    _syncAppearanceSnapshot();
    _maybePrewarmLiquidGlassShader();
    _attachEngineNotifier(_activeEngine);
  }

  @override
  void didUpdateWidget(covariant GeekLedgerApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      _attachEngineNotifier(_activeEngine);
    }
    if (widget.monetSeedArgb != oldWidget.monetSeedArgb) {
      _monetSeedArgb = widget.monetSeedArgb ??
          MobilePlatformBridge.getMonetSeedColorSync();
    }
    _syncAppearanceSnapshot();
    _maybePrewarmLiquidGlassShader();
  }

  void _initOwnedEngineSync() {
    try {
      final storagePath = MobilePlatformBridge.getStorageFilePathSync();
      final engine = FlutterLedgerEngine(storageFilePath: storagePath);
      final currentYm = getLocalTodayDateStr().substring(0, 7);
      engine.ensureAutoRolloverForMonth(currentYm);
      _ownedEngine = engine;
    } catch (e) {
      _initError = e.toString();
    }
  }

  void _syncAppearanceSnapshot() {
    final engine = _activeEngine;
    _lastThemePref = engine?.themeModePreference ?? 'system';
    _lastUseMonet = engine?.useMonetColor ?? true;
    _lastUiStyle = engine?.uiStylePreference ?? kUiStyleMaterial;
    _lastNavScrollBehavior =
        engine?.navScrollBehaviorPreference ?? kNavScrollCompact;
    _lastGlassEffect =
        engine?.cupertinoGlassEffectPreference ?? kGlassEffectShader;
    _lastAppBarVariant =
        engine?.cupertinoAppBarVariantPreference ?? kAppBarVariantFloating;
  }

  void _maybePrewarmLiquidGlassShader() {
    if (_lastUiStyle == kUiStyleCupertino &&
        _lastGlassEffect == kGlassEffectShader) {
      MorphLiquidGlassShader.prewarm();
    }
  }

  void _onEngineChangedForAppearance() {
    final engine = _activeEngine;
    if (!mounted || engine == null) return;
    final nextTheme = engine.themeModePreference;
    final nextMonet = engine.useMonetColor;
    final nextUiStyle = engine.uiStylePreference;
    final nextNavScroll = engine.navScrollBehaviorPreference;
    final nextGlassEffect = engine.cupertinoGlassEffectPreference;
    final nextAppBarVariant = engine.cupertinoAppBarVariantPreference;
    if (nextTheme != _lastThemePref ||
        nextMonet != _lastUseMonet ||
        nextUiStyle != _lastUiStyle ||
        nextNavScroll != _lastNavScrollBehavior ||
        nextGlassEffect != _lastGlassEffect ||
        nextAppBarVariant != _lastAppBarVariant) {
      _lastThemePref = nextTheme;
      _lastUseMonet = nextMonet;
      _lastUiStyle = nextUiStyle;
      _lastNavScrollBehavior = nextNavScroll;
      _lastGlassEffect = nextGlassEffect;
      _lastAppBarVariant = nextAppBarVariant;
      _maybePrewarmLiquidGlassShader();
      setState(() {});
    }
  }

  void _attachEngineNotifier(FlutterLedgerEngine? engine) {
    if (_engineNotifier?.engine == engine) return;
    _engineNotifier?.removeListener(_onEngineChangedForAppearance);
    _engineNotifier?.dispose();
    _engineNotifier = engine == null ? null : EngineChangeNotifier(engine);
    _engineNotifier?.addListener(_onEngineChangedForAppearance);
  }

  void _refreshMonetColor() {
    if (widget.monetSeedArgb != null) return;
    final monetArgb = MobilePlatformBridge.getMonetSeedColorSync();
    if (mounted && monetArgb != _monetSeedArgb) {
      setState(() => _monetSeedArgb = monetArgb);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshMonetColor();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _activeEngine?.saveToDisk();
    }
  }

  @override
  void dispose() {
    _engineNotifier?.removeListener(_onEngineChangedForAppearance);
    _engineNotifier?.dispose();
    if (_ownedEngine != null) {
      _ownedEngine!.dispose();
    } else {
      widget.engine?.saveToDisk();
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  ThemeMode _resolveThemeMode() {
    final pref = _activeEngine?.themeModePreference ?? 'system';
    switch (pref) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'system':
      default:
        return ThemeMode.system;
    }
  }

  void _ensureCachedThemes({
    required String uiStyle,
    required bool useMonet,
    required int? monetSeedArgb,
    required String navScrollBehavior,
    required String cupertinoGlassEffect,
    required String cupertinoAppBarVariant,
  }) {
    final key =
        '$uiStyle|$useMonet|$monetSeedArgb|$navScrollBehavior|$cupertinoGlassEffect|$cupertinoAppBarVariant';
    if (_cachedThemeKey == key &&
        _cachedLightTheme != null &&
        _cachedDarkTheme != null) {
      return;
    }
    _cachedThemeKey = key;
    _cachedLightTheme = buildLedgerTheme(
      brightness: Brightness.light,
      uiStyle: uiStyle,
      useMonet: useMonet,
      monetSeedArgb: monetSeedArgb,
      navScrollBehavior: navScrollBehavior,
      cupertinoGlassEffect: cupertinoGlassEffect,
      cupertinoAppBarVariant: cupertinoAppBarVariant,
    );
    _cachedDarkTheme = buildLedgerTheme(
      brightness: Brightness.dark,
      uiStyle: uiStyle,
      useMonet: useMonet,
      monetSeedArgb: monetSeedArgb,
      navScrollBehavior: navScrollBehavior,
      cupertinoGlassEffect: cupertinoGlassEffect,
      cupertinoAppBarVariant: cupertinoAppBarVariant,
    );
  }

  @override
  Widget build(BuildContext context) {
    final engine = _activeEngine;
    final uiStyle = engine?.uiStylePreference ?? kUiStyleMaterial;
    final useMonet = engine?.useMonetColor ?? true;
    final navScrollBehavior =
        engine?.navScrollBehaviorPreference ?? kNavScrollCompact;
    final cupertinoGlassEffect =
        engine?.cupertinoGlassEffectPreference ?? kGlassEffectShader;
    final cupertinoAppBarVariant =
        engine?.cupertinoAppBarVariantPreference ?? kAppBarVariantFloating;
    final effectiveMonet = widget.monetSeedArgb ?? _monetSeedArgb;
    _ensureCachedThemes(
      uiStyle: uiStyle,
      useMonet: useMonet,
      monetSeedArgb: effectiveMonet,
      navScrollBehavior: navScrollBehavior,
      cupertinoGlassEffect: cupertinoGlassEffect,
      cupertinoAppBarVariant: cupertinoAppBarVariant,
    );
    final themeMode = _resolveThemeMode();

    return MaterialApp(
      title: 'Geek Ledger',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: _cachedLightTheme,
      darkTheme: _cachedDarkTheme,
      home: _initError != null
          ? Scaffold(
              appBar: const MorphAppBar(title: Text('初始化失败')),
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SelectableText(
                    'Rust Core FFI 初始化失败：\n$_initError',
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              ),
            )
          : LedgerHomeScreen(
              engine: engine!,
              monetSeedArgb: widget.monetSeedArgb ?? _monetSeedArgb,
              onAppearanceChanged: () {
                _syncAppearanceSnapshot();
                _maybePrewarmLiquidGlassShader();
                if (mounted) setState(() {});
              },
              onPickBackupFile: widget.onPickBackupFile,
              onSaveBackupFile: widget.onSaveBackupFile,
            ),
    );
  }
}

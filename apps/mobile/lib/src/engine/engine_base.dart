part of '../ledger_engine.dart';

abstract class _LedgerEngineBase {
  static const String _legacyDefaultNodeId = 'mobile-flutter';
  static const String defaultServerUrl = 'http://127.0.0.1:3456';

  _LedgerEngineBase({
    RustCoreBridge? bridge,
    String? nodeId,
    String serverUrl = defaultServerUrl,
    String serverApiKey = '',
    JsonHttpPost? httpPost,
    String? storageFilePath,
  })  : _bridge = bridge ?? RustCoreBridge.instance(),
        _httpPost = httpPost ?? _defaultJsonHttpPost,
        _storageFilePath = storageFilePath,
        _hasExplicitNodeId = nodeId != null && nodeId.trim().isNotEmpty,
        hlc = HybridLogicalClock(
          nodeId: (nodeId != null && nodeId.trim().isNotEmpty)
              ? nodeId.trim()
              : 'mobile-${_randomHex(4)}',
          bridge: bridge ?? RustCoreBridge.instance(),
        ) {
    this.serverUrl = serverUrl;
    this.serverApiKey = serverApiKey.trim();
  }

  final RustCoreBridge _bridge;
  final JsonHttpPost _httpPost;
  final String? _storageFilePath;
  final bool _hasExplicitNodeId;
  final HybridLogicalClock hlc;
  bool _suppressPersist = false;
  final Set<void Function()> _listeners = <void Function()>{};
  Timer? _persistDebounceTimer;
  Future<void>? _activePersistFuture;
  int _persistGeneration = 0;
  int _persistedGeneration = 0;
  bool _isDisposed = false;
  int _batchDepth = 0;
  bool _batchDirty = false;
  int _stateVersion = 0;
  int _cachedMonthlyVersion = -1;
  final Map<String, List<Map<String, dynamic>>> _monthlyStatusCache =
      <String, List<Map<String, dynamic>>>{};
  int _cachedOverviewMetricsVersion = -1;
  final Map<String, Map<String, dynamic>> _overviewMetricsCache =
      <String, Map<String, dynamic>>{};
  int _cachedRecentTxVersion = -1;
  List<Map<String, dynamic>>? _cachedSortedActiveTxs;

  void _clearReadCaches() {
    _monthlyStatusCache.clear();
    _overviewMetricsCache.clear();
    _cachedSortedActiveTxs = null;
    _cachedMonthlyVersion = -1;
    _cachedOverviewMetricsVersion = -1;
    _cachedRecentTxVersion = -1;
  }

  List<Map<String, dynamic>> budgetPools = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> monthlyBudgets = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> projectTags = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> transactions = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> recurringRules = <Map<String, dynamic>>[];
  Map<String, String> settings = <String, String>{};
  List<Map<String, dynamic>> syncOplog = <Map<String, dynamic>>[];

  String serverUrl = defaultServerUrl;
  String serverApiKey = '';
  String? serverEpochId;
  bool serverResetDetected = false;
  bool isOfflineMode = false;
  bool isSyncing = false;
  String? lastSyncAt;
  String? lastSyncError;
  int syncedOplogCount = 0;
  List<Map<String, dynamic>> conflicts = <Map<String, dynamic>>[];
  /// Month-scoped dismissed recurring rule keys in format `"YYYY-MM:<ruleId>"`.
  Set<String> dismissedRecurringKeys = <String>{};

  int _txSeq = 0;
  int _itemSeq = 0;
  int _monthlyBudgetSeq = 0;
  int _recurringSeq = 0;

  int get stateVersion => _stateVersion;

  int get pendingSyncCount => math.max(0, syncOplog.length - syncedOplogCount);

  List<Map<String, dynamic>> get pendingConflicts =>
      conflicts.where((c) => c['status'] == 'PENDING').toList();

  String get themeModePreference => settings['theme_mode'] ?? 'system';

  bool get useMonetColor => settings['use_monet_color'] != 'false';

  String get uiStylePreference =>
      settings['ui_style'] == 'cupertino' ? 'cupertino' : 'material';

  String get navScrollBehaviorPreference {
    final raw = settings['nav_scroll_behavior'];
    if (raw == 'none' || raw == 'compact' || raw == 'hide') {
      return raw!;
    }
    return 'compact';
  }

  String get cupertinoGlassEffectPreference =>
      settings['cupertino_glass_effect'] == 'blur' ? 'blur' : 'shader';

  String get cupertinoAppBarVariantPreference =>
      settings['cupertino_app_bar_variant'] == 'classic'
          ? 'classic'
          : 'floating';

  void addListener(void Function() listener) {
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void notifyListeners() {
    _stateVersion += 1;
    _clearReadCaches();
    for (final listener in _listeners.toList()) {
      listener();
    }
  }

  void saveToDisk();
  void scheduleSave();

  /// Coalesces multiple consecutive state mutations into a single listener notification
  /// and disk persistence cycle while still clearing derived caches immediately.
  void runBatch(void Function() action) {
    _batchDepth += 1;
    try {
      action();
    } finally {
      _batchDepth -= 1;
      if (_batchDepth == 0 && _batchDirty) {
        _batchDirty = false;
        scheduleSave();
      }
    }
  }
  void _recomputeSeqWatermarks();
  int compactSyncedOplog({int retainRecentSynced = defaultRetainSyncedOplogs});
  Map<String, dynamic> exportFullSyncBundle();
  Map<String, int> importFullSyncBundle(Map<String, dynamic> rawMap);
  void _applyAcceptedOp(Map<String, dynamic> op);

  /// Resets engine state back to the clean `default_seed_2026_11` snapshot.
  void resetToDefaultSeed() {
    budgetPools = _cloneListOfMaps(_seedBudgetPools);
    monthlyBudgets = _cloneListOfMaps(_seedMonthlyBudgets202611);
    projectTags = _cloneListOfMaps(_seedProjectTags);
    recurringRules = _cloneListOfMaps(_seedRecurringRules);
    transactions = <Map<String, dynamic>>[];
    syncOplog = <Map<String, dynamic>>[];
    conflicts = <Map<String, dynamic>>[];
    dismissedRecurringKeys = <String>{};
    isOfflineMode = false;
    isSyncing = false;
    serverEpochId = null;
    serverResetDetected = false;
    lastSyncAt = null;
    lastSyncError = null;
    syncedOplogCount = 0;
    settings = <String, String>{};
    _txSeq = 0;
    _itemSeq = 0;
    _monthlyBudgetSeq = 4;
    _recurringSeq = 1;
    saveToDisk();
    notifyListeners();
  }

  /// Resets engine state to a completely empty personal ledger with zero initial default data.
  void resetToCleanState({bool preserveAppearance = false}) {
    final prevThemeMode = settings['theme_mode'];
    final prevUseMonet = settings['use_monet_color'];
    final prevUiStyle = settings['ui_style'];
    final prevNavScrollBehavior = settings['nav_scroll_behavior'];
    final prevGlassEffect = settings['cupertino_glass_effect'];
    final prevAppBarVariant = settings['cupertino_app_bar_variant'];
    budgetPools = <Map<String, dynamic>>[];
    monthlyBudgets = <Map<String, dynamic>>[];
    projectTags = <Map<String, dynamic>>[];
    recurringRules = <Map<String, dynamic>>[];
    transactions = <Map<String, dynamic>>[];
    syncOplog = <Map<String, dynamic>>[];
    conflicts = <Map<String, dynamic>>[];
    dismissedRecurringKeys = <String>{};
    isOfflineMode = false;
    isSyncing = false;
    serverEpochId = null;
    serverResetDetected = false;
    lastSyncAt = null;
    lastSyncError = null;
    syncedOplogCount = 0;
    settings = <String, String>{
      'theme_mode': preserveAppearance && prevThemeMode != null
          ? prevThemeMode
          : 'system',
      'use_monet_color': preserveAppearance && prevUseMonet != null
          ? prevUseMonet
          : 'true',
      'ui_style': preserveAppearance && prevUiStyle != null
          ? prevUiStyle
          : 'material',
      'nav_scroll_behavior':
          preserveAppearance && prevNavScrollBehavior != null
              ? prevNavScrollBehavior
              : 'compact',
      'cupertino_glass_effect': preserveAppearance && prevGlassEffect != null
          ? prevGlassEffect
          : 'shader',
      'cupertino_app_bar_variant':
          preserveAppearance && prevAppBarVariant != null
              ? prevAppBarVariant
              : 'floating',
    };
    _txSeq = 0;
    _itemSeq = 0;
    _monthlyBudgetSeq = 0;
    _recurringSeq = 0;
    saveToDisk();
    notifyListeners();
  }

  String _nextTxId() {
    _txSeq += 1;
    final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    return 'tx_${ts}_${_txSeq}_${_randomHex(4)}';
  }

  String _nowIso() => DateTime.now().toUtc().toIso8601String();

  void _appendOpLog(
    String entityType,
    String entityId,
    String opType,
    Object payload, [
    String? customHlc,
  ]) {
    final hlcTs = customHlc ?? hlc.now();
    syncOplog.add(<String, dynamic>{
      'hlc': hlcTs,
      'node_id': hlc.nodeId,
      'entity_type': entityType,
      'entity_id': entityId,
      'op_type': opType,
      'payload_json': jsonEncode(payload),
      'created_at': _nowIso(),
    });
    scheduleSave();
  }

  void _assertConservationLaw(Map<String, dynamic> txAgg) {
    final header = txAgg['header'] as Map<String, dynamic>;
    final items = txAgg['items'] as List<dynamic>;
    if (header['tx_type'] == 'EXPENSE') {
      final grossCents = _FixedMath.toCents(_bridge, header['total_gross'] as Object);
      final discCents = _FixedMath.toCents(_bridge, (header['discount'] as Object?) ?? '0.00');
      final netCents = _FixedMath.toCents(_bridge, header['total_net'] as Object);
      if (grossCents - discCents != netCents) {
        throw StateError(
          'Header conservation law violated: gross (${header['total_gross']}) - discount (${header['discount']}) != net (${header['total_net']})',
        );
      }
      if (items.isNotEmpty) {
        final sumGross = _bridge.sumCny(
          items
              .map((it) => (it as Map<String, dynamic>)['item_gross'] as Object)
              .toList(),
        );
        final sumDisc = _bridge.sumCny(
          items
              .map((it) => ((it as Map<String, dynamic>)['allocated_discount'] as Object?) ?? '0.00')
              .toList(),
        );
        final sumNet = _bridge.sumCny(
          items
              .map((it) => (it as Map<String, dynamic>)['item_net'] as Object)
              .toList(),
        );
        if (!_bridge.equalsCny(sumGross, header['total_gross'] as Object) ||
            !_bridge.equalsCny(sumDisc, (header['discount'] as Object?) ?? '0.00') ||
            !_bridge.equalsCny(sumNet, header['total_net'] as Object)) {
          throw StateError(
            'Conservation law violated: header=(${header['total_gross']}, ${header['discount']}, ${header['total_net']}), '
            'items=($sumGross, $sumDisc, $sumNet)',
          );
        }
      }
    }
  }

  String _asMoney(dynamic v, [String fallback = '0.00']) {
    if (v == null) return fallback;
    if (v is String && v.trim().isEmpty) return fallback;
    try {
      return _bridge.formatCny(v as Object);
    } catch (_) {
      return fallback;
    }
  }

  String? _asNullableMoney(dynamic v) {
    if (v == null) return null;
    if (v is String && v.trim().isEmpty) return null;
    try {
      return _bridge.formatCny(v as Object);
    } catch (_) {
      return null;
    }
  }
}

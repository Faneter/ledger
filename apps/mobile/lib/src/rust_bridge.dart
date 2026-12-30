import 'rust_bridge_transport_io.dart'
    if (dart.library.js_interop) 'rust_bridge_transport_web.dart';
import 'rust_core_exception.dart';

export 'rust_core_exception.dart';

/// FFI bridge to the compiled `packages/core-rs` native library (`ffigen` bindings).
/// Uses a pure-Dart preview stub when compiled for Flutter Web Widget Previews.
class RustCoreBridge {
  RustCoreBridge._(this._transport);

  static RustCoreBridge? _shared;

  final RustCoreTransport _transport;

  /// Returns a cached singleton instance loaded from the default native library path.
  static RustCoreBridge instance({String? libraryPath}) {
    if (libraryPath != null) {
      return RustCoreBridge._(RustCoreTransport.open(libraryPath));
    }
    return _shared ??= RustCoreBridge._(RustCoreTransport.shared());
  }

  /// Synchronously invokes a Rust Core operation.
  dynamic invokeRaw(Map<String, dynamic> payload) =>
      _transport.invokeRaw(payload);

  Map<String, dynamic> _invokeMap(Map<String, dynamic> payload) {
    final data = invokeRaw(payload);
    if (data is! Map) {
      throw RustCoreException(
        'Expected JSON object response, got ${data.runtimeType}',
        payload['op'] as String?,
      );
    }
    return Map<String, dynamic>.from(data);
  }

  List<Map<String, dynamic>> _invokeListOfMaps(Map<String, dynamic> payload) {
    final data = invokeRaw(payload);
    if (data is! List) {
      throw RustCoreException(
        'Expected JSON array response, got ${data.runtimeType}',
        payload['op'] as String?,
      );
    }
    return data
        .map((item) => Map<String, dynamic>.from(item as Map<dynamic, dynamic>))
        .toList();
  }

  // --------------------------------------------------------------------------
  // Money & Formatting Operations
  // --------------------------------------------------------------------------

  String roundCny(Object value) => invokeRaw(<String, dynamic>{
        'op': 'round_cny',
        'value': value.toString(),
      }) as String;

  String formatCny(Object value) => invokeRaw(<String, dynamic>{
        'op': 'format_cny',
        'value': value.toString(),
      }) as String;

  String roundRate(Object value) => invokeRaw(<String, dynamic>{
        'op': 'round_rate',
        'value': value.toString(),
      }) as String;

  String formatRate(Object value) => invokeRaw(<String, dynamic>{
        'op': 'format_rate',
        'value': value.toString(),
      }) as String;

  String sumCny(List<Object> values) => invokeRaw(<String, dynamic>{
        'op': 'sum_cny',
        'values': values.map((v) => v.toString()).toList(),
      }) as String;

  bool equalsCny(Object a, Object b) => invokeRaw(<String, dynamic>{
        'op': 'equals_cny',
        'a': a.toString(),
        'b': b.toString(),
      }) as bool;

  // --------------------------------------------------------------------------
  // DSL Parser & Math Evaluator
  // --------------------------------------------------------------------------

  Map<String, dynamic> evaluateMathFormula(String expr) =>
      _invokeMap(<String, dynamic>{
        'op': 'evaluate_math_formula',
        'expr': expr,
      });

  Map<String, dynamic> parseQuickInputDsl(
    String rawText, {
    List<Map<String, dynamic>>? categories,
    List<Map<String, dynamic>>? projectTags,
    List<Map<String, dynamic>>? budgetPools,
    Map<String, dynamic>? fxConfig,
  }) {
    final context = <String, dynamic>{
      if (categories != null) 'categories': categories,
      if (projectTags != null) 'projectTags': projectTags,
      if (budgetPools != null) 'budgetPools': budgetPools,
      if (fxConfig != null) 'fxConfig': fxConfig,
    };
    return _invokeMap(<String, dynamic>{
      'op': 'parse_quick_input_dsl',
      'rawText': rawText,
      if (context.isNotEmpty) 'context': context,
    });
  }

  // --------------------------------------------------------------------------
  // Allocation Operations
  // --------------------------------------------------------------------------

  List<Map<String, dynamic>> allocateSplitDiscounts({
    required List<Map<String, dynamic>> items,
    required Object totalNetPaid,
    String mode = 'PROPORTIONAL',
    List<Object>? manualNets,
  }) =>
      _invokeListOfMaps(<String, dynamic>{
        'op': 'allocate_split_discounts',
        'items': items,
        'totalNetPaid': totalNetPaid.toString(),
        'mode': mode,
        if (manualNets != null)
          'manualNets': manualNets.map((v) => v.toString()).toList(),
      });

  Map<String, dynamic> computeOrderAllocation({
    required List<Map<String, dynamic>> items,
    required Object cashActuallyPaid,
    String mode = 'PROPORTIONAL',
    List<Object>? manualNets,
  }) =>
      _invokeMap(<String, dynamic>{
        'op': 'compute_order_allocation',
        'items': items,
        'cashActuallyPaid': cashActuallyPaid.toString(),
        'mode': mode,
        if (manualNets != null)
          'manualNets': manualNets.map((v) => v.toString()).toList(),
      });

  // --------------------------------------------------------------------------
  // Mastercard FX Lifecycle
  // --------------------------------------------------------------------------

  Map<String, dynamic> processMastercardFxLifecycle({
    required Object foreignAmount,
    required Object holdAmountCny,
    Object? settledAmountCny,
    Object? holdRatio,
    Object? cashbackRate,
    Object? monthlyRemainingCapCny,
  }) =>
      _invokeMap(<String, dynamic>{
        'op': 'process_mastercard_fx_lifecycle',
        'foreignAmount': foreignAmount.toString(),
        'holdAmountCny': holdAmountCny.toString(),
        if (settledAmountCny != null)
          'settledAmountCny': settledAmountCny.toString(),
        if (holdRatio != null) 'holdRatio': holdRatio.toString(),
        if (cashbackRate != null) 'cashbackRate': cashbackRate.toString(),
        if (monthlyRemainingCapCny != null)
          'monthlyRemainingCapCny': monthlyRemainingCapCny.toString(),
      });

  // --------------------------------------------------------------------------
  // HLC & Sync OpLog LWW Merge
  // --------------------------------------------------------------------------

  Map<String, dynamic> hlcParse(String hlc) => _invokeMap(<String, dynamic>{
        'op': 'hlc_parse',
        'hlc': hlc,
      });

  int hlcCompare(String a, String b) => (invokeRaw(<String, dynamic>{
        'op': 'hlc_compare',
        'a': a,
        'b': b,
      }) as num)
          .toInt();

  Map<String, dynamic> hlcNow({
    required String nodeId,
    required int lastPhysicalTimeMs,
    required int counter,
    required int physicalTimeMs,
  }) =>
      _invokeMap(<String, dynamic>{
        'op': 'hlc_now',
        'nodeId': nodeId,
        'lastPhysicalTimeMs': lastPhysicalTimeMs,
        'counter': counter,
        'physicalTimeMs': physicalTimeMs,
      });

  Map<String, dynamic> hlcReceive({
    required String nodeId,
    required int lastPhysicalTimeMs,
    required int counter,
    required String remoteHlc,
    required int physicalTimeMs,
  }) =>
      _invokeMap(<String, dynamic>{
        'op': 'hlc_receive',
        'nodeId': nodeId,
        'lastPhysicalTimeMs': lastPhysicalTimeMs,
        'counter': counter,
        'remoteHlc': remoteHlc,
        'physicalTimeMs': physicalTimeMs,
      });

  Map<String, dynamic> mergeOplogEntries({
    required List<Map<String, dynamic>> existingOps,
    required List<Map<String, dynamic>> incomingOps,
    String? nowIso,
  }) =>
      _invokeMap(<String, dynamic>{
        'op': 'merge_oplog_entries',
        'existingOps': existingOps,
        'incomingOps': incomingOps,
        if (nowIso != null) 'nowIso': nowIso,
      });
}

/// Monotonic Hybrid Logical Clock backed by the shared Rust Core Engine.
class HybridLogicalClock {
  HybridLogicalClock({
    required String nodeId,
    RustCoreBridge? bridge,
    int initialLastPhysicalTimeMs = 0,
    int initialCounter = 0,
  })  : _nodeId = nodeId,
        _bridge = bridge ?? RustCoreBridge.instance(),
        _lastPhysicalTimeMs = initialLastPhysicalTimeMs,
        _counter = initialCounter;

  String _nodeId;
  final RustCoreBridge _bridge;
  int _lastPhysicalTimeMs;
  int _counter;

  String get nodeId => _nodeId;
  int get lastPhysicalTimeMs => _lastPhysicalTimeMs;
  int get counter => _counter;

  /// Updates the local HLC node identifier (e.g., when restoring a persisted install ID).
  void updateNodeId(String nextNodeId) {
    final trimmed = nextNodeId.trim();
    if (trimmed.isNotEmpty) {
      _nodeId = trimmed;
    }
  }

  /// Restores persisted HLC watermark monotonicity across cold starts after oplog compaction.
  void restoreWatermark({
    required int lastPhysicalTimeMs,
    required int counter,
  }) {
    if (lastPhysicalTimeMs > _lastPhysicalTimeMs) {
      _lastPhysicalTimeMs = lastPhysicalTimeMs;
      _counter = counter;
    } else if (lastPhysicalTimeMs == _lastPhysicalTimeMs &&
        counter > _counter) {
      _counter = counter;
    }
  }

  String now([int? physicalTimeMs]) {
    final pt = physicalTimeMs ?? DateTime.now().millisecondsSinceEpoch;
    final res = _bridge.hlcNow(
      nodeId: _nodeId,
      lastPhysicalTimeMs: _lastPhysicalTimeMs,
      counter: _counter,
      physicalTimeMs: pt,
    );
    _lastPhysicalTimeMs = (res['lastPhysicalTimeMs'] as num).toInt();
    _counter = (res['counter'] as num).toInt();
    return res['hlc'] as String;
  }

  String receive(String remoteHlc, [int? physicalTimeMs]) {
    final pt = physicalTimeMs ?? DateTime.now().millisecondsSinceEpoch;
    final res = _bridge.hlcReceive(
      nodeId: _nodeId,
      lastPhysicalTimeMs: _lastPhysicalTimeMs,
      counter: _counter,
      remoteHlc: remoteHlc,
      physicalTimeMs: pt,
    );
    _lastPhysicalTimeMs = (res['lastPhysicalTimeMs'] as num).toInt();
    _counter = (res['counter'] as num).toInt();
    return res['hlc'] as String;
  }
}

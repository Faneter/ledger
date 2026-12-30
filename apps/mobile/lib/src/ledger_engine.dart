import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'engine/engine_platform_io.dart'
    if (dart.library.js_interop) 'engine/engine_platform_web.dart'
    as platform_io;
import 'engine/sync_http_exception.dart';
import 'rust_bridge.dart';

export 'engine/sync_http_exception.dart';

part 'engine/engine_helpers.dart';
part 'engine/engine_seed.dart';
part 'engine/engine_base.dart';
part 'engine/engine_dsl_transactions.dart';
part 'engine/engine_tx_mutations.dart';
part 'engine/engine_budgets.dart';
part 'engine/engine_rules_projects.dart';
part 'engine/engine_persistence.dart';
part 'engine/engine_sync.dart';
part 'engine/engine_backup.dart';

typedef JsonHttpPost = Future<Map<String, dynamic>> Function(
  Uri uri,
  Map<String, dynamic> body, {
  Map<String, String>? headers,
});

/// Returns today's date string (`YYYY-MM-DD`) in local timezone.
String getLocalTodayDateStr([DateTime? now]) {
  final d = now ?? DateTime.now();
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$y-$m-$day';
}

/// Normalizes and validates a `YYYY-MM-DD` (zero-padded) calendar date string.
/// Returns `null` for null/empty strings. Throws [ArgumentError] on invalid format/date.
String? normalizeStrictIsoDate(String? raw, {bool throwOnInvalid = true}) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final match = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(trimmed);
  if (match == null) {
    if (throwOnInvalid) {
      throw ArgumentError('日期格式无效，应为 YYYY-MM-DD：$trimmed');
    }
    return null;
  }
  final y = int.parse(match.group(1)!);
  final m = int.parse(match.group(2)!);
  final d = int.parse(match.group(3)!);
  if (m < 1 || m > 12) {
    if (throwOnInvalid) throw ArgumentError('日期月份无效：$trimmed');
    return null;
  }
  final maxDay = DateTime(y, m + 1, 0).day;
  if (d < 1 || d > maxDay) {
    if (throwOnInvalid) throw ArgumentError('日期天数无效：$trimmed');
    return null;
  }
  return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
}

/// Stateful Flutter/Dart offline ledger engine (v2: pure CNY, category-free,
/// unified `discount`, dynamic derived rollover), delegating core domain math
/// to Rust Core Engine (`packages/core-rs`) over `dart:ffi`.
class FlutterLedgerEngine extends _LedgerEngineBase
    with
        _LedgerEnginePersistenceMixin,
        _LedgerEngineBackupMixin,
        _LedgerEngineSyncMixin,
        _LedgerEngineBudgetsMixin,
        _LedgerEngineDslTransactionsMixin,
        _LedgerEngineTxMutationsMixin,
        _LedgerEngineRulesProjectsMixin {
  FlutterLedgerEngine({
    super.bridge,
    super.nodeId,
    super.serverUrl,
    super.serverApiKey,
    super.httpPost,
    super.storageFilePath,
    bool seedDemoData = false,
  }) {
    _suppressPersist = true;
    try {
      if (seedDemoData) {
        resetToDefaultSeed();
      } else {
        resetToCleanState();
      }
      _loadFromDisk();
    } finally {
      _suppressPersist = false;
    }
  }
}

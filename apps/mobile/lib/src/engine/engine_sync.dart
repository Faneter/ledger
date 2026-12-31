part of '../ledger_engine.dart';

const int defaultRetainSyncedOplogs = 200;

mixin _LedgerEngineSyncMixin on _LedgerEngineBase {
  /// Compacts already-synced oplog entries beyond [retainRecentSynced],
  /// keeping all pending unsynced ops intact and adjusting [syncedOplogCount].
  @override
  int compactSyncedOplog({int retainRecentSynced = defaultRetainSyncedOplogs}) {
    final keep = retainRecentSynced < 0 ? 0 : retainRecentSynced;
    final syncedLen = syncedOplogCount.clamp(0, syncOplog.length);
    if (syncedLen <= keep) return 0;
    final dropCount = syncedLen - keep;
    syncOplog.removeRange(0, dropCount);
    syncedOplogCount = syncedLen - dropCount;
    return dropCount;
  }
  List<Map<String, dynamic>> _sanitizeIncomingOps(
    List<Map<String, dynamic>> ops,
  ) {
    final safe = <Map<String, dynamic>>[];
    for (final raw in ops) {
      final et = raw['entity_type'];
      if (et == 'CATEGORY' ||
          et == 'VOUCHER' ||
          et == 'ACCOUNT' ||
          et == 'FIXED_ASSET') {
        continue;
      }
      if (et == 'TRANSACTION' && raw['op_type'] != 'DELETE') {
        try {
          final decoded = jsonDecode(raw['payload_json'] as String);
          if (decoded is Map) {
            final header = decoded['header'] is Map
                ? Map<String, dynamic>.from(decoded['header'] as Map)
                : null;
            final txType = header?['tx_type'];
            if (header != null && txType != 'EXPENSE' && txType != 'INCOME') {
              continue;
            }
            if (header != null) {
              if (!header.containsKey('discount') ||
                  header.containsKey('platform_discount')) {
                final g = _FixedMath.toCents(
                  _bridge,
                  (header['total_gross'] as Object?) ?? '0.00',
                );
                final n = _FixedMath.toCents(
                  _bridge,
                  (header['total_net'] as Object?) ?? '0.00',
                );
                header['discount'] = _FixedMath.fromCents(g - n);
              }
              header.remove('applied_voucher_id');
              header.remove('platform_discount');
              header.remove('payment_discount');
              header.remove('original_currency');
              header.remove('original_amount');
              header.remove('exchange_rate');
              header.remove('settlement_status');
              header.remove('hold_amount_cny');
              header.remove('fx_cashback_rate');
              header.remove('settled_at');
              final clone = Map<String, dynamic>.from(raw);
              final nextPayload = Map<String, dynamic>.from(decoded);
              nextPayload['header'] = header;
              clone['payload_json'] = jsonEncode(nextPayload);
              safe.add(clone);
              continue;
            }
          }
        } catch (_) {}
      }
      safe.add(raw);
    }
    return safe;
  }

  Map<String, dynamic> processSync(List<Map<String, dynamic>> incomingOps) {
    final sanitizedIncoming = _sanitizeIncomingOps(incomingOps);
    final res = _bridge.mergeOplogEntries(
      existingOps: syncOplog,
      incomingOps: sanitizedIncoming,
      nowIso: _nowIso(),
    );
    final mergedRaw = res['mergedOps'] as List<dynamic>;
    final winnersRaw = res['winningEntities'] as Map<dynamic, dynamic>;
    syncOplog = mergedRaw
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();

    final incomingHlcs = sanitizedIncoming
        .map((o) => (o['hlc'] ?? o['hlc_ts']) as String)
        .toSet();
    final accepted = winnersRaw.values
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .where((op) => incomingHlcs.contains((op['hlc'] ?? op['hlc_ts']) as String))
        .toList()
      ..sort(
        (a, b) => ((a['hlc'] ?? a['hlc_ts']) as String)
            .compareTo((b['hlc'] ?? b['hlc_ts']) as String),
      );

    for (final op in accepted) {
      hlc.receive((op['hlc'] ?? op['hlc_ts']) as String);
      _applyAcceptedOp(op);
    }
    return <String, dynamic>{
      'acceptedCount': accepted.length,
      'totalOplogCount': syncOplog.length,
    };
  }

  @override
  void _applyAcceptedOp(Map<String, dynamic> op) {
    final entityType = op['entity_type'] as String;
    final entityId = op['entity_id'] as String;
    final opType = op['op_type'] as String;
    final payload =
        jsonDecode(op['payload_json'] as String) as Map<String, dynamic>;

    switch (entityType) {
      case 'TRANSACTION':
        if (opType == 'DELETE') {
          final idx = transactions.indexWhere(
            (t) => (t['header'] as Map<String, dynamic>)['id'] == entityId,
          );
          if (idx != -1) {
            (transactions[idx]['header'] as Map<String, dynamic>)['is_deleted'] =
                true;
          }
        } else {
          final header = payload['header'] as Map<String, dynamic>?;
          final txType = header?['tx_type'];
          if (header != null && txType != 'EXPENSE' && txType != 'INCOME') {
            break;
          }
          payload.remove('base_hlc');
          header?.remove('applied_voucher_id');
          header?.remove('base_hlc');
          if (header != null &&
              (header['updated_hlc'] == null ||
                  header['updated_hlc'].toString().isEmpty)) {
            final opHlc = (op['hlc'] ?? op['hlc_ts']) as String?;
            if (opHlc != null && opHlc.isNotEmpty) {
              header['updated_hlc'] = opHlc;
            }
          }
          final idx = transactions.indexWhere(
            (t) => (t['header'] as Map<String, dynamic>)['id'] == entityId,
          );
          if (idx != -1) {
            transactions[idx] = payload;
          } else {
            transactions.add(payload);
          }
        }
        break;
      case 'CATEGORY':
      case 'VOUCHER':
      case 'ACCOUNT':
      case 'FIXED_ASSET':
        break;
      case 'MONTHLY_BUDGET':
        final idx = monthlyBudgets.indexWhere(
          (b) => '${b['year_month']}:${b['pool_id']}' == entityId,
        );
        if (idx != -1) {
          monthlyBudgets[idx] = payload;
        } else {
          monthlyBudgets.add(payload);
        }
        break;
      case 'BUDGET_POOL':
        final idx = budgetPools.indexWhere((p) => p['id'] == entityId);
        if (idx != -1) {
          budgetPools[idx] = payload;
        } else {
          budgetPools.add(payload);
        }
        break;
      case 'PROJECT_TAG':
        if (opType == 'DELETE') {
          projectTags.removeWhere((t) => t['id'] == entityId);
        } else {
          final idx = projectTags.indexWhere((t) => t['id'] == entityId);
          if (idx != -1) {
            projectTags[idx] = payload;
          } else {
            projectTags.add(payload);
          }
        }
        break;
      case 'RECURRING_RULE':
        final rid = int.tryParse(entityId);
        if (opType == 'DELETE' && rid != null) {
          recurringRules.removeWhere((r) => r['id'] == rid);
        } else {
          final idx = recurringRules.indexWhere((r) => r['id'] == payload['id']);
          if (idx != -1) {
            recurringRules[idx] = payload;
          } else {
            recurringRules.add(payload);
          }
        }
        break;
      default:
        break;
    }
  }

  String _normalizedServerUrl([String? override]) {
    final raw = (override ?? serverUrl).trim().replaceAll(RegExp(r'/+$'), '');
    if (raw.isEmpty) {
      throw const FormatException('请先填写服务端同步地址');
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw FormatException('同步地址格式无效: $raw');
    }
    return raw;
  }

  Map<String, String> _buildSyncHeaders() {
    final key = serverApiKey.trim();
    return <String, String>{
      'X-Node-Id': hlc.nodeId,
      if (key.isNotEmpty) 'X-API-Key': key,
    };
  }

  /// Formats transport/auth/rate-limit sync errors into user-facing Chinese text.
  String formatSyncError(Object error) {
    if (error is SyncHttpException) {
      final code = error.errorCode?.toLowerCase() ?? '';
      final msg = error.message.toLowerCase();
      switch (error.statusCode) {
        case 401:
          return '鉴权失败 (401)：请在设置中检查或填写正确的 API Key';
        case 403:
          if (code.contains('mcp') || msg.contains('mcp')) {
            return '权限不足 (403)：当前填写的是 MCP 专用 Key，请改用主 API_KEY';
          }
          return '权限不足 (403)：服务端拒绝访问，请确认填写的是主 API_KEY';
        case 429:
          final retryHint = error.retryAfterSeconds != null
              ? '，请约 ${error.retryAfterSeconds} 秒后重试'
              : '，请稍后重试';
          if (code.contains('authentication') ||
              msg.contains('authentication')) {
            return '鉴权失败次数过多，已被服务端临时限流 (429)$retryHint';
          }
          return '请求过于频繁，触发服务端限流 (429)$retryHint';
        case 409:
          return '检测到服务端数据纪元已变更 (409)，已保护性挂起同步';
        default:
          return '服务端返回错误 (HTTP ${error.statusCode}): ${error.message}';
      }
    }
    if (error is FormatException) {
      return error.message;
    }
    return '连接服务端失败: $error';
  }

  Future<Map<String, dynamic>> syncWithServer({
    String? baseUrl,
    String? apiKey,
  }) async {
    if (isOfflineMode) {
      return <String, dynamic>{
        'success': false,
        'skipped': true,
        'message': '当前处于「仅存本地」模式，已暂停向云端同步',
      };
    }
    if (serverResetDetected) {
      return <String, dynamic>{
        'success': false,
        'serverResetDetected': true,
        'message': '检测到云端数据曾发生重置或还原，请先在同步中心确认恢复方式',
      };
    }
    if (isSyncing) {
      return <String, dynamic>{
        'success': false,
        'message': '正在同步中，请稍候...',
      };
    }

    isSyncing = true;
    lastSyncError = null;
    try {
      final targetBase = _normalizedServerUrl(baseUrl);
      if (baseUrl != null) {
        serverUrl = targetBase;
      }
      if (apiKey != null) {
        serverApiKey = apiKey.trim();
      }

      final startIdx = syncedOplogCount.clamp(0, syncOplog.length);
      final opsToPush = syncOplog.sublist(startIdx);
      final reqBody = <String, dynamic>{
        'ops': opsToPush,
        if (serverEpochId != null && serverEpochId!.isNotEmpty)
          'expectedServerEpochId': serverEpochId,
      };
      final data = await _httpPost(
        Uri.parse('$targetBase/api/sync/exchange'),
        reqBody,
        headers: _buildSyncHeaders(),
      );

      final remoteEpoch = data['serverEpochId'] as String?;
      if (serverEpochId != null &&
          remoteEpoch != null &&
          remoteEpoch != serverEpochId) {
        serverResetDetected = true;
        return <String, dynamic>{
          'success': false,
          'serverResetDetected': true,
          'message': '检测到服务端数据已被重置，已保护性挂起自动同步！请打开同步中心确认处理。',
        };
      }
      if (remoteEpoch != null && remoteEpoch.isNotEmpty) {
        serverEpochId = remoteEpoch;
      }

      if (data['serverOps'] is List) {
        for (final op in data['serverOps'] as List<dynamic>) {
          if (op is Map && op['hlc'] is String) {
            try {
              hlc.receive(op['hlc'] as String);
            } catch (_) {}
          }
        }
      }

      if (data['fullBundle'] is Map) {
        final prevSuppress = _suppressPersist;
        _suppressPersist = true;
        try {
          importFullSyncBundle(
            Map<String, dynamic>.from(
              data['fullBundle'] as Map<dynamic, dynamic>,
            ),
          );
        } finally {
          _suppressPersist = prevSuppress;
        }
      }
      if (data['conflicts'] is List) {
        conflicts = (data['conflicts'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((c) => c['conflict_type'] == 'CONCURRENT_TX_EDIT')
            .toList();
      }
      syncedOplogCount = syncOplog.length;
      compactSyncedOplog();
      lastSyncAt = _nowIso();
      lastSyncError = null;

      return <String, dynamic>{
        'success': true,
        'pushedCount': opsToPush.length,
        'appliedCount': (data['appliedCount'] as num?)?.toInt() ?? 0,
        'totalOplogCount': syncOplog.length,
        'pendingConflicts': pendingConflicts.length,
      };
    } on SyncHttpException catch (e) {
      if (e.statusCode == 409 &&
          (e.errorCode == 'SERVER_EPOCH_MISMATCH' ||
              e.responseBody?['serverResetDetected'] == true)) {
        serverResetDetected = true;
        lastSyncError = null;
        return <String, dynamic>{
          'success': false,
          'serverResetDetected': true,
          'statusCode': 409,
          if (e.responseBody?['serverEpochId'] != null)
            'remoteServerEpochId': e.responseBody!['serverEpochId'],
          'message': '检测到服务端数据已被重置 (409)，已保护性挂起自动同步！请打开同步中心确认处理。',
        };
      }
      final msg = formatSyncError(e);
      lastSyncError = msg;
      return <String, dynamic>{
        'success': false,
        'statusCode': e.statusCode,
        'error': msg,
        'message': msg,
      };
    } catch (e) {
      final msg = formatSyncError(e);
      lastSyncError = msg;
      return <String, dynamic>{
        'success': false,
        'error': msg,
        'message': msg,
      };
    } finally {
      isSyncing = false;
      saveToDisk();
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> pullFromServerReset({
    String? baseUrl,
    String? apiKey,
  }) async {
    isSyncing = true;
    lastSyncError = null;
    try {
      final targetBase = _normalizedServerUrl(baseUrl);
      if (baseUrl != null) {
        serverUrl = targetBase;
      }
      if (apiKey != null) {
        serverApiKey = apiKey.trim();
      }
      final data = await _httpPost(
        Uri.parse('$targetBase/api/sync/exchange'),
        <String, dynamic>{'ops': <dynamic>[]},
        headers: _buildSyncHeaders(),
      );
      if (data['serverEpochId'] is String) {
        serverEpochId = data['serverEpochId'] as String;
      }
      serverResetDetected = false;
      if (data['fullBundle'] is Map) {
        final prevSuppress = _suppressPersist;
        _suppressPersist = true;
        try {
          importFullSyncBundle(
            Map<String, dynamic>.from(
              data['fullBundle'] as Map<dynamic, dynamic>,
            ),
          );
        } finally {
          _suppressPersist = prevSuppress;
        }
      }
      if (data['conflicts'] is List) {
        conflicts = (data['conflicts'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((c) => c['conflict_type'] == 'CONCURRENT_TX_EDIT')
            .toList();
      }
      syncedOplogCount = syncOplog.length;
      compactSyncedOplog();
      lastSyncAt = _nowIso();
      return <String, dynamic>{
        'success': true,
        'totalOplogCount': syncOplog.length,
      };
    } catch (e) {
      lastSyncError = formatSyncError(e);
      rethrow;
    } finally {
      isSyncing = false;
      saveToDisk();
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> pushLocalBundleToServer({
    String? baseUrl,
    String? apiKey,
  }) async {
    isSyncing = true;
    lastSyncError = null;
    try {
      final targetBase = _normalizedServerUrl(baseUrl);
      if (baseUrl != null) {
        serverUrl = targetBase;
      }
      if (apiKey != null) {
        serverApiKey = apiKey.trim();
      }
      final bundle = exportFullSyncBundle();
      final res = await _httpPost(
        Uri.parse('$targetBase/api/sync/reseed'),
        <String, dynamic>{'bundle': bundle},
        headers: _buildSyncHeaders(),
      );
      serverEpochId = _asNullableStr(res['serverEpochId']);
      serverResetDetected = false;
      syncedOplogCount = syncOplog.length;
      compactSyncedOplog();
      lastSyncAt = _nowIso();
      lastSyncError = null;
      return <String, dynamic>{
        'success': true,
        'restored': res['restored'] == true,
        'oplogCount': (res['oplogCount'] as num?)?.toInt() ?? syncOplog.length,
        'transactionsCount': transactions.length,
        if (res['backupSnapshotId'] != null)
          'backupSnapshotId': res['backupSnapshotId'],
      };
    } catch (e) {
      lastSyncError = formatSyncError(e);
      rethrow;
    } finally {
      isSyncing = false;
      saveToDisk();
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> resolveConflict(
    String conflictId,
    String resolution, {
    String? baseUrl,
    String? apiKey,
  }) async {
    final targetBase = _normalizedServerUrl(baseUrl);
    if (apiKey != null) {
      serverApiKey = apiKey.trim();
    }
    try {
      final res = await _httpPost(
        Uri.parse(
          '$targetBase/api/conflicts/${Uri.encodeComponent(conflictId)}/resolve',
        ),
        <String, dynamic>{'resolution': resolution},
        headers: _buildSyncHeaders(),
      );
      if (res['conflicts'] is List) {
        conflicts = (res['conflicts'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        saveToDisk();
        notifyListeners();
      }
      return await syncWithServer(baseUrl: targetBase, apiKey: serverApiKey);
    } catch (e) {
      lastSyncError = formatSyncError(e);
      saveToDisk();
      notifyListeners();
      rethrow;
    }
  }
}

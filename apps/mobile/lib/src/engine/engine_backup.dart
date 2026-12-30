part of '../ledger_engine.dart';

mixin _LedgerEngineBackupMixin on _LedgerEngineBase {
  static String? _mergeKeywords(List<String?> sources) {
    final seen = <String>{};
    final out = <String>[];
    for (final src in sources) {
      if (src == null || src.trim().isEmpty) continue;
      for (final raw in src.split(',')) {
        final kw = raw.trim();
        if (kw.isEmpty) continue;
        final key = kw.toLowerCase();
        if (seen.add(key)) out.add(kw);
      }
    }
    return out.isEmpty ? null : out.join(',');
  }

  static String? _sanitizePoolId(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    if (trimmed == 'POOL_FUND' || trimmed == 'POOL_ASSET') return 'POOL_FLEX';
    return trimmed;
  }

  @override
  Map<String, dynamic> exportFullSyncBundle() {
    return <String, dynamic>{
      'nodeId': hlc.nodeId,
      'exportedAt': _nowIso(),
      'budgetPools': _cloneListOfMaps(budgetPools),
      'monthlyBudgets': _cloneListOfMaps(monthlyBudgets),
      'projectTags': _cloneListOfMaps(projectTags),
      'recurringRules': _cloneListOfMaps(recurringRules),
      'transactions': _cloneListOfMaps(transactions),
      'settings': Map<String, String>.from(settings),
      'oplogs': _cloneListOfMaps(syncOplog),
    };
  }

  String exportBackupJson() =>
      const JsonEncoder.withIndent('  ').convert(exportFullSyncBundle());

  @override
  Map<String, int> importFullSyncBundle(Map<String, dynamic> rawMap) {
    final map = rawMap['bundle'] is Map
        ? Map<String, dynamic>.from(rawMap['bundle'] as Map<dynamic, dynamic>)
        : rawMap;

    // Collect legacy category keywords if present so v1 backups preserve DSL auto-routing.
    final legacyKwByPool = <String, List<String?>>{};
    if (map['categories'] is List) {
      for (final e in map['categories'] as List<dynamic>) {
        if (e is! Map) continue;
        final pid = _sanitizePoolId(_asNullableStr(e['default_pool_id']));
        final kw = _asNullableStr(e['keywords']);
        if (pid != null && kw != null) {
          (legacyKwByPool[pid] ??= <String?>[]).add(kw);
        }
      }
    }

    if (map['budgetPools'] is List) {
      budgetPools = (map['budgetPools'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .map((e) {
            final row = Map<String, dynamic>.from(e);
            final id = _asStr(row['id']);
            final rawType = _asStr(row['pool_type'], 'FLEX');
            final safeType = (rawType == 'FIXED' ||
                    rawType == 'DAILY' ||
                    rawType == 'FLEX' ||
                    rawType == 'EMERGENCY')
                ? rawType
                : 'FLEX';
            final rawRoll = _asStr(row['rollover_strategy'], 'ACCUMULATE');
            final safeRoll = rawRoll == 'RESET' ? 'RESET' : 'ACCUMULATE';
            final seedKw = _seedBudgetPools
                .where((sp) => sp['id'] == id)
                .map((sp) => sp['keywords'] as String?)
                .firstOrNull;
            final mergedKw = _mergeKeywords(<String?>[
              _asNullableStr(row['keywords']),
              ...?legacyKwByPool[id],
              seedKw,
            ]);
            return <String, dynamic>{
              'id': id,
              'name': _asStr(row['name'], id),
              'pool_type': safeType,
              'is_monthly_budget': _asBool(
                row['is_monthly_budget'],
                fallback: true,
              ),
              'rollover_strategy': safeRoll,
              'description': _asNullableStr(row['description']),
              'keywords': mergedKw,
              'sort_order': _asInt(row['sort_order'], 100),
            };
          })
          .where(
            (p) => p['id'] != 'POOL_FUND' && p['id'] != 'POOL_ASSET',
          )
          .toList();
    }
    if (map['monthlyBudgets'] is List) {
      monthlyBudgets = (map['monthlyBudgets'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .map((e) {
            final row = Map<String, dynamic>.from(e);
            final pid = _sanitizePoolId(_asNullableStr(row['pool_id']));
            return <String, dynamic>{
              'id': _asInt(row['id']),
              'year_month': _asStr(row['year_month']),
              'pool_id': pid ?? '',
              'base_allocation': _asMoney(row['base_allocation']),
              'note': _asNullableStr(row['note']),
            };
          })
          .where((b) => (b['pool_id'] as String).isNotEmpty)
          .toList();
    }
    if (map['projectTags'] is List) {
      projectTags = (map['projectTags'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .map((e) {
            final row = Map<String, dynamic>.from(e);
            final id = _asStr(row['id']);
            return <String, dynamic>{
              'id': id,
              'name': _asStr(row['name'], id),
              'tag_type': _asStr(row['tag_type'], 'PROJECT'),
              'target_budget': _asNullableMoney(row['target_budget']),
              'start_date': normalizeStrictIsoDate(
                _asNullableStr(row['start_date']),
                throwOnInvalid: false,
              ),
              'end_date': normalizeStrictIsoDate(
                _asNullableStr(row['end_date']),
                throwOnInvalid: false,
              ),
              'is_active': _asBool(row['is_active'], fallback: true),
            };
          })
          .toList();
    }
    if (map['recurringRules'] is List) {
      recurringRules = (map['recurringRules'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .where((e) => e['rule_type'] != 'AUTO_INVEST')
          .map((e) {
            final row = Map<String, dynamic>.from(e);
            final cycle = _asStr(row['cron_cycle'], 'MONTHLY');
            return <String, dynamic>{
              'id': _asInt(row['id']),
              'title': _asStr(row['title'], '固定规则'),
              'cron_cycle': cycle == 'YEARLY' ? 'YEARLY' : 'MONTHLY',
              'trigger_day': _asInt(row['trigger_day'], 1).clamp(1, 31),
              'amount': _asMoney(row['amount']),
              'budget_pool_id':
                  _sanitizePoolId(_asNullableStr(row['budget_pool_id'])),
              'is_active': _asBool(row['is_active'], fallback: true),
            };
          })
          .toList();
    }
    if (map['transactions'] is List) {
      transactions = (map['transactions'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .map((e) {
            final row = Map<String, dynamic>.from(e);
            final rawHeader = row['header'] is Map
                ? Map<String, dynamic>.from(
                    row['header'] as Map<dynamic, dynamic>,
                  )
                : Map<String, dynamic>.from(row);
            final txId = _asStr(rawHeader['id']);
            final rawDate = _asStr(
              rawHeader['tx_date'],
              getLocalTodayDateStr(),
            );
            final txDate = normalizeStrictIsoDate(
                  rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate,
                  throwOnInvalid: false,
                ) ??
                getLocalTodayDateStr();
            final totalGross = _asMoney(rawHeader['total_gross']);
            final totalNet = _asMoney(rawHeader['total_net']);
            final hasUnifiedDiscount = rawHeader['discount'] != null &&
                rawHeader['discount'].toString().trim().isNotEmpty &&
                !rawHeader.containsKey('platform_discount');
            final discount = hasUnifiedDiscount
                ? _asMoney(rawHeader['discount'])
                : _FixedMath.fromCents(
                    _FixedMath.toCents(_bridge, totalGross) -
                        _FixedMath.toCents(_bridge, totalNet),
                  );
            final ridRaw = rawHeader['recurring_rule_id'];
            final int? recurringRuleId = ridRaw is int
                ? ridRaw
                : (ridRaw != null ? int.tryParse(ridRaw.toString()) : null);

            final cleanHeader = <String, dynamic>{
              'id': txId,
              'tx_date': txDate,
              'tx_type': _asStr(rawHeader['tx_type'], 'EXPENSE'),
              'total_gross': totalGross,
              'discount': discount,
              'total_net': totalNet,
              'allocation_mode':
                  _asStr(rawHeader['allocation_mode'], 'SINGLE'),
              'raw_input_text': _asNullableStr(rawHeader['raw_input_text']),
              'merchant_or_note': _asStr(
                rawHeader['merchant_or_note'] ?? rawHeader['raw_input_text'],
                '未命名账单',
              ),
              'recurring_rule_id': recurringRuleId,
              'created_at': _asNullableStr(rawHeader['created_at']),
              'updated_hlc': _asNullableStr(rawHeader['updated_hlc']),
              'is_deleted': _asBool(rawHeader['is_deleted']),
            };

            final rawItems = row['items'] is List
                ? row['items'] as List<dynamic>
                : <dynamic>[];
            final normalizedItems = <Map<String, dynamic>>[];
            for (var i = 0; i < rawItems.length; i++) {
              final item = rawItems[i];
              if (item is! Map) continue;
              final m = Map<String, dynamic>.from(item);
              normalizedItems.add(<String, dynamic>{
                'id': _asInt(m['id'], i + 1),
                'tx_id': _asStr(m['tx_id'] ?? m['header_id'], txId),
                'item_index': _asInt(m['item_index'], i),
                'item_name': _asStr(m['item_name'], '消费明细'),
                'budget_pool_id':
                    _sanitizePoolId(_asNullableStr(m['budget_pool_id'])),
                'project_tag_id': _asNullableStr(m['project_tag_id']),
                'item_gross': _asMoney(m['item_gross']),
                'allocated_discount': _asMoney(m['allocated_discount']),
                'item_net': _asMoney(m['item_net']),
                'is_primary_item': _asBool(m['is_primary_item']),
                'raw_formula_expr': _asNullableStr(m['raw_formula_expr']),
              });
            }

            return <String, dynamic>{
              'header': cleanHeader,
              'items': normalizedItems,
            };
          })
          .where((tx) {
            final t = (tx['header'] as Map<String, dynamic>)['tx_type'];
            return t == 'EXPENSE' || t == 'INCOME';
          })
          .toList();
    }
    if (map['settings'] is Map) {
      settings = (map['settings'] as Map<dynamic, dynamic>)
          .map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))
        ..remove('fx_default_hold_ratio')
        ..remove('fx_default_cashback_rate')
        ..remove('fx_monthly_cashback_cap_cny');
    }
    if (map['oplogs'] is List) {
      syncOplog = (map['oplogs'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .map((e) {
            final row = Map<String, dynamic>.from(e);
            final payloadVal = row['payload_json'];
            if (payloadVal is Map || payloadVal is List) {
              row['payload_json'] = jsonEncode(payloadVal);
            } else {
              row['payload_json'] = _asStr(payloadVal, '{}');
            }
            row['hlc'] = _asStr(row['hlc'] ?? row['hlc_ts']);
            row['node_id'] = _asStr(row['node_id'], hlc.nodeId);
            row['entity_type'] = _asStr(row['entity_type']);
            row['entity_id'] = _asStr(row['entity_id']);
            row['op_type'] = _asStr(row['op_type'], 'UPSERT');
            row['created_at'] = _asStr(row['created_at'], _nowIso());
            return row;
          })
          .where(
            (op) =>
                op['entity_type'] != 'CATEGORY' &&
                op['entity_type'] != 'ACCOUNT' &&
                op['entity_type'] != 'FIXED_ASSET' &&
                op['entity_type'] != 'VOUCHER',
          )
          .toList();
    }
    if (map['transactions'] is! List && syncOplog.isNotEmpty) {
      transactions = <Map<String, dynamic>>[];
      for (final op in syncOplog) {
        if (op['entity_type'] == 'TRANSACTION') {
          try {
            _applyAcceptedOp(op);
          } catch (_) {}
        }
      }
    }
    _recomputeSeqWatermarks();
    saveToDisk();
    if (!_suppressPersist) {
      notifyListeners();
    }
    return <String, int>{
      'transactionsCount': transactions
          .where(
            (t) => (t['header'] as Map<String, dynamic>)['is_deleted'] != true,
          )
          .length,
      'poolsCount': budgetPools.length,
    };
  }

  Map<String, int> importBackupJson(String rawJson) {
    final cleaned = rawJson.replaceFirst(RegExp(r'^\uFEFF+'), '').trim();
    if (cleaned.isEmpty) {
      throw const FormatException('所选文件为空，请重新选择 GeekLedger 备份文件');
    }
    final decoded = jsonDecode(cleaned);
    if (decoded is! Map) {
      throw const FormatException('JSON 备份必须是对象格式');
    }
    final map = Map<String, dynamic>.from(decoded);
    final payload = map['bundle'] is Map
        ? Map<String, dynamic>.from(map['bundle'] as Map<dynamic, dynamic>)
        : map;
    final hasCoreArray = payload['transactions'] is List ||
        payload['budgetPools'] is List ||
        payload['monthlyBudgets'] is List ||
        payload['projectTags'] is List ||
        payload['recurringRules'] is List ||
        payload['oplogs'] is List;
    if (!hasCoreArray) {
      throw const FormatException('所选 JSON 文件不是有效的 GeekLedger 账本备份');
    }

    final prevSuppress = _suppressPersist;
    _suppressPersist = true;
    late final Map<String, int> summary;
    try {
      resetToCleanState();
      summary = importFullSyncBundle(payload);
      syncedOplogCount = 0;
      lastSyncAt = null;
      lastSyncError = null;
    } finally {
      _suppressPersist = prevSuppress;
    }
    saveToDisk();
    notifyListeners();
    return summary;
  }
}

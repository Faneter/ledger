part of '../ledger_engine.dart';

mixin _LedgerEngineDslTransactionsMixin on _LedgerEngineBase {
  Map<String, dynamic> _compileDsl(
    String rawText, {
    int? primaryItemOverrideIndex,
    Map<int, Map<String, String?>>? itemTargetOverrides,
  }) {
    final parsed = _bridge.parseQuickInputDsl(
      rawText,
      projectTags: projectTags,
      budgetPools: budgetPools,
    );

    final txType = parsed['tx_type'] as String;
    var allocationMode = (parsed['allocation_mode'] as String?) ?? 'SINGLE';
    final totalGross = parsed['total_gross'] as String;
    final discount = (parsed['discount'] as String?) ?? '0.00';
    final totalNet = parsed['total_net'] as String;
    final parsedItems = (parsed['items'] as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();

    if (itemTargetOverrides != null && itemTargetOverrides.isNotEmpty) {
      for (var i = 0; i < parsedItems.length; i++) {
        final ov = itemTargetOverrides[i];
        if (ov == null) continue;
        if (ov.containsKey('budget_pool_id') && ov['budget_pool_id'] != null) {
          parsedItems[i]['budget_pool_id'] = ov['budget_pool_id'];
        }
        if (ov.containsKey('project_tag_id')) {
          final tagId = ov['project_tag_id'];
          parsedItems[i]['project_tag_id'] = tagId;
          if (tagId != null && !ov.containsKey('budget_pool_id')) {
            parsedItems[i]['budget_pool_id'] =
                budgetPools.any((p) => p['id'] == 'POOL_FLEX')
                    ? 'POOL_FLEX'
                    : null;
          }
        }
      }
    }

    for (final it in parsedItems) {
      final pid = it['budget_pool_id'] as String?;
      if (pid != null && !budgetPools.any((p) => p['id'] == pid)) {
        it['budget_pool_id'] = null;
      }
    }

    var allocationOverridden = false;
    if (primaryItemOverrideIndex != null && parsedItems.isNotEmpty) {
      allocationOverridden = true;
      if (primaryItemOverrideIndex < 0) {
        for (final it in parsedItems) {
          it['is_primary_item'] = false;
        }
        allocationMode = parsedItems.length > 1 ? 'PROPORTIONAL' : 'SINGLE';
      } else if (primaryItemOverrideIndex < parsedItems.length) {
        for (var i = 0; i < parsedItems.length; i++) {
          parsedItems[i]['is_primary_item'] = (i == primaryItemOverrideIndex);
        }
        allocationMode = parsedItems.length > 1 ? 'PRIMARY_ITEM' : 'SINGLE';
      }
    }

    if (allocationOverridden && txType == 'EXPENSE' && parsedItems.length > 1) {
      final splitInputs = parsedItems
          .map(
            (it) => <String, dynamic>{
              'name': it['item_name'],
              'gross': it['item_gross'],
              'budget_pool_id': it['budget_pool_id'],
              'project_tag_id': it['project_tag_id'],
              'is_primary': it['is_primary_item'],
            },
          )
          .toList();
      final effectiveMode =
          allocationMode == 'MANUAL' ? 'PROPORTIONAL' : allocationMode;
      final allocated = _bridge.allocateSplitDiscounts(
        items: splitInputs,
        totalNetPaid: totalNet,
        mode: effectiveMode,
      );
      for (var i = 0; i < parsedItems.length; i++) {
        parsedItems[i]['item_gross'] = allocated[i]['gross'];
        parsedItems[i]['allocated_discount'] =
            allocated[i]['allocated_discount'];
        parsedItems[i]['item_net'] = allocated[i]['net'];
      }
    }

    parsed['allocation_mode'] = allocationMode;
    parsed['total_gross'] = totalGross;
    parsed['discount'] = discount;
    parsed['total_net'] = totalNet;
    parsed['items'] = parsedItems;

    return <String, dynamic>{'parsed': parsed};
  }

  /// Compiles quick-input DSL in real time for live split preview without mutating state.
  Map<String, dynamic> previewDsl(
    String rawText, {
    int? primaryItemOverrideIndex,
    Map<int, Map<String, String?>>? itemTargetOverrides,
  }) {
    return _compileDsl(
      rawText,
      primaryItemOverrideIndex: primaryItemOverrideIndex,
      itemTargetOverrides: itemTargetOverrides,
    );
  }

  Map<String, dynamic> recordFromDsl(
    String rawText, {
    String? txDate,
    int? primaryItemOverrideIndex,
    Map<int, Map<String, String?>>? itemTargetOverrides,
  }) {
    final compiled = _compileDsl(
      rawText,
      primaryItemOverrideIndex: primaryItemOverrideIndex,
      itemTargetOverrides: itemTargetOverrides,
    );
    final parsed = compiled['parsed'] as Map<String, dynamic>;

    final effectiveDate = (txDate != null && txDate.isNotEmpty)
        ? (normalizeStrictIsoDate(txDate) ?? getLocalTodayDateStr())
        : getLocalTodayDateStr();
    final txType = parsed['tx_type'] as String;
    final totalGross = parsed['total_gross'] as String;
    final discount = (parsed['discount'] as String?) ?? '0.00';
    final totalNet = parsed['total_net'] as String;
    final parsedItems = (parsed['items'] as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();

    final txId = _nextTxId();
    final nowIso = _nowIso();
    final currentHlc = hlc.now();

    final header = <String, dynamic>{
      'id': txId,
      'tx_date': effectiveDate,
      'tx_type': txType,
      'total_gross': totalGross,
      'discount': discount,
      'total_net': totalNet,
      'allocation_mode': parsed['allocation_mode'],
      'raw_input_text': parsed['raw_input_text'],
      'merchant_or_note': parsed['merchant_or_note'],
      'recurring_rule_id': null,
      'created_at': nowIso,
      'updated_hlc': currentHlc,
      'is_deleted': false,
    };

    final builtItems = <Map<String, dynamic>>[];
    for (var i = 0; i < parsedItems.length; i++) {
      _itemSeq += 1;
      final it = parsedItems[i];
      builtItems.add(<String, dynamic>{
        'id': _itemSeq,
        'tx_id': txId,
        'item_index': i,
        'item_name': it['item_name'],
        'budget_pool_id': it['budget_pool_id'],
        'project_tag_id': it['project_tag_id'],
        'item_gross': it['item_gross'],
        'allocated_discount': it['allocated_discount'],
        'item_net': it['item_net'],
        'is_primary_item': it['is_primary_item'] == true,
        'raw_formula_expr': it['raw_formula_expr'],
      });
    }

    final agg = <String, dynamic>{
      'header': header,
      'items': builtItems,
    };
    _assertConservationLaw(agg);
    transactions.add(agg);
    _appendOpLog('TRANSACTION', txId, 'UPSERT', agg, currentHlc);
    return _cloneMap(agg);
  }

  Map<String, dynamic> recordManualTransaction({
    String txType = 'EXPENSE',
    String? txDate,
    required String amount,
    String discount = '0.00',
    String? budgetPoolId,
    String? projectTagId,
    required String merchantOrNote,
    int? recurringRuleId,
  }) {
    final effectiveDate = (txDate != null && txDate.isNotEmpty)
        ? (normalizeStrictIsoDate(txDate) ?? getLocalTodayDateStr())
        : getLocalTodayDateStr();
    final txId = _nextTxId();
    final nowIso = _nowIso();
    final currentHlc = hlc.now();

    final resolvedPool = budgetPoolId ??
        (txType == 'EXPENSE' && projectTagId == null && budgetPools.isNotEmpty
            ? (budgetPools.any((p) => p['id'] == 'POOL_DAILY')
                ? 'POOL_DAILY'
                : budgetPools.first['id'] as String)
            : null);

    final totalGross = _bridge.formatCny(amount);
    final resolvedDiscount =
        txType == 'INCOME' ? '0.00' : _bridge.formatCny(discount);
    final grossCents = _FixedMath.toCents(_bridge, totalGross);
    final discCents = _FixedMath.toCents(_bridge, resolvedDiscount);
    final totalNet = txType == 'INCOME'
        ? totalGross
        : _FixedMath.fromCents(grossCents - discCents);

    final header = <String, dynamic>{
      'id': txId,
      'tx_date': effectiveDate,
      'tx_type': txType,
      'total_gross': totalGross,
      'discount': resolvedDiscount,
      'total_net': totalNet,
      'allocation_mode': 'SINGLE',
      'raw_input_text': '手动录入：$merchantOrNote $totalGross',
      'merchant_or_note': merchantOrNote,
      'recurring_rule_id': recurringRuleId,
      'created_at': nowIso,
      'updated_hlc': currentHlc,
      'is_deleted': false,
    };

    final items = <Map<String, dynamic>>[];
    if (txType == 'EXPENSE') {
      _itemSeq += 1;
      items.add(<String, dynamic>{
        'id': _itemSeq,
        'tx_id': txId,
        'item_index': 0,
        'item_name': merchantOrNote,
        'budget_pool_id': resolvedPool,
        'project_tag_id': projectTagId,
        'item_gross': totalGross,
        'allocated_discount': resolvedDiscount,
        'item_net': totalNet,
        'is_primary_item': true,
        'raw_formula_expr': null,
      });
    }

    final agg = <String, dynamic>{
      'header': header,
      'items': items,
    };
    _assertConservationLaw(agg);
    transactions.add(agg);
    _appendOpLog('TRANSACTION', txId, 'UPSERT', agg, currentHlc);
    return _cloneMap(agg);
  }
}

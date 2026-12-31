part of '../ledger_engine.dart';

mixin _LedgerEngineTxMutationsMixin on _LedgerEngineBase {
  Map<String, dynamic> updateTransaction(
    String txId,
    Map<String, dynamic> patch,
  ) {
    final idx = transactions.indexWhere(
      (t) => (t['header'] as Map<String, dynamic>)['id'] == txId,
    );
    if (idx == -1) {
      throw ArgumentError('Transaction "$txId" not found');
    }
    final tx = transactions[idx];
    final h = tx['header'] as Map<String, dynamic>;
    final prevGross = h['total_gross'] as String;
    final prevNet = h['total_net'] as String;

    if (patch.containsKey('tx_date') && patch['tx_date'] != null) {
      final normalized = normalizeStrictIsoDate(patch['tx_date'] as String?);
      if (normalized != null) h['tx_date'] = normalized;
    }
    if (patch.containsKey('merchant_or_note') &&
        patch['merchant_or_note'] != null) {
      h['merchant_or_note'] = patch['merchant_or_note'];
    }
    if (patch.containsKey('recurring_rule_id')) {
      h['recurring_rule_id'] = patch['recurring_rule_id'];
    }
    if (patch.containsKey('total_gross') && patch['total_gross'] != null) {
      h['total_gross'] = _bridge.formatCny(patch['total_gross'] as Object);
    }
    if (patch.containsKey('discount') && patch['discount'] != null) {
      h['discount'] = _bridge.formatCny(patch['discount'] as Object);
    }
    if (patch.containsKey('total_net') && patch['total_net'] != null) {
      h['total_net'] = _bridge.formatCny(patch['total_net'] as Object);
      if (!patch.containsKey('discount')) {
        final g = _FixedMath.toCents(_bridge, h['total_gross'] as Object);
        final n = _FixedMath.toCents(_bridge, h['total_net'] as Object);
        h['discount'] = _FixedMath.fromCents(g - n);
      }
    } else if (patch.containsKey('total_gross') ||
        patch.containsKey('discount')) {
      final grossCents =
          _FixedMath.toCents(_bridge, h['total_gross'] as Object);
      final discCents =
          _FixedMath.toCents(_bridge, (h['discount'] as Object?) ?? '0.00');
      h['total_net'] = _FixedMath.fromCents(grossCents - discCents);
    }

    final amountsChanged =
        !_bridge.equalsCny(prevGross, h['total_gross'] as Object) ||
            !_bridge.equalsCny(prevNet, h['total_net'] as Object);

    final items = (tx['items'] as List<dynamic>)
        .map((e) => e as Map<String, dynamic>)
        .toList();
    final itemUpdatesRaw = patch['item_updates'] as List<dynamic>?;
    final itemUpdates = itemUpdatesRaw
        ?.map((u) => Map<String, dynamic>.from(u as Map<dynamic, dynamic>))
        .toList();

    if (items.length == 1) {
      final primary = items[0];
      Map<String, dynamic>? itemPatch;
      if (itemUpdates != null) {
        for (final u in itemUpdates) {
          if (u['index'] == 0 ||
              (u['id'] != null && u['id'] == primary['id'])) {
            itemPatch = u;
            break;
          }
        }
      }
      if (itemPatch != null && itemPatch['item_name'] != null) {
        primary['item_name'] = itemPatch['item_name'];
      } else if (patch['merchant_or_note'] != null) {
        primary['item_name'] = patch['merchant_or_note'];
      }
      primary['item_gross'] = h['total_gross'];
      primary['allocated_discount'] = (h['discount'] as Object?) ?? '0.00';
      primary['item_net'] = h['total_net'];

      if (itemPatch != null && itemPatch.containsKey('budget_pool_id')) {
        primary['budget_pool_id'] = itemPatch['budget_pool_id'];
      } else if (patch.containsKey('budget_pool_id')) {
        primary['budget_pool_id'] = patch['budget_pool_id'];
      }
      if (itemPatch != null && itemPatch.containsKey('project_tag_id')) {
        primary['project_tag_id'] = itemPatch['project_tag_id'];
      } else if (patch.containsKey('project_tag_id')) {
        primary['project_tag_id'] = patch['project_tag_id'];
      }
    } else if (items.length > 1) {
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        Map<String, dynamic>? itemPatch;
        if (itemUpdates != null) {
          for (final u in itemUpdates) {
            if (u['index'] == i ||
                (u['id'] != null && u['id'] != 0 && u['id'] == item['id'])) {
              itemPatch = u;
              break;
            }
          }
        }
        if (itemPatch != null) {
          if (itemPatch.containsKey('item_name')) {
            item['item_name'] = itemPatch['item_name'];
          }
          if (itemPatch.containsKey('budget_pool_id')) {
            item['budget_pool_id'] = itemPatch['budget_pool_id'];
          }
          if (itemPatch.containsKey('project_tag_id')) {
            item['project_tag_id'] = itemPatch['project_tag_id'];
          }
        } else if (item['is_primary_item'] == true) {
          if (patch.containsKey('budget_pool_id')) {
            item['budget_pool_id'] = patch['budget_pool_id'];
          }
          if (patch.containsKey('project_tag_id')) {
            item['project_tag_id'] = patch['project_tag_id'];
          }
        }
      }

      if (amountsChanged) {
        final oldGrossCents = _FixedMath.toCents(_bridge, prevGross);
        final newGrossCents =
            _FixedMath.toCents(_bridge, h['total_gross'] as Object);
        List<BigInt> scaledGrosses;
        if (!_bridge.equalsCny(prevGross, h['total_gross'] as Object) &&
            oldGrossCents > BigInt.zero) {
          scaledGrosses = items
              .map(
                (it) => _FixedMath.mulDivCentsRoundHalfUp(
                  _FixedMath.toCents(_bridge, it['item_gross'] as Object),
                  newGrossCents,
                  oldGrossCents,
                ),
              )
              .toList();
          final sumScaled =
              scaledGrosses.fold<BigInt>(BigInt.zero, (a, b) => a + b);
          final diff = newGrossCents - sumScaled;
          if (diff != BigInt.zero && scaledGrosses.isNotEmpty) {
            scaledGrosses[0] = scaledGrosses[0] + diff;
          }
        } else {
          scaledGrosses = items
              .map(
                (it) => _FixedMath.toCents(_bridge, it['item_gross'] as Object),
              )
              .toList();
        }

        final splitInputs = <Map<String, dynamic>>[];
        for (var i = 0; i < items.length; i++) {
          splitInputs.add(<String, dynamic>{
            'name': items[i]['item_name'],
            'gross': _FixedMath.fromCents(scaledGrosses[i]),
            'budget_pool_id': items[i]['budget_pool_id'],
            'project_tag_id': items[i]['project_tag_id'],
            'is_primary': items[i]['is_primary_item'],
            'raw_formula_expr': items[i]['raw_formula_expr'],
          });
        }
        final mode = h['allocation_mode'] == 'MANUAL'
            ? 'PROPORTIONAL'
            : (h['allocation_mode'] as String);
        final allocated = _bridge.allocateSplitDiscounts(
          items: splitInputs,
          totalNetPaid: h['total_net'] as Object,
          mode: mode,
        );
        for (var i = 0; i < items.length; i++) {
          items[i]['item_gross'] = allocated[i]['gross'];
          items[i]['allocated_discount'] = allocated[i]['allocated_discount'];
          items[i]['item_net'] = allocated[i]['net'];
        }
      }
    }

    final prevHlc = h['updated_hlc'] as String?;
    final currentHlc = hlc.now();
    h['updated_hlc'] = currentHlc;
    _assertConservationLaw(tx);
    _appendOpLog(
      'TRANSACTION',
      txId,
      'UPSERT',
      <String, dynamic>{
        ...tx,
        if (prevHlc != null && prevHlc.isNotEmpty) 'base_hlc': prevHlc,
      },
      currentHlc,
    );
    return _cloneMap(tx);
  }

  Map<String, dynamic> deleteTransaction(String txId) {
    final idx = transactions.indexWhere(
      (t) => (t['header'] as Map<String, dynamic>)['id'] == txId,
    );
    if (idx == -1) {
      throw ArgumentError('Transaction "$txId" not found');
    }
    final tx = transactions[idx];
    final h = tx['header'] as Map<String, dynamic>;

    final prevHlc = h['updated_hlc'] as String?;
    final delHlc = hlc.now();
    h['is_deleted'] = true;
    h['updated_hlc'] = delHlc;
    _appendOpLog(
      'TRANSACTION',
      txId,
      'UPSERT',
      <String, dynamic>{
        ...tx,
        if (prevHlc != null && prevHlc.isNotEmpty) 'base_hlc': prevHlc,
      },
      delHlc,
    );
    return _cloneMap(tx);
  }

  /// Restores a previously soft-deleted transaction.
  Map<String, dynamic> restoreTransaction(String txId) {
    final idx = transactions.indexWhere(
      (t) => (t['header'] as Map<String, dynamic>)['id'] == txId,
    );
    if (idx == -1) {
      throw ArgumentError('Transaction "$txId" not found');
    }
    final tx = transactions[idx];
    final h = tx['header'] as Map<String, dynamic>;
    final prevHlc = h['updated_hlc'] as String?;
    final restoreHlc = hlc.now();
    h['is_deleted'] = false;
    h['updated_hlc'] = restoreHlc;
    _appendOpLog(
      'TRANSACTION',
      txId,
      'UPSERT',
      <String, dynamic>{
        ...tx,
        if (prevHlc != null && prevHlc.isNotEmpty) 'base_hlc': prevHlc,
      },
      restoreHlc,
    );
    return _cloneMap(tx);
  }
}

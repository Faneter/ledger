part of '../ledger_engine.dart';

mixin _LedgerEngineBudgetsMixin on _LedgerEngineBase {
  Map<String, dynamic> upsertBudgetPool({
    required String id,
    String? name,
    String? poolType,
    bool? isMonthlyBudget,
    String? rolloverStrategy,
    String? description,
    String? keywords,
    int? sortOrder,
  }) {
    final idx = budgetPools.indexWhere((p) => p['id'] == id);
    final safeType =
        (poolType == 'FIXED' || poolType == 'DAILY' || poolType == 'FLEX' || poolType == 'EMERGENCY')
            ? poolType
            : null;
    final safeRollover =
        (rolloverStrategy == 'RESET' || rolloverStrategy == 'ACCUMULATE')
            ? rolloverStrategy
            : null;

    Map<String, dynamic> pool;
    if (idx != -1) {
      pool = budgetPools[idx];
      if (name != null) pool['name'] = name;
      if (safeType != null) pool['pool_type'] = safeType;
      if (isMonthlyBudget != null) pool['is_monthly_budget'] = isMonthlyBudget;
      if (safeRollover != null) pool['rollover_strategy'] = safeRollover;
      if (description != null) pool['description'] = description;
      if (keywords != null) {
        pool['keywords'] =
            _LedgerEngineBackupMixin._mergeKeywords(<String?>[keywords]);
      }
      if (sortOrder != null) pool['sort_order'] = sortOrder;
    } else {
      pool = <String, dynamic>{
        'id': id,
        'name': name ?? id,
        'pool_type': safeType ?? 'FLEX',
        'is_monthly_budget': isMonthlyBudget ?? true,
        'rollover_strategy': safeRollover ?? 'ACCUMULATE',
        'description': description,
        'keywords':
            _LedgerEngineBackupMixin._mergeKeywords(<String?>[keywords]),
        'sort_order': sortOrder ?? 50,
      };
      budgetPools.add(pool);
    }
    _appendOpLog('BUDGET_POOL', id, 'UPSERT', pool);
    return _cloneMap(pool);
  }

  void deleteBudgetPool(String poolId) {
    final inItems = transactions.any((tx) {
      final h = tx['header'] as Map<String, dynamic>;
      if (h['is_deleted'] == true) return false;
      final items = tx['items'] as List<dynamic>;
      return items.any(
        (it) => (it as Map<String, dynamic>)['budget_pool_id'] == poolId,
      );
    });
    if (inItems) {
      throw StateError('预算池正在被交易使用，无法直接删除！请先重新分配相关交易。');
    }
    budgetPools.removeWhere((p) => p['id'] == poolId);
    monthlyBudgets.removeWhere((b) => b['pool_id'] == poolId);
    _appendOpLog(
      'BUDGET_POOL',
      poolId,
      'DELETE',
      <String, dynamic>{'id': poolId},
    );
  }

  void setMonthlyBudget({
    required String yearMonth,
    required String poolId,
    required String baseAllocation,
    String? note,
  }) {
    final baseStr = _bridge.formatCny(baseAllocation);
    final idx = monthlyBudgets.indexWhere(
      (b) => b['year_month'] == yearMonth && b['pool_id'] == poolId,
    );
    Map<String, dynamic> row;
    if (idx != -1) {
      row = monthlyBudgets[idx];
      row['base_allocation'] = baseStr;
      if (note != null) row['note'] = note;
    } else {
      _monthlyBudgetSeq += 1;
      row = <String, dynamic>{
        'id': _monthlyBudgetSeq,
        'year_month': yearMonth,
        'pool_id': poolId,
        'base_allocation': baseStr,
        'note': note,
      };
      monthlyBudgets.add(row);
    }
    _appendOpLog('MONTHLY_BUDGET', '$yearMonth:$poolId', 'UPSERT', row);
  }

  static String _nextYearMonthStr(String ym) {
    final parts = ym.split('-');
    if (parts.length != 2) return ym;
    var y = int.tryParse(parts[0]) ?? 2026;
    var m = int.tryParse(parts[1]) ?? 1;
    m += 1;
    if (m > 12) {
      m = 1;
      y += 1;
    }
    return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}';
  }

  /// Dynamically derives monthly budget status & rollover chain from the earliest
  /// configured `monthlyBudgets` month up to [yearMonth], matching `LedgerRepository`.
  List<Map<String, dynamic>> getMonthlyBudgetStatus(String yearMonth) {
    if (_cachedMonthlyVersion == _stateVersion) {
      final cached = _monthlyStatusCache[yearMonth];
      if (cached != null) {
        return cached.map((r) => Map<String, dynamic>.of(r)).toList();
      }
    } else {
      _monthlyStatusCache.clear();
      _cachedMonthlyVersion = _stateVersion;
    }

    final sortedPools = List<Map<String, dynamic>>.from(budgetPools)
      ..sort(
        (a, b) => (a['id'] as String).compareTo(b['id'] as String),
      );
    final monthlyPoolIds = <String>{
      for (final p in sortedPools)
        if (p['is_monthly_budget'] != false) p['id'] as String,
    };

    final baseByKey = <String, BigInt>{};
    String? earliestYm;
    for (final b in monthlyBudgets) {
      final ym = b['year_month'] as String?;
      final pid = b['pool_id'] as String?;
      if (ym == null || pid == null) continue;
      baseByKey['$ym|$pid'] =
          _FixedMath.toCents(_bridge, b['base_allocation'] as Object);
      if (earliestYm == null || ym.compareTo(earliestYm) < 0) {
        earliestYm = ym;
      }
    }

    final spentGrossByKey = <String, BigInt>{};
    final savedDiscByKey = <String, BigInt>{};
    final spentNetByKey = <String, BigInt>{};
    for (final tx in transactions) {
      final h = tx['header'] as Map<String, dynamic>;
      if (h['is_deleted'] == true || h['tx_type'] != 'EXPENSE') continue;
      final txDate = (h['tx_date'] as String?) ?? '';
      if (txDate.length < 7) continue;
      final ym = txDate.substring(0, 7);
      final items = tx['items'] as List<dynamic>;
      for (final rawItem in items) {
        final it = rawItem as Map<String, dynamic>;
        final poolId = it['budget_pool_id'] as String?;
        if (poolId == null) continue;
        if (it['project_tag_id'] != null && monthlyPoolIds.contains(poolId)) {
          continue;
        }
        final key = '$ym|$poolId';
        spentGrossByKey[key] = (spentGrossByKey[key] ?? BigInt.zero) +
            _FixedMath.toCents(_bridge, it['item_gross'] as Object);
        savedDiscByKey[key] = (savedDiscByKey[key] ?? BigInt.zero) +
            _FixedMath.toCents(_bridge, it['allocated_discount'] as Object);
        spentNetByKey[key] = (spentNetByKey[key] ?? BigInt.zero) +
            _FixedMath.toCents(_bridge, it['item_net'] as Object);
      }
    }

    final rows = <Map<String, dynamic>>[];
    if (earliestYm == null || yearMonth.compareTo(earliestYm) < 0) {
      for (final pool in sortedPools) {
        final poolId = pool['id'] as String;
        final key = '$yearMonth|$poolId';
        final spentGrossCents = spentGrossByKey[key] ?? BigInt.zero;
        final savedDiscCents = savedDiscByKey[key] ?? BigInt.zero;
        final spentNetCents = spentNetByKey[key] ?? BigInt.zero;
        rows.add(<String, dynamic>{
          'year_month': yearMonth,
          'pool_id': poolId,
          'pool_name': pool['name'],
          'pool_type': pool['pool_type'],
          'base_allocation': '0.00',
          'rollover_from_prev': '0.00',
          'total_available_budget': '0.00',
          'spent_gross': _FixedMath.fromCents(spentGrossCents),
          'total_saved_discount': _FixedMath.fromCents(savedDiscCents),
          'spent_net': _FixedMath.fromCents(spentNetCents),
          'remaining_budget': _FixedMath.fromCents(-spentNetCents),
        });
      }
    } else {
      final lastBase = <String, BigInt>{};
      final prevRemaining = <String, BigInt>{};
      var cur = earliestYm;
      var steps = 0;
      while (cur.compareTo(yearMonth) <= 0 && steps < 240) {
        steps += 1;
        final isFirst = cur == earliestYm;
        for (final pool in sortedPools) {
          final poolId = pool['id'] as String;
          final key = '$cur|$poolId';
          final baseCents =
              baseByKey[key] ?? lastBase[poolId] ?? BigInt.zero;
          lastBase[poolId] = baseCents;

          final rolloverCents =
              (isFirst || pool['rollover_strategy'] == 'RESET')
                  ? BigInt.zero
                  : (prevRemaining[poolId] ?? BigInt.zero);
          final totalAvailCents = baseCents + rolloverCents;
          final spentGrossCents = spentGrossByKey[key] ?? BigInt.zero;
          final savedDiscCents = savedDiscByKey[key] ?? BigInt.zero;
          final spentNetCents = spentNetByKey[key] ?? BigInt.zero;
          final remainingCents = totalAvailCents - spentNetCents;
          prevRemaining[poolId] = remainingCents;

          if (cur == yearMonth) {
            rows.add(<String, dynamic>{
              'year_month': yearMonth,
              'pool_id': poolId,
              'pool_name': pool['name'],
              'pool_type': pool['pool_type'],
              'base_allocation': _FixedMath.fromCents(baseCents),
              'rollover_from_prev': _FixedMath.fromCents(rolloverCents),
              'total_available_budget': _FixedMath.fromCents(totalAvailCents),
              'spent_gross': _FixedMath.fromCents(spentGrossCents),
              'total_saved_discount': _FixedMath.fromCents(savedDiscCents),
              'spent_net': _FixedMath.fromCents(spentNetCents),
              'remaining_budget': _FixedMath.fromCents(remainingCents),
            });
          }
        }
        cur = _nextYearMonthStr(cur);
      }
    }

    _monthlyStatusCache[yearMonth] = rows;
    return rows.map((r) => Map<String, dynamic>.of(r)).toList();
  }

  static int _daysInMonth(String yearMonth) {
    final parts = yearMonth.split('-');
    if (parts.length == 2) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (y != null && m != null && m >= 1 && m <= 12) {
        return DateTime(y, m + 1, 0).day;
      }
    }
    return 30;
  }

  Map<String, dynamic> getMonthlyBudgetDashboard(
    String yearMonth, [
    String? currentDateStr,
  ]) {
    final effectiveToday = currentDateStr ?? getLocalTodayDateStr();
    final pools = getMonthlyBudgetStatus(yearMonth);
    final daysInMonth = _daysInMonth(yearMonth);
    final isCurrentMonth = effectiveToday.startsWith(yearMonth);
    final currentDay = isCurrentMonth
        ? (int.tryParse(effectiveToday.substring(8, 10)) ?? 1)
        : 1;
    final remainingDays = math.max(1, daysInMonth - currentDay + 1);

    final dailyPool = pools.where((p) => p['pool_id'] == 'POOL_DAILY').toList();
    final dailyRemainingCents = dailyPool.isNotEmpty
        ? _FixedMath.toCents(
            _bridge,
            dailyPool.first['remaining_budget'] as Object,
          )
        : BigInt.zero;
    final perDayCents = _FixedMath.divRoundHalfUp(
      dailyRemainingCents,
      BigInt.from(remainingDays),
    );

    final monthlyPoolIds = <String>{
      for (final p in budgetPools)
        if (p['is_monthly_budget'] != false) p['id'] as String,
    };

    var totalBudget = BigInt.zero;
    var totalSpent = BigInt.zero;
    var totalSaved = BigInt.zero;
    var totalRemaining = BigInt.zero;
    var totalRollover = BigInt.zero;
    for (final p in pools) {
      if (!monthlyPoolIds.contains(p['pool_id'])) continue;
      totalBudget +=
          _FixedMath.toCents(_bridge, p['total_available_budget'] as Object);
      totalSpent += _FixedMath.toCents(_bridge, p['spent_net'] as Object);
      totalSaved +=
          _FixedMath.toCents(_bridge, p['total_saved_discount'] as Object);
      totalRemaining +=
          _FixedMath.toCents(_bridge, p['remaining_budget'] as Object);
      totalRollover +=
          _FixedMath.toCents(_bridge, p['rollover_from_prev'] as Object);
    }

    return <String, dynamic>{
      'pools': pools,
      'dailyPoolRemainingPerDay': _FixedMath.fromCents(perDayCents),
      'totalMonthlyBudget': _FixedMath.fromCents(totalBudget),
      'totalMonthlySpent': _FixedMath.fromCents(totalSpent),
      'totalMonthlySaved': _FixedMath.fromCents(totalSaved),
      'totalMonthlyRemaining': _FixedMath.fromCents(totalRemaining),
      'totalMonthlyRollover': _FixedMath.fromCents(totalRollover),
      'remainingDays': remainingDays,
      'daysInMonth': daysInMonth,
    };
  }

  Map<String, dynamic> getDailyBudgetSummary([
    String? yearMonth,
    String? currentDate,
  ]) {
    final targetDate = currentDate ?? getLocalTodayDateStr();
    final targetYm = yearMonth ?? targetDate.substring(0, 7);
    final statuses = getMonthlyBudgetStatus(targetYm);
    final dailyList =
        statuses.where((s) => s['pool_id'] == 'POOL_DAILY').toList();
    final dailyRow = dailyList.isNotEmpty
        ? dailyList.first
        : (statuses.isNotEmpty ? statuses.first : null);

    final daysInMonth = _daysInMonth(targetYm);
    final currentDay = targetDate.startsWith(targetYm)
        ? (int.tryParse(targetDate.substring(8, 10)) ?? 1)
        : 1;
    final remainingDays = math.max(1, daysInMonth - currentDay + 1);

    final remainingRaw =
        dailyRow != null ? (dailyRow['remaining_budget'] as String) : '0.00';
    final remainingCents = _FixedMath.toCents(_bridge, remainingRaw);
    final clampedRemainingCents =
        remainingCents < BigInt.zero ? BigInt.zero : remainingCents;
    final dailyAvailCents = _FixedMath.divRoundHalfUp(
      clampedRemainingCents,
      BigInt.from(remainingDays),
    );
    final dailyAvailStr = _FixedMath.fromCents(dailyAvailCents);
    final clampedRemainingStr = _FixedMath.fromCents(clampedRemainingCents);

    var totalSavedCents = BigInt.zero;
    for (final s in statuses) {
      totalSavedCents +=
          _FixedMath.toCents(_bridge, s['total_saved_discount'] as Object);
    }

    return <String, dynamic>{
      'poolName': dailyRow != null
          ? '${dailyRow['pool_name']} (${dailyRow['pool_id']})'
          : '日均预算概览',
      'totalAvailable':
          dailyRow != null ? dailyRow['total_available_budget'] : '0.00',
      'spentNet': dailyRow != null ? dailyRow['spent_net'] : '0.00',
      'remainingBudget': remainingRaw,
      'remainingDays': remainingDays,
      'dailyAvailableAmount': dailyAvailStr,
      'formula': '($clampedRemainingStr 元 ÷ $remainingDays 剩余天数)',
      'totalSavedWool': _FixedMath.fromCents(totalSavedCents),
    };
  }

  /// Aggregates overview metrics with `dailyAllowance` locked to yesterday's closing
  /// daily-pool balance divided by [remainingDays] (including today) and today's regular spend.
  Map<String, dynamic> getOverviewTodayMetrics(
    String yearMonth, [
    String? currentDate,
  ]) {
    final targetDate = (currentDate ?? getLocalTodayDateStr()).trim();
    final cacheKey = '$yearMonth|$targetDate';
    if (_cachedOverviewMetricsVersion == _stateVersion) {
      final cached = _overviewMetricsCache[cacheKey];
      if (cached != null) {
        return Map<String, dynamic>.of(cached);
      }
    } else {
      _overviewMetricsCache.clear();
      _cachedOverviewMetricsVersion = _stateVersion;
    }

    final isCurrentMonth = targetDate.startsWith(yearMonth);
    final statuses = getMonthlyBudgetStatus(yearMonth);
    final dailyList =
        statuses.where((s) => s['pool_id'] == 'POOL_DAILY').toList();
    final dailyRow = dailyList.isNotEmpty
        ? dailyList.first
        : (statuses.isNotEmpty ? statuses.first : null);
    final dailyPoolId = dailyRow?['pool_id'] as String?;

    final daysInMonth = _daysInMonth(yearMonth);
    final targetYm =
        targetDate.length >= 7 ? targetDate.substring(0, 7) : targetDate;
    final currentDay = isCurrentMonth && targetDate.length >= 10
        ? (int.tryParse(targetDate.substring(8, 10)) ?? 1)
        : 1;
    final remainingDays = math.max(1, daysInMonth - currentDay + 1);
    final cmpMonth = yearMonth.compareTo(targetYm);
    final elapsedDays = cmpMonth < 0
        ? daysInMonth
        : (cmpMonth > 0 ? 0 : currentDay.clamp(1, daysInMonth));

    final monthlyPoolIds = <String>{
      for (final p in budgetPools)
        if (p['is_monthly_budget'] != false) p['id'] as String,
    };

    var totalBudgetCents = BigInt.zero;
    var totalSpentCents = BigInt.zero;
    var totalRemainingCents = BigInt.zero;
    var totalSavedCents = BigInt.zero;
    var totalRolloverCents = BigInt.zero;
    for (final s in statuses) {
      if (!monthlyPoolIds.contains(s['pool_id'])) continue;
      totalBudgetCents +=
          _FixedMath.toCents(_bridge, s['total_available_budget'] as Object);
      totalSpentCents += _FixedMath.toCents(_bridge, s['spent_net'] as Object);
      totalRemainingCents +=
          _FixedMath.toCents(_bridge, s['remaining_budget'] as Object);
      totalSavedCents +=
          _FixedMath.toCents(_bridge, s['total_saved_discount'] as Object);
      totalRolloverCents +=
          _FixedMath.toCents(_bridge, s['rollover_from_prev'] as Object);
    }
    final monthlyRemainingPercent = totalBudgetCents > BigInt.zero
        ? (totalRemainingCents.toDouble() / totalBudgetCents.toDouble()) * 100.0
        : 0.0;

    var todayRegularSpentCents = BigInt.zero;
    var todayRegularSavedCents = BigInt.zero;
    var todayDailyPoolSpentCents = BigInt.zero;
    var todayDailyPoolSavedCents = BigInt.zero;

    if (isCurrentMonth) {
      for (final tx in transactions) {
        final h = tx['header'] as Map<String, dynamic>;
        if (h['is_deleted'] == true || h['tx_type'] != 'EXPENSE') continue;
        final txDate = (h['tx_date'] as String?) ?? '';
        if (txDate != targetDate) continue;

        final items = tx['items'] as List<dynamic>;
        for (final rawItem in items) {
          final it = rawItem as Map<String, dynamic>;
          final poolId = it['budget_pool_id'] as String?;
          final hasProjectTag = it['project_tag_id'] != null;
          if (hasProjectTag) continue;
          final netCents = _FixedMath.toCents(_bridge, it['item_net'] as Object);
          final itemDiscCents = _FixedMath.toCents(
            _bridge,
            (it['allocated_discount'] as Object?) ?? '0.00',
          );
          todayRegularSpentCents += netCents;
          todayRegularSavedCents += itemDiscCents;
          if (dailyPoolId != null && poolId == dailyPoolId) {
            todayDailyPoolSpentCents += netCents;
            todayDailyPoolSavedCents += itemDiscCents;
          }
        }
      }
    }

    final currentDailyRemainingCents = dailyRow != null
        ? _FixedMath.toCents(_bridge, dailyRow['remaining_budget'] as Object)
        : BigInt.zero;
    final yesterdayClosingRemainingCents =
        currentDailyRemainingCents + todayDailyPoolSpentCents;
    final clampedBaselineCents = yesterdayClosingRemainingCents < BigInt.zero
        ? BigInt.zero
        : yesterdayClosingRemainingCents;
    final dailyAllowanceCents = _FixedMath.divRoundHalfUp(
      clampedBaselineCents,
      BigInt.from(remainingDays),
    );
    final isTodayDailyOverBaseline = todayDailyPoolSpentCents > BigInt.zero &&
        todayDailyPoolSpentCents > dailyAllowanceCents;
    final todayDailyRemainingCents =
        dailyAllowanceCents - todayDailyPoolSpentCents;
    final todayDailyOverCents = todayDailyPoolSpentCents > dailyAllowanceCents
        ? todayDailyPoolSpentCents - dailyAllowanceCents
        : BigInt.zero;

    final result = <String, dynamic>{
      'dailyPoolId': dailyPoolId,
      'dailyPoolName': dailyRow?['pool_name'] as String?,
      'remainingDays': remainingDays,
      'daysInMonth': daysInMonth,
      'elapsedDays': elapsedDays,
      'yesterdayClosingRemaining':
          _FixedMath.fromCents(yesterdayClosingRemainingCents),
      'dailyAllowance': _FixedMath.fromCents(dailyAllowanceCents),
      'todaySpent': _FixedMath.fromCents(todayRegularSpentCents),
      'todaySaved': _FixedMath.fromCents(todayRegularSavedCents),
      'todayDailyPoolSpent': _FixedMath.fromCents(todayDailyPoolSpentCents),
      'todayDailyPoolRemaining': _FixedMath.fromCents(todayDailyRemainingCents),
      'todayDailyPoolSaved': _FixedMath.fromCents(todayDailyPoolSavedCents),
      'todayDailyOverBaseline': _FixedMath.fromCents(todayDailyOverCents),
      'isTodayDailyOverBaseline': isTodayDailyOverBaseline,
      'totalMonthlyBudget': _FixedMath.fromCents(totalBudgetCents),
      'totalMonthlySpent': _FixedMath.fromCents(totalSpentCents),
      'totalMonthlyRemaining': _FixedMath.fromCents(totalRemainingCents),
      'totalMonthlySaved': _FixedMath.fromCents(totalSavedCents),
      'totalMonthlyRollover': _FixedMath.fromCents(totalRolloverCents),
      'hasMonthlyRollover': totalRolloverCents != BigInt.zero,
      'monthlyRemainingPercent': monthlyRemainingPercent,
    };
    _overviewMetricsCache[cacheKey] = result;
    return Map<String, dynamic>.of(result);
  }

  void _ensureSortedActiveTxsCache() {
    if (_cachedRecentTxVersion != _stateVersion ||
        _cachedSortedActiveTxs == null) {
      final active = transactions
          .where(
            (tx) =>
                (tx['header'] as Map<String, dynamic>)['is_deleted'] != true,
          )
          .toList();
      active.sort((a, b) {
        final ah = a['header'] as Map<String, dynamic>;
        final bh = b['header'] as Map<String, dynamic>;
        final cmpDate =
            (bh['tx_date'] as String).compareTo(ah['tx_date'] as String);
        if (cmpDate != 0) return cmpDate;
        return (bh['created_at'] as String)
            .compareTo(ah['created_at'] as String);
      });
      _cachedSortedActiveTxs = active;
      _cachedRecentTxVersion = _stateVersion;
    }
  }

  List<Map<String, dynamic>> getRecentTransactions([int limit = 50]) {
    _ensureSortedActiveTxsCache();
    return _cachedSortedActiveTxs!.take(limit).map(_cloneMap).toList();
  }

  /// Returns all non-deleted transactions sorted by `tx_date` and `created_at` descending.
  List<Map<String, dynamic>> getAllActiveTransactions() {
    _ensureSortedActiveTxsCache();
    return _cachedSortedActiveTxs!.map(_cloneMap).toList();
  }
}

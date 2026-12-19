part of '../ledger_engine.dart';

mixin _LedgerEngineBudgetsMixin on _LedgerEngineBase {
  Map<String, dynamic> upsertBudgetPool({
    required String id,
    String? name,
    String? poolType,
    bool? isMonthlyBudget,
    String? rolloverStrategy,
    String? description,
    int? sortOrder,
  }) {
    final idx = budgetPools.indexWhere((p) => p['id'] == id);
    final prevStrategy =
        idx != -1 ? budgetPools[idx]['rollover_strategy'] as String? : null;
    Map<String, dynamic> pool;
    if (idx != -1) {
      pool = budgetPools[idx];
      if (name != null) pool['name'] = name;
      if (poolType != null) pool['pool_type'] = poolType;
      if (isMonthlyBudget != null) pool['is_monthly_budget'] = isMonthlyBudget;
      if (rolloverStrategy != null) {
        pool['rollover_strategy'] = rolloverStrategy;
      }
      if (description != null) pool['description'] = description;
      if (sortOrder != null) pool['sort_order'] = sortOrder;
    } else {
      pool = <String, dynamic>{
        'id': id,
        'name': name ?? id,
        'pool_type': poolType ?? 'FLEX',
        'is_monthly_budget': isMonthlyBudget ?? true,
        'rollover_strategy': rolloverStrategy ?? 'ACCUMULATE',
        'description': description,
        'sort_order': sortOrder ?? 50,
      };
      budgetPools.add(pool);
    }
    runBatch(() {
      _appendOpLog('BUDGET_POOL', id, 'UPSERT', pool);
      if (idx != -1 &&
          rolloverStrategy != null &&
          prevStrategy != null &&
          prevStrategy != rolloverStrategy &&
          monthlyBudgets.isNotEmpty) {
        final months = monthlyBudgets
            .map((b) => b['year_month'] as String?)
            .whereType<String>()
            .toSet()
            .toList()
          ..sort();
        if (months.length >= 2) {
          recomputeSubsequentRolloversFrom(months.first);
        }
      }
    });
    return _cloneMap(pool);
  }

  void deleteBudgetPool(String poolId) {
    final inCategories =
        categories.any((c) => c['default_pool_id'] == poolId);
    final inItems = transactions.any((tx) {
      final h = tx['header'] as Map<String, dynamic>;
      if (h['is_deleted'] == true) return false;
      final items = tx['items'] as List<dynamic>;
      return items.any(
        (it) => (it as Map<String, dynamic>)['budget_pool_id'] == poolId,
      );
    });
    if (inCategories || inItems) {
      throw StateError('预算池正在被分类或交易使用，无法直接删除！请先重新分配相关交易。');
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
    String? rolloverFromPrev,
  }) {
    final baseStr = _bridge.formatCny(baseAllocation);
    final explicitRolloverStr =
        rolloverFromPrev != null ? _bridge.formatCny(rolloverFromPrev) : null;
    runBatch(() {
      final idx = monthlyBudgets.indexWhere(
        (b) => b['year_month'] == yearMonth && b['pool_id'] == poolId,
      );
      Map<String, dynamic> row;
      if (idx != -1) {
        row = monthlyBudgets[idx];
        row['base_allocation'] = baseStr;
        if (explicitRolloverStr != null) {
          row['rollover_from_prev'] = explicitRolloverStr;
        }
      } else {
        _monthlyBudgetSeq += 1;
        row = <String, dynamic>{
          'id': _monthlyBudgetSeq,
          'year_month': yearMonth,
          'pool_id': poolId,
          'base_allocation': baseStr,
          'rollover_from_prev': explicitRolloverStr ?? '0.00',
          'reserved_fixed': '0.00',
          'swept_to_fund': '0.00',
          'note': null,
        };
        monthlyBudgets.add(row);
      }
      _appendOpLog('MONTHLY_BUDGET', '$yearMonth:$poolId', 'UPSERT', row);
      if (explicitRolloverStr == null) {
        final prevYm = _prevYearMonthStr(yearMonth);
        if (monthlyBudgets.any((b) => b['year_month'] == prevYm)) {
          executeMonthRollover(prevYm, yearMonth);
        }
      }
      recomputeSubsequentRolloversFrom(yearMonth);
    });
  }

  static String _prevYearMonthStr(String ym) {
    final parts = ym.split('-');
    if (parts.length != 2) return ym;
    var y = int.tryParse(parts[0]) ?? 2026;
    var m = int.tryParse(parts[1]) ?? 1;
    m -= 1;
    if (m < 1) {
      m = 12;
      y -= 1;
    }
    return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}';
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

  static int _monthsBetween(String fromYm, String toYm) {
    final fp = fromYm.split('-');
    final tp = toYm.split('-');
    if (fp.length != 2 || tp.length != 2) return 0;
    final fy = int.tryParse(fp[0]);
    final fm = int.tryParse(fp[1]);
    final ty = int.tryParse(tp[0]);
    final tm = int.tryParse(tp[1]);
    if (fy == null || fm == null || ty == null || tm == null) return 0;
    return (ty - fy) * 12 + (tm - fm);
  }

  /// Automatically performs sequential month-end balance rollover up to [targetYearMonth]
  /// whenever earlier monthly budgets exist and intermediate months lack rolled-over entries.
  bool ensureAutoRolloverForMonth(String targetYearMonth) {
    if (budgetPools.isEmpty || monthlyBudgets.isEmpty) return false;
    final priorMonths = monthlyBudgets
        .map((b) => b['year_month'] as String?)
        .whereType<String>()
        .where((ym) => ym.compareTo(targetYearMonth) < 0)
        .toSet()
        .toList()
      ..sort();
    if (priorMonths.isEmpty) return false;

    final latestPrior = priorMonths.last;
    final gap = _monthsBetween(latestPrior, targetYearMonth);
    if (gap <= 0 || gap > 24) return false;

    var cur = latestPrior;
    var changed = false;
    runBatch(() {
      while (cur.compareTo(targetYearMonth) < 0) {
        final next = _nextYearMonthStr(cur);
        final opCountBefore = syncOplog.length;
        executeMonthRollover(cur, next);
        if (syncOplog.length != opCountBefore) {
          changed = true;
        }
        cur = next;
      }
    });
    return changed;
  }

  /// Refreshes `rollover_from_prev` across contiguous existing later months whenever an
  /// earlier month's budget allocation or transactions are modified.
  @override
  void recomputeSubsequentRolloversFrom(String sourceYearMonth) {
    if (budgetPools.isEmpty || monthlyBudgets.isEmpty) return;
    var cur = sourceYearMonth;
    for (var step = 0; step < 24; step++) {
      final next = _nextYearMonthStr(cur);
      final hasNext = monthlyBudgets.any((b) => b['year_month'] == next);
      if (!hasNext) break;
      final hasCur = monthlyBudgets.any((b) => b['year_month'] == cur);
      if (!hasCur) break;
      executeMonthRollover(cur, next);
      cur = next;
    }
  }

  List<Map<String, dynamic>> executeMonthRollover(
    String fromYearMonth,
    String toYearMonth,
  ) {
    final fromStatus = getMonthlyBudgetStatus(fromYearMonth);
    for (final pool in budgetPools) {
      final poolId = pool['id'] as String;
      final fromPoolRow = monthlyBudgets
          .where((b) => b['year_month'] == fromYearMonth && b['pool_id'] == poolId)
          .toList();
      final statusRow = fromStatus.firstWhere((r) => r['pool_id'] == poolId);

      final rollover = pool['rollover_strategy'] == 'ACCUMULATE'
          ? statusRow['remaining_budget'] as String
          : '0.00';

      final existingIdx = monthlyBudgets.indexWhere(
        (b) => b['year_month'] == toYearMonth && b['pool_id'] == poolId,
      );
      Map<String, dynamic> targetRow;
      if (existingIdx != -1) {
        targetRow = monthlyBudgets[existingIdx];
        if (targetRow['rollover_from_prev'] == rollover) {
          continue;
        }
        targetRow['rollover_from_prev'] = rollover;
      } else {
        _monthlyBudgetSeq += 1;
        final baseAlloc = fromPoolRow.isNotEmpty
            ? fromPoolRow.first['base_allocation'] as String
            : '0.00';
        targetRow = <String, dynamic>{
          'id': _monthlyBudgetSeq,
          'year_month': toYearMonth,
          'pool_id': poolId,
          'base_allocation': baseAlloc,
          'rollover_from_prev': rollover,
          'reserved_fixed': '0.00',
          'swept_to_fund': '0.00',
          'note': null,
        };
        monthlyBudgets.add(targetRow);
      }
      _appendOpLog(
        'MONTHLY_BUDGET',
        '$toYearMonth:$poolId',
        'UPSERT',
        targetRow,
      );
    }
    return getMonthlyBudgetStatus(toYearMonth);
  }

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

    final mbByPool = <String, Map<String, dynamic>>{};
    for (final b in monthlyBudgets) {
      if (b['year_month'] == yearMonth) {
        final pId = b['pool_id'] as String?;
        if (pId != null) mbByPool[pId] = b;
      }
    }
    final monthlyPoolIds = <String>{
      for (final p in sortedPools)
        if (p['is_monthly_budget'] != false) p['id'] as String,
    };

    final spentGrossByPool = <String, BigInt>{};
    final savedDiscByPool = <String, BigInt>{};
    final spentNetByPool = <String, BigInt>{};
    for (final tx in transactions) {
      final h = tx['header'] as Map<String, dynamic>;
      if (h['is_deleted'] == true || h['tx_type'] != 'EXPENSE') continue;
      final txDate = (h['tx_date'] as String?) ?? '';
      if (!txDate.startsWith(yearMonth)) continue;

      final items = tx['items'] as List<dynamic>;
      for (final rawItem in items) {
        final it = rawItem as Map<String, dynamic>;
        final poolId = it['budget_pool_id'] as String?;
        if (poolId == null) continue;
        if (it['project_tag_id'] != null && monthlyPoolIds.contains(poolId)) {
          continue;
        }
        spentGrossByPool[poolId] = (spentGrossByPool[poolId] ?? BigInt.zero) +
            _FixedMath.toCents(_bridge, it['item_gross'] as Object);
        savedDiscByPool[poolId] = (savedDiscByPool[poolId] ?? BigInt.zero) +
            _FixedMath.toCents(_bridge, it['allocated_discount'] as Object);
        spentNetByPool[poolId] = (spentNetByPool[poolId] ?? BigInt.zero) +
            _FixedMath.toCents(_bridge, it['item_net'] as Object);
      }
    }

    final rows = <Map<String, dynamic>>[];
    for (final pool in sortedPools) {
      final poolId = pool['id'] as String;
      final mb = mbByPool[poolId];

      final baseCents = mb != null
          ? _FixedMath.toCents(_bridge, mb['base_allocation'] as Object)
          : BigInt.zero;
      final rolloverCents = mb != null
          ? _FixedMath.toCents(_bridge, mb['rollover_from_prev'] as Object)
          : BigInt.zero;
      final reservedCents = mb != null
          ? _FixedMath.toCents(_bridge, mb['reserved_fixed'] as Object)
          : BigInt.zero;
      final sweptCents = mb != null
          ? _FixedMath.toCents(_bridge, mb['swept_to_fund'] as Object)
          : BigInt.zero;

      final spentGrossCents = spentGrossByPool[poolId] ?? BigInt.zero;
      final savedDiscCents = savedDiscByPool[poolId] ?? BigInt.zero;
      final spentNetCents = spentNetByPool[poolId] ?? BigInt.zero;

      final totalAvailCents = baseCents + rolloverCents;
      final remainingCents = totalAvailCents - sweptCents - spentNetCents;

      rows.add(<String, dynamic>{
        'year_month': yearMonth,
        'pool_id': poolId,
        'pool_name': pool['name'],
        'pool_type': pool['pool_type'],
        'base_allocation': _FixedMath.fromCents(baseCents),
        'rollover_from_prev': _FixedMath.fromCents(rolloverCents),
        'total_available_budget': _FixedMath.fromCents(totalAvailCents),
        'reserved_fixed': _FixedMath.fromCents(reservedCents),
        'spent_gross': _FixedMath.fromCents(spentGrossCents),
        'total_saved_discount': _FixedMath.fromCents(savedDiscCents),
        'spent_net': _FixedMath.fromCents(spentNetCents),
        'remaining_budget': _FixedMath.fromCents(remainingCents),
      });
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
        ? _FixedMath.toCents(_bridge, dailyPool.first['remaining_budget'] as Object)
        : BigInt.zero;
    final perDayCents = _FixedMath.divRoundHalfUp(
      dailyRemainingCents,
      BigInt.from(remainingDays),
    );

    var totalBudget = BigInt.zero;
    var totalSpent = BigInt.zero;
    var totalSaved = BigInt.zero;
    var totalRemaining = BigInt.zero;
    var totalRollover = BigInt.zero;
    for (final p in pools) {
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

    var totalSavedWoolCents = BigInt.zero;
    for (final s in statuses) {
      totalSavedWoolCents +=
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
      'totalSavedWool': _FixedMath.fromCents(totalSavedWoolCents),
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

    var totalBudgetCents = BigInt.zero;
    var totalSpentCents = BigInt.zero;
    var totalRemainingCents = BigInt.zero;
    var totalSavedCents = BigInt.zero;
    var totalRolloverCents = BigInt.zero;
    for (final s in statuses) {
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

    final allPoolIds = <String>{
      for (final p in budgetPools) p['id'] as String,
    };
    final monthlyPoolIds = <String>{
      for (final p in budgetPools)
        if (p['is_monthly_budget'] != false) p['id'] as String,
    };

    var todayRegularSpentCents = BigInt.zero;
    var todayRegularSavedCents = BigInt.zero;
    var todayDailyPoolSpentCents = BigInt.zero;
    var todayDailyPoolSavedCents = BigInt.zero;
    var monthlyPendingHoldCents = BigInt.zero;
    var monthlyPendingHoldCount = 0;
    var monthlyVoucherSavedCents = BigInt.zero;
    var monthlyOrderDiscountSavedCents = BigInt.zero;

    for (final tx in transactions) {
      final h = tx['header'] as Map<String, dynamic>;
      if (h['is_deleted'] == true || h['tx_type'] != 'EXPENSE') continue;
      final txDate = (h['tx_date'] as String?) ?? '';
      if (!txDate.startsWith(yearMonth)) continue;

      if (h['settlement_status'] == 'PENDING_HOLD') {
        final holdCents = _FixedMath.toCents(
          _bridge,
          (h['hold_amount_cny'] as Object?) ?? '0.00',
        );
        if (holdCents > BigInt.zero) {
          monthlyPendingHoldCents += holdCents;
          monthlyPendingHoldCount += 1;
        }
      }

      final hPlatCents = _FixedMath.toCents(
        _bridge,
        (h['platform_discount'] as Object?) ?? '0.00',
      );
      final hPayCents = _FixedMath.toCents(
        _bridge,
        (h['payment_discount'] as Object?) ?? '0.00',
      );
      final isTodayTx = isCurrentMonth && txDate == targetDate;

      final items = tx['items'] as List<dynamic>;
      for (final rawItem in items) {
        final it = rawItem as Map<String, dynamic>;
        final poolId = it['budget_pool_id'] as String?;
        final hasProjectTag = it['project_tag_id'] != null;
        final itemDiscCents = _FixedMath.toCents(
          _bridge,
          (it['allocated_discount'] as Object?) ?? '0.00',
        );

        if (poolId != null &&
            allPoolIds.contains(poolId) &&
            !(hasProjectTag && monthlyPoolIds.contains(poolId)) &&
            itemDiscCents > BigInt.zero) {
          if (hPlatCents > BigInt.zero && hPayCents <= BigInt.zero) {
            monthlyVoucherSavedCents += itemDiscCents;
          } else if (hPayCents > BigInt.zero && hPlatCents <= BigInt.zero) {
            monthlyOrderDiscountSavedCents += itemDiscCents;
          } else if (hPlatCents > BigInt.zero && hPayCents > BigInt.zero) {
            final platShare = _FixedMath.divRoundHalfUp(
              itemDiscCents * hPlatCents,
              hPlatCents + hPayCents,
            );
            monthlyVoucherSavedCents += platShare;
            monthlyOrderDiscountSavedCents += (itemDiscCents - platShare);
          } else {
            monthlyOrderDiscountSavedCents += itemDiscCents;
          }
        }

        if (isTodayTx && !hasProjectTag) {
          final netCents = _FixedMath.toCents(_bridge, it['item_net'] as Object);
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
      'monthlyVoucherSaved': _FixedMath.fromCents(monthlyVoucherSavedCents),
      'monthlyOrderDiscountSaved':
          _FixedMath.fromCents(monthlyOrderDiscountSavedCents),
      'monthlyPendingHoldTotal': _FixedMath.fromCents(monthlyPendingHoldCents),
      'monthlyPendingHoldCount': monthlyPendingHoldCount,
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

  /// Returns all non-deleted transactions waiting for Mastercard FX settlement.
  List<Map<String, dynamic>> getPendingFxTransactions() {
    return transactions
        .where((tx) {
          final h = tx['header'] as Map<String, dynamic>;
          return h['is_deleted'] != true &&
              h['settlement_status'] == 'PENDING_HOLD';
        })
        .map(_cloneMap)
        .toList();
  }
}

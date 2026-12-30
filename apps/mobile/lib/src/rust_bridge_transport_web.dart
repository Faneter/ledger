import 'rust_core_exception.dart';

/// Pure-Dart preview stub for Flutter Web Widget Previews.
/// Native Android/Windows/iOS/Linux/macOS builds always use `rust_bridge_transport_io.dart`.
class RustCoreTransport {
  RustCoreTransport._();

  static final RustCoreTransport _instance = RustCoreTransport._();

  static RustCoreTransport shared() => _instance;

  static RustCoreTransport open(String libraryPath) => _instance;

  dynamic invokeRaw(Map<String, dynamic> payload) {
    final op = payload['op'] as String?;
    switch (op) {
      case 'round_cny':
      case 'format_cny':
        return _formatCents(_toCents(payload['value']));
      case 'round_rate':
        return _roundRateStr(payload['value']);
      case 'format_rate':
        return _formatRateStr(payload['value']);
      case 'sum_cny':
        final values = (payload['values'] as List<dynamic>? ?? const []);
        var total = BigInt.zero;
        for (final v in values) {
          total += _toCents(v);
        }
        return _formatCents(total);
      case 'equals_cny':
        return _toCents(payload['a']) == _toCents(payload['b']);
      case 'evaluate_math_formula':
        return _evaluateMathFormula((payload['expr'] as String?) ?? '');
      case 'parse_quick_input_dsl':
        return _parseQuickInputDsl(
          (payload['rawText'] as String?) ?? '',
          payload['context'] as Map<dynamic, dynamic>?,
        );
      case 'allocate_split_discounts':
        return _allocateSplitDiscounts(
          items: (payload['items'] as List<dynamic>? ?? const [])
              .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
              .toList(),
          totalNetPaid: (payload['totalNetPaid'] as Object?) ?? '0.00',
          mode: (payload['mode'] as String?) ?? 'PROPORTIONAL',
          manualNets: payload['manualNets'] as List<dynamic>?,
        );
      case 'compute_order_allocation':
        return _computeOrderAllocation(
          items: (payload['items'] as List<dynamic>? ?? const [])
              .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
              .toList(),
          cashActuallyPaid: (payload['cashActuallyPaid'] as Object?) ?? '0.00',
          mode: (payload['mode'] as String?) ?? 'PROPORTIONAL',
          manualNets: payload['manualNets'] as List<dynamic>?,
        );
      case 'hlc_parse':
        return _hlcParse((payload['hlc'] as String?) ?? '');
      case 'hlc_compare':
        return _hlcCompare(
          (payload['a'] as String?) ?? '',
          (payload['b'] as String?) ?? '',
        );
      case 'hlc_now':
        return _hlcNow(payload);
      case 'hlc_receive':
        return _hlcReceive(payload);
      case 'merge_oplog_entries':
        return _mergeOplogEntries(payload);
      default:
        throw RustCoreException('Unsupported preview op: $op', op);
    }
  }

  // --------------------------------------------------------------------------
  // Fixed-point Money & Rate Helpers
  // --------------------------------------------------------------------------

  static BigInt _toCents(Object? value) {
    if (value == null) return BigInt.zero;
    if (value is int) return BigInt.from(value) * BigInt.from(100);
    if (value is num) {
      return BigInt.from((value.toDouble() * 100).round());
    }
    final raw = value.toString().trim().replaceAll(',', '');
    if (raw.isEmpty) return BigInt.zero;
    final neg = raw.startsWith('-');
    final body = neg || raw.startsWith('+') ? raw.substring(1) : raw;
    final dotIdx = body.indexOf('.');
    if (dotIdx == -1) {
      final parsed = BigInt.tryParse(body);
      if (parsed != null) {
        final c = parsed * BigInt.from(100);
        return neg ? -c : c;
      }
      final d = double.tryParse(raw) ?? 0.0;
      return BigInt.from((d * 100).round());
    }
    final intStr = body.substring(0, dotIdx);
    final fracStr = body.substring(dotIdx + 1);
    final intVal = BigInt.tryParse(intStr.isEmpty ? '0' : intStr);
    if (intVal != null && RegExp(r'^\d+$').hasMatch(fracStr)) {
      final padded = fracStr.padRight(3, '0');
      var cents = intVal * BigInt.from(100) +
          BigInt.parse(padded.substring(0, 2));
      if (int.parse(padded[2]) >= 5) {
        cents += BigInt.one;
      }
      return neg ? -cents : cents;
    }
    final d = double.tryParse(raw) ?? 0.0;
    return BigInt.from((d * 100).round());
  }

  static String _formatCents(BigInt cents) {
    final neg = cents.isNegative;
    final abs = neg ? -cents : cents;
    final yuan = abs ~/ BigInt.from(100);
    final rem = (abs % BigInt.from(100)).toString().padLeft(2, '0');
    return '${neg ? '-' : ''}$yuan.$rem';
  }

  static double _toDouble(Object? value, [double fallback = 0.0]) {
    if (value == null) return fallback;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().trim()) ?? fallback;
  }

  static String _formatRateStr(Object? value) {
    return _toDouble(value).toStringAsFixed(6);
  }

  static String _roundRateStr(Object? value) {
    final fixed = _toDouble(value).toStringAsFixed(6);
    var trimmed = fixed.replaceFirst(RegExp(r'\.?0+$'), '');
    if (trimmed.isEmpty || trimmed == '-0') trimmed = '0';
    return trimmed;
  }

  // --------------------------------------------------------------------------
  // Arithmetic Formula Evaluator (+ - * / ())
  // --------------------------------------------------------------------------

  static Map<String, dynamic> _evaluateMathFormula(String expr) {
    final cleaned = expr.trim().replaceAll('×', '*').replaceAll('÷', '/');
    if (cleaned.isEmpty) {
      throw RustCoreException('Empty math formula', 'evaluate_math_formula');
    }
    final parser = _MiniExprParser(cleaned);
    final value = parser.parseExpression();
    parser.skipWhitespace();
    if (!parser.isDone) {
      throw RustCoreException(
        'Unexpected token in formula: ${cleaned.substring(parser.pos)}',
        'evaluate_math_formula',
      );
    }
    final cents = BigInt.from((value * 100).round());
    return <String, dynamic>{
      'expression': expr,
      'value': _formatCents(cents),
    };
  }

  // --------------------------------------------------------------------------
  // Quick Input DSL Parser (Preview Fidelity)
  // --------------------------------------------------------------------------

  static Map<String, dynamic> _parseQuickInputDsl(
    String rawText,
    Map<dynamic, dynamic>? context,
  ) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      throw RustCoreException('Empty DSL input', 'parse_quick_input_dsl');
    }

    final projectTags = (context?['projectTags'] as List<dynamic>? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();
    final budgetPools = (context?['budgetPools'] as List<dynamic>? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();

    final isIncome = trimmed.startsWith('+') &&
        !RegExp(r'^\+\s*\d').hasMatch(trimmed);
    var body = isIncome ? trimmed.substring(1).trim() : trimmed;

    // Extract #project tag
    String? projectTagId;
    final tagMatch = RegExp(r'#([^\s+\-]+)').firstMatch(body);
    if (tagMatch != null) {
      final tagToken = tagMatch.group(1)!.trim();
      for (final tag in projectTags) {
        final id = (tag['id'] as String?) ?? '';
        final name = (tag['name'] as String?) ?? '';
        if (id.toLowerCase() == tagToken.toLowerCase() ||
            name.toLowerCase().contains(tagToken.toLowerCase())) {
          projectTagId = id;
          break;
        }
      }
      body = body.replaceRange(tagMatch.start, tagMatch.end, ' ').trim();
    }

    // Extract trailing discount "- 5" or "-5.50"
    var discountCents = BigInt.zero;
    final discMatch =
        RegExp(r'(?:^|\s)-\s*(\d+(?:\.\d{1,2})?)\s*$').firstMatch(body);
    if (discMatch != null && !isIncome) {
      discountCents = _toCents(discMatch.group(1));
      body = body.substring(0, discMatch.start).trim();
    }

    // Split multi-item order on '+'
    final parts = body
        .split('+')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) {
      parts.add(body);
    }

    final parsedItems = <Map<String, dynamic>>[];
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      final numMatch = RegExp(r'(\d+(?:\.\d{1,2})?)\s*$').firstMatch(part);
      final grossCents =
          numMatch != null ? _toCents(numMatch.group(1)) : BigInt.zero;
      var name = numMatch != null
          ? part.substring(0, numMatch.start).trim()
          : part.trim();
      if (name.isEmpty) name = '未命名项目';
      final pool = _matchBudgetPool(name, budgetPools);
      final poolId = pool?['id'] as String? ?? 'POOL_DAILY';
      parsedItems.add(<String, dynamic>{
        'item_name': name,
        'budget_pool_id': poolId,
        'project_tag_id': projectTagId,
        'item_gross': _formatCents(grossCents),
        'allocated_discount': '0.00',
        'item_net': _formatCents(grossCents),
        'is_primary_item': i == 0,
        'raw_formula_expr': numMatch?.group(1),
      });
    }

    var grossSum = BigInt.zero;
    for (final it in parsedItems) {
      grossSum += _toCents(it['item_gross']);
    }
    if (discountCents > grossSum) discountCents = grossSum;
    final netSum = grossSum - discountCents;

    if (parsedItems.length > 1) {
      final allocated = _allocateSplitDiscounts(
        items: parsedItems
            .map((it) => <String, dynamic>{
                  'name': it['item_name'],
                  'gross': it['item_gross'],
                  'budget_pool_id': it['budget_pool_id'],
                  'project_tag_id': it['project_tag_id'],
                  'is_primary': it['is_primary_item'],
                })
            .toList(),
        totalNetPaid: _formatCents(netSum),
        mode: 'PROPORTIONAL',
      );
      for (var i = 0; i < parsedItems.length; i++) {
        parsedItems[i]['item_gross'] = allocated[i]['gross'];
        parsedItems[i]['allocated_discount'] =
            allocated[i]['allocated_discount'];
        parsedItems[i]['item_net'] = allocated[i]['net'];
      }
    } else if (parsedItems.length == 1) {
      parsedItems.first['allocated_discount'] = _formatCents(discountCents);
      parsedItems.first['item_net'] = _formatCents(netSum);
    }

    final allocationMode = parsedItems.length > 1 ? 'PROPORTIONAL' : 'SINGLE';
    return <String, dynamic>{
      'tx_type': isIncome ? 'INCOME' : 'EXPENSE',
      'allocation_mode': allocationMode,
      'total_gross': _formatCents(grossSum),
      'discount': _formatCents(discountCents),
      'total_net': _formatCents(netSum),
      'raw_input_text': rawText,
      'merchant_or_note': parsedItems.map((e) => e['item_name']).join(' + '),
      'items': parsedItems,
    };
  }

  static Map<String, dynamic>? _matchBudgetPool(
    String itemName,
    List<Map<String, dynamic>> budgetPools,
  ) {
    final lower = itemName.toLowerCase();
    for (final pool in budgetPools) {
      final kw = (pool['keywords'] as String?) ?? '';
      for (final token in kw.split(',')) {
        final t = token.trim().toLowerCase();
        if (t.isNotEmpty && lower.contains(t)) {
          return pool;
        }
      }
    }
    for (final pool in budgetPools) {
      if (pool['id'] == 'POOL_DAILY') return pool;
    }
    return budgetPools.isNotEmpty ? budgetPools.first : null;
  }

  // --------------------------------------------------------------------------
  // Split Discount Allocation (Exact Integer Cents)
  // --------------------------------------------------------------------------

  static List<Map<String, dynamic>> _allocateSplitDiscounts({
    required List<Map<String, dynamic>> items,
    required Object totalNetPaid,
    String mode = 'PROPORTIONAL',
    List<dynamic>? manualNets,
  }) {
    if (items.isEmpty) return <Map<String, dynamic>>[];
    final grossList = items.map((it) => _toCents(it['gross'])).toList();
    final totalGross = grossList.fold<BigInt>(BigInt.zero, (a, b) => a + b);
    final targetNet = _toCents(totalNetPaid);
    final totalDisc = totalGross - targetNet;

    final discList = List<BigInt>.filled(items.length, BigInt.zero);
    if (mode == 'MANUAL' && manualNets != null && manualNets.length == items.length) {
      for (var i = 0; i < items.length; i++) {
        discList[i] = grossList[i] - _toCents(manualNets[i]);
      }
    } else if (mode == 'PRIMARY_ONLY') {
      var primaryIdx = items.indexWhere((it) => it['is_primary'] == true);
      if (primaryIdx == -1) primaryIdx = 0;
      discList[primaryIdx] = totalDisc;
    } else {
      // PROPORTIONAL
      if (totalGross > BigInt.zero) {
        var assigned = BigInt.zero;
        for (var i = 0; i < items.length; i++) {
          if (i == items.length - 1) {
            discList[i] = totalDisc - assigned;
          } else {
            final share = (totalDisc * grossList[i]) ~/ totalGross;
            discList[i] = share;
            assigned += share;
          }
        }
      }
    }

    final result = <Map<String, dynamic>>[];
    for (var i = 0; i < items.length; i++) {
      final net = grossList[i] - discList[i];
      result.add(<String, dynamic>{
        ...items[i],
        'gross': _formatCents(grossList[i]),
        'allocated_discount': _formatCents(discList[i]),
        'net': _formatCents(net),
      });
    }
    return result;
  }

  static Map<String, dynamic> _computeOrderAllocation({
    required List<Map<String, dynamic>> items,
    required Object cashActuallyPaid,
    String mode = 'PROPORTIONAL',
    List<dynamic>? manualNets,
  }) {
    final allocated = _allocateSplitDiscounts(
      items: items,
      totalNetPaid: cashActuallyPaid,
      mode: mode,
      manualNets: manualNets,
    );
    var totalGross = BigInt.zero;
    var totalDisc = BigInt.zero;
    var totalNet = BigInt.zero;
    for (final it in allocated) {
      totalGross += _toCents(it['gross']);
      totalDisc += _toCents(it['allocated_discount']);
      totalNet += _toCents(it['net']);
    }
    return <String, dynamic>{
      'total_gross': _formatCents(totalGross),
      'discount': _formatCents(totalDisc),
      'total_net': _formatCents(totalNet),
      'items': allocated,
    };
  }

  // --------------------------------------------------------------------------
  // HLC & Sync OpLog Helpers
  // --------------------------------------------------------------------------

  static Map<String, dynamic> _hlcParse(String hlc) {
    final parts = hlc.contains(':') ? hlc.split(':') : hlc.split('-');
    if (parts.length < 3) {
      return <String, dynamic>{
        'physicalTimeMs': 0,
        'counter': 0,
        'nodeId': hlc,
      };
    }
    return <String, dynamic>{
      'physicalTimeMs': int.tryParse(parts[0]) ?? 0,
      'counter': int.tryParse(parts[1]) ?? 0,
      'nodeId': parts.sublist(2).join('-'),
    };
  }

  static int _hlcCompare(String a, String b) {
    final pa = _hlcParse(a);
    final pb = _hlcParse(b);
    final ta = pa['physicalTimeMs'] as int;
    final tb = pb['physicalTimeMs'] as int;
    if (ta != tb) return ta.compareTo(tb);
    final ca = pa['counter'] as int;
    final cb = pb['counter'] as int;
    if (ca != cb) return ca.compareTo(cb);
    return (pa['nodeId'] as String).compareTo(pb['nodeId'] as String);
  }

  static String _formatHlc(int ms, int counter, String nodeId) =>
      '${ms.toString().padLeft(15, '0')}-${counter.toString().padLeft(4, '0')}-$nodeId';

  static Map<String, dynamic> _hlcNow(Map<String, dynamic> payload) {
    final nodeId = (payload['nodeId'] as String?) ?? 'web-preview';
    final lastMs = (payload['lastPhysicalTimeMs'] as num?)?.toInt() ?? 0;
    final lastCounter = (payload['counter'] as num?)?.toInt() ?? 0;
    final pt = (payload['physicalTimeMs'] as num?)?.toInt() ?? 0;
    final nextMs = pt > lastMs ? pt : lastMs;
    final nextCounter = pt > lastMs ? 0 : lastCounter + 1;
    return <String, dynamic>{
      'hlc': _formatHlc(nextMs, nextCounter, nodeId),
      'lastPhysicalTimeMs': nextMs,
      'counter': nextCounter,
    };
  }

  static Map<String, dynamic> _hlcReceive(Map<String, dynamic> payload) {
    final nodeId = (payload['nodeId'] as String?) ?? 'web-preview';
    final lastMs = (payload['lastPhysicalTimeMs'] as num?)?.toInt() ?? 0;
    final lastCounter = (payload['counter'] as num?)?.toInt() ?? 0;
    final pt = (payload['physicalTimeMs'] as num?)?.toInt() ?? 0;
    final remote = _hlcParse((payload['remoteHlc'] as String?) ?? '');
    final remoteMs = remote['physicalTimeMs'] as int;
    final remoteCounter = remote['counter'] as int;

    var nextMs = pt;
    if (lastMs > nextMs) nextMs = lastMs;
    if (remoteMs > nextMs) nextMs = remoteMs;

    final int nextCounter;
    if (nextMs == lastMs && nextMs == remoteMs) {
      nextCounter = (lastCounter > remoteCounter ? lastCounter : remoteCounter) + 1;
    } else if (nextMs == lastMs) {
      nextCounter = lastCounter + 1;
    } else if (nextMs == remoteMs) {
      nextCounter = remoteCounter + 1;
    } else {
      nextCounter = 0;
    }
    return <String, dynamic>{
      'hlc': _formatHlc(nextMs, nextCounter, nodeId),
      'lastPhysicalTimeMs': nextMs,
      'counter': nextCounter,
    };
  }

  static Map<String, dynamic> _mergeOplogEntries(Map<String, dynamic> payload) {
    final existing = (payload['existingOps'] as List<dynamic>? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();
    final incoming = (payload['incomingOps'] as List<dynamic>? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();
    final merged = <Map<String, dynamic>>[...existing, ...incoming];
    final winners = <String, Map<String, dynamic>>{};
    for (final op in merged) {
      final entityType = (op['entity_type'] ?? op['entityType'] ?? '').toString();
      final entityId = (op['entity_id'] ?? op['entityId'] ?? '').toString();
      final key = '$entityType:$entityId';
      final hlc = (op['hlc'] ?? op['hlc_ts'] ?? '').toString();
      final prev = winners[key];
      if (prev == null ||
          _hlcCompare(hlc, (prev['hlc'] ?? prev['hlc_ts'] ?? '').toString()) >= 0) {
        winners[key] = op;
      }
    }
    return <String, dynamic>{
      'mergedOps': merged,
      'winningEntities': winners,
      'conflicts': <Map<String, dynamic>>[],
    };
  }
}

class _MiniExprParser {
  _MiniExprParser(this.input);

  final String input;
  int pos = 0;

  bool get isDone => pos >= input.length;

  void skipWhitespace() {
    while (pos < input.length && input[pos].trim().isEmpty) {
      pos++;
    }
  }

  double parseExpression() {
    var left = parseTerm();
    while (true) {
      skipWhitespace();
      if (pos < input.length && input[pos] == '+') {
        pos++;
        left += parseTerm();
      } else if (pos < input.length && input[pos] == '-') {
        pos++;
        left -= parseTerm();
      } else {
        break;
      }
    }
    return left;
  }

  double parseTerm() {
    var left = parseFactor();
    while (true) {
      skipWhitespace();
      if (pos < input.length && input[pos] == '*') {
        pos++;
        left *= parseFactor();
      } else if (pos < input.length && input[pos] == '/') {
        pos++;
        final right = parseFactor();
        if (right == 0) {
          throw RustCoreException('Division by zero', 'evaluate_math_formula');
        }
        left /= right;
      } else {
        break;
      }
    }
    return left;
  }

  double parseFactor() {
    skipWhitespace();
    if (pos < input.length && input[pos] == '+') {
      pos++;
      return parseFactor();
    }
    if (pos < input.length && input[pos] == '-') {
      pos++;
      return -parseFactor();
    }
    if (pos < input.length && input[pos] == '(') {
      pos++;
      final val = parseExpression();
      skipWhitespace();
      if (pos < input.length && input[pos] == ')') {
        pos++;
      }
      return val;
    }
    final start = pos;
    while (pos < input.length &&
        (RegExp(r'[\d.]').hasMatch(input[pos]))) {
      pos++;
    }
    if (start == pos) {
      throw RustCoreException(
        'Expected number at position $pos in "$input"',
        'evaluate_math_formula',
      );
    }
    return double.parse(input.substring(start, pos));
  }
}

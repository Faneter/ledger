// ignore_for_file: avoid_relative_lib_imports

import 'dart:convert';
import 'dart:io';

import '../lib/src/ledger_engine.dart';
import '../lib/src/rust_bridge.dart';

int _passed = 0;
int _failed = 0;

void check(bool condition, String message) {
  if (condition) {
    _passed += 1;
  } else {
    _failed += 1;
    stderr.writeln('FAIL: $message');
  }
}

void checkEq(Object? actual, Object? expected, String label) {
  if (jsonEncode(actual) == jsonEncode(expected)) {
    _passed += 1;
  } else {
    _failed += 1;
    stderr.writeln('FAIL [$label]:\n  expected: $expected\n  actual:   $actual');
  }
}

String _divDecimalString28(String aStr, String bStr) {
  ({BigInt coeff, int scale}) parseParts(String raw) {
    final t = raw.trim();
    final neg = t.startsWith('-');
    final body = (neg || t.startsWith('+')) ? t.substring(1) : t;
    final dot = body.indexOf('.');
    if (dot == -1) {
      final v = BigInt.parse(body);
      return (coeff: neg ? -v : v, scale: 0);
    }
    final i = body.substring(0, dot);
    final f = body.substring(dot + 1);
    final v = BigInt.parse('${i.isEmpty ? '0' : i}$f');
    return (coeff: neg ? -v : v, scale: f.length);
  }

  final pa = parseParts(aStr);
  final pb = parseParts(bStr);
  const targetScale = 28;
  final shift = targetScale - pa.scale + pb.scale;
  final numScaled = shift >= 0
      ? pa.coeff * BigInt.from(10).pow(shift)
      : pa.coeff ~/ BigInt.from(10).pow(-shift);
  final q = numScaled ~/ pb.coeff;
  final neg = q.isNegative;
  final absStr = q.abs().toString().padLeft(targetScale + 1, '0');
  final intPart = absStr.substring(0, absStr.length - targetScale);
  final fracPart = absStr.substring(absStr.length - targetScale);
  return '${neg ? '-' : ''}$intPart.$fracPart';
}

void main() {
  final goldenFile = File('docs/golden_test_cases.json');
  if (!goldenFile.existsSync()) {
    stderr.writeln(
      'Cannot find docs/golden_test_cases.json from ${Directory.current.path}',
    );
    exitCode = 1;
    return;
  }

  final golden =
      jsonDecode(goldenFile.readAsStringSync()) as Map<String, dynamic>;
  final meta = golden['meta'] as Map<String, dynamic>;
  final suites = golden['suites'] as Map<String, dynamic>;
  final seedTags = (meta['seed_project_tags'] as List<dynamic>)
      .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
      .toList();
  final seedPools = (meta['seed_budget_pools'] as List<dynamic>)
      .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
      .toList();

  final bridge = RustCoreBridge.instance();

  // Suite 1: money_rounding_and_helpers
  for (final rawCase in suites['money_rounding_and_helpers'] as List<dynamic>) {
    final c = rawCase as Map<String, dynamic>;
    final id = c['id'] as String;
    final fnName = c['fn'] as String;
    final input = c['input'];
    final expected = c['expected'];
    switch (fnName) {
      case 'roundCny':
        checkEq(bridge.formatCny(input as Object), expected, 'money:$id');
        break;
      case 'roundRate':
        final rawStr = input as String;
        final val = rawStr.contains('/')
            ? _divDecimalString28(
                rawStr.split('/')[0].trim(),
                rawStr.split('/')[1].trim(),
              )
            : rawStr;
        checkEq(bridge.formatRate(val), expected, 'money:$id');
        break;
      case 'sumCny':
        final list = (input as List<dynamic>).cast<Object>();
        checkEq(bridge.sumCny(list), expected, 'money:$id');
        break;
      case 'equalsCny':
        final pair = input as List<dynamic>;
        checkEq(
          bridge.equalsCny(pair[0] as Object, pair[1] as Object),
          expected,
          'money:$id',
        );
        break;
      case 'generateVoucherTitle':
        break;
      default:
        check(false, 'Unknown money helper fn: $fnName');
    }
  }

  // Suite 2: math_formula_eval
  for (final rawCase in suites['math_formula_eval'] as List<dynamic>) {
    final c = rawCase as Map<String, dynamic>;
    final id = c['id'] as String;
    final expr = (c['input'] as Map<String, dynamic>)['expr'] as String;
    final exp = c['expected'] as Map<String, dynamic>;
    final got = bridge.evaluateMathFormula(expr);
    checkEq(got['gross'], exp['gross'], 'math:$id.gross');
    checkEq(got['discount'], exp['discount'], 'math:$id.discount');
    checkEq(got['net'], exp['net'], 'math:$id.net');
  }

  // Suite 3: dsl_parser
  for (final rawCase in suites['dsl_parser'] as List<dynamic>) {
    final c = rawCase as Map<String, dynamic>;
    final id = c['id'] as String;
    final input = c['input'] as Map<String, dynamic>;
    final got = bridge.parseQuickInputDsl(
      input['rawText'] as String,
      projectTags: seedTags,
      budgetPools: seedPools,
    );
    final exp = c['expected'] as Map<String, dynamic>;
    for (final entry in exp.entries) {
      if (entry.key == 'items') {
        final gotItems =
            (got['items'] as List<dynamic>).cast<Map<String, dynamic>>();
        final expItems =
            (entry.value as List<dynamic>).cast<Map<String, dynamic>>();
        checkEq(gotItems.length, expItems.length, 'dsl:$id.items.len');
        for (var i = 0; i < expItems.length; i++) {
          for (final kv in expItems[i].entries) {
            checkEq(gotItems[i][kv.key], kv.value, 'dsl:$id.items[$i].${kv.key}');
          }
        }
      } else {
        checkEq(got[entry.key], entry.value, 'dsl:$id.${entry.key}');
      }
    }
  }

  // Suite 4: split_discount_allocation
  for (final rawCase in suites['split_discount_allocation'] as List<dynamic>) {
    final c = rawCase as Map<String, dynamic>;
    final id = c['id'] as String;
    final input = c['input'] as Map<String, dynamic>;
    final items = (input['items'] as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();
    final manual = input['manualNets'] != null
        ? (input['manualNets'] as List<dynamic>).cast<Object>()
        : null;
    final got = bridge.allocateSplitDiscounts(
      items: items,
      totalNetPaid: input['totalNetPaid'] as Object,
      mode: (input['mode'] as String?) ?? 'PROPORTIONAL',
      manualNets: manual,
    );
    final exp = (c['expected'] as List<dynamic>).cast<Map<String, dynamic>>();
    checkEq(got.length, exp.length, 'split:$id.len');
    for (var i = 0; i < exp.length; i++) {
      for (final kv in exp[i].entries) {
        checkEq(got[i][kv.key], kv.value, 'split:$id[$i].${kv.key}');
      }
    }
  }

  // End-to-end v2 Scenario 1: Split discount conservation & edit rescale
  {
    final engine = FlutterLedgerEngine(bridge: bridge, seedDemoData: true);
    final tx = engine.recordFromDsl(
      '牛奶 28 #饮食 + 晾衣架 12 #日用 + 排针 15 #电子 = 50',
      txDate: '2026-11-15',
    );
    final h = tx['header'] as Map<String, dynamic>;
    checkEq(h['total_gross'], '55.00', 'v2.split.total_gross');
    checkEq(h['discount'], '5.00', 'v2.split.discount');
    checkEq(h['total_net'], '50.00', 'v2.split.total_net');
    checkEq(h.containsKey('platform_discount'), false, 'v2.split.no_platform_discount');
    checkEq(h.containsKey('payment_discount'), false, 'v2.split.no_payment_discount');
    checkEq(h.containsKey('original_currency'), false, 'v2.split.no_fx_currency');
    final nets = (tx['items'] as List<dynamic>)
        .map((i) => (i as Map<String, dynamic>)['item_net'])
        .toList();
    checkEq(nets, <String>['25.45', '10.91', '13.64'], 'v2.split.item_nets');

    final updated = engine.updateTransaction(
      h['id'] as String,
      <String, dynamic>{'discount': '10.00'},
    );
    final uh = updated['header'] as Map<String, dynamic>;
    checkEq(uh['discount'], '10.00', 'v2.split_edit.discount');
    checkEq(uh['total_net'], '45.00', 'v2.split_edit.total_net');
    final sumAfter = bridge.sumCny(
      (updated['items'] as List<dynamic>)
          .map((i) => (i as Map<String, dynamic>)['item_net'] as Object)
          .toList(),
    );
    checkEq(sumAfter, '45.00', 'v2.split_edit.items_sum');
  }

  // End-to-end v2 Scenario 2: Dynamic month-chain rollover, backdated edit, RESET/ACCUMULATE & project exemption
  {
    final engine = FlutterLedgerEngine(bridge: bridge);
    engine.upsertBudgetPool(
      id: 'POOL_DAILY',
      name: '日常',
      poolType: 'DAILY',
      rolloverStrategy: 'ACCUMULATE',
      isMonthlyBudget: true,
    );
    engine.upsertBudgetPool(
      id: 'POOL_FLEX',
      name: '弹性',
      poolType: 'FLEX',
      rolloverStrategy: 'RESET',
      isMonthlyBudget: true,
    );
    engine.setMonthlyBudget(
      yearMonth: '2026-11',
      poolId: 'POOL_DAILY',
      baseAllocation: '600.00',
    );
    engine.setMonthlyBudget(
      yearMonth: '2026-11',
      poolId: 'POOL_FLEX',
      baseAllocation: '400.00',
    );

    final tx = engine.recordManualTransaction(
      amount: '100.00',
      budgetPoolId: 'POOL_DAILY',
      merchantOrNote: '食堂午餐',
      txDate: '2026-11-10',
    );
    engine.recordManualTransaction(
      amount: '150.00',
      budgetPoolId: 'POOL_FLEX',
      merchantOrNote: '耳机',
      txDate: '2026-11-12',
    );

    final dec1 = engine.getMonthlyBudgetStatus('2026-12');
    checkEq(
      dec1.firstWhere((p) => p['pool_id'] == 'POOL_DAILY')['rollover_from_prev'],
      '500.00',
      'v2.rollover.dec1.daily',
    );
    checkEq(
      dec1.firstWhere((p) => p['pool_id'] == 'POOL_FLEX')['rollover_from_prev'],
      '0.00',
      'v2.rollover.dec1.flex_reset',
    );

    // Backdated edit in 2026-11 propagates dynamically to 2026-12 & 2027-01
    engine.updateTransaction(
      (tx['header'] as Map<String, dynamic>)['id'] as String,
      <String, dynamic>{'total_gross': '200.00', 'discount': '0.00'},
    );
    final dec2 = engine.getMonthlyBudgetStatus('2026-12');
    checkEq(
      dec2.firstWhere((p) => p['pool_id'] == 'POOL_DAILY')['rollover_from_prev'],
      '400.00',
      'v2.rollover.dec2.daily_after_edit',
    );
    final jan = engine.getMonthlyBudgetStatus('2027-01');
    checkEq(
      jan.firstWhere((p) => p['pool_id'] == 'POOL_DAILY')['rollover_from_prev'],
      '1000.00',
      'v2.rollover.jan.daily',
    );

    // Project tag date normalization & monthly pool exemption
    final proj = engine.upsertProjectTag(
      id: 'TAG_PROJ',
      name: '专项测试',
      targetBudget: '1000.00',
      startDate: '2026-12-1',
      endDate: '2027-1-5',
    );
    checkEq(proj['start_date'], '2026-12-01', 'v2.project.start_date_norm');
    checkEq(proj['end_date'], '2027-01-05', 'v2.project.end_date_norm');

    engine.recordManualTransaction(
      amount: '300.00',
      budgetPoolId: 'POOL_FLEX',
      projectTagId: 'TAG_PROJ',
      merchantOrNote: '专项大件',
      txDate: '2026-12-20',
    );
    final dec3 = engine.getMonthlyBudgetStatus('2026-12');
    checkEq(
      dec3.firstWhere((p) => p['pool_id'] == 'POOL_FLEX')['spent_net'],
      '0.00',
      'v2.project.exempt_from_monthly_pool',
    );
  }

  // Extra check: HLC monotonicity & LWW sync merge across two Dart engines
  {
    final eA = FlutterLedgerEngine(
      bridge: bridge,
      nodeId: 'phone-a',
      seedDemoData: true,
    );
    final eB = FlutterLedgerEngine(
      bridge: bridge,
      nodeId: 'web-b',
      seedDemoData: true,
    );
    final txA = eA.recordFromDsl('咖啡 18 #饮食', txDate: '2026-11-15');
    final syncRes = eB.processSync(eA.syncOplog);
    check(syncRes['acceptedCount'] == 1, 'hlc_sync.acceptedCount');
    checkEq(eB.getRecentTransactions(10).length, 1, 'hlc_sync.replicated_tx_count');
    final txB = eB.getRecentTransactions(10).first;
    checkEq(
      (txB['header'] as Map<String, dynamic>)['id'],
      (txA['header'] as Map<String, dynamic>)['id'],
      'hlc_sync.replicated_tx_id',
    );
  }

  stdout.writeln(
    'Dart Rust-FFI Golden Verification: $_passed assertions passed, $_failed failed.',
  );
  if (_failed > 0) {
    exitCode = 1;
  }
}

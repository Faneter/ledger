import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';

FlutterLedgerEngine _createNovEngine() {
  final engine = FlutterLedgerEngine();
  engine.upsertBudgetPool(
    id: 'POOL_DAILY',
    name: '日常',
    poolType: 'DAILY',
    rolloverStrategy: 'ACCUMULATE',
    isMonthlyBudget: true,
  );
  engine.setMonthlyBudget(
    yearMonth: '2026-11',
    poolId: 'POOL_DAILY',
    baseAllocation: '500.00',
  );
  engine.recordManualTransaction(
    amount: '120.00',
    budgetPoolId: 'POOL_DAILY',
    merchantOrNote: '餐饮消费',
    txDate: '2026-11-10',
  );
  return engine;
}

Map<String, dynamic> _statusFor(
  FlutterLedgerEngine engine,
  String yearMonth,
  String poolId,
) {
  return engine
      .getMonthlyBudgetStatus(yearMonth)
      .firstWhere((row) => row['pool_id'] == poolId);
}

void main() {
  group('Dynamic month-chain budget rollover (v2)', () {
    test(
        'editing baseAllocation in 2026-12 preserves derived rollover_from_prev and propagates to 2027-01',
        () {
      final engine = _createNovEngine();

      final decBefore = _statusFor(engine, '2026-12', 'POOL_DAILY');
      expect(decBefore['base_allocation'], '500.00');
      expect(decBefore['rollover_from_prev'], '380.00');
      expect(decBefore['total_available_budget'], '880.00');

      final janBefore = _statusFor(engine, '2027-01', 'POOL_DAILY');
      expect(janBefore['rollover_from_prev'], '880.00');

      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_DAILY',
        baseAllocation: '600.00',
      );

      final decAfter = _statusFor(engine, '2026-12', 'POOL_DAILY');
      expect(decAfter['base_allocation'], '600.00');
      expect(decAfter['rollover_from_prev'], '380.00');
      expect(decAfter['total_available_budget'], '980.00');

      final janAfter = _statusFor(engine, '2027-01', 'POOL_DAILY');
      expect(janAfter['rollover_from_prev'], '980.00');
    });

    test(
        'backdated transaction add, edit, and delete in 2026-11 immediately update 2026-12 and 2027-01',
        () {
      final engine = _createNovEngine();
      final tx = engine.recordManualTransaction(
        amount: '80.00',
        budgetPoolId: 'POOL_DAILY',
        merchantOrNote: '补记午餐',
        txDate: '2026-11-20',
      );
      final txId = (tx['header'] as Map<String, dynamic>)['id'] as String;

      expect(
        _statusFor(engine, '2026-12', 'POOL_DAILY')['rollover_from_prev'],
        '300.00',
      );
      expect(
        _statusFor(engine, '2027-01', 'POOL_DAILY')['rollover_from_prev'],
        '800.00',
      );

      engine.updateTransaction(txId, <String, dynamic>{'total_gross': '100.00'});
      expect(
        _statusFor(engine, '2026-12', 'POOL_DAILY')['rollover_from_prev'],
        '280.00',
      );
      expect(
        _statusFor(engine, '2027-01', 'POOL_DAILY')['rollover_from_prev'],
        '780.00',
      );

      engine.deleteTransaction(txId);
      expect(
        _statusFor(engine, '2026-12', 'POOL_DAILY')['rollover_from_prev'],
        '380.00',
      );
      expect(
        _statusFor(engine, '2027-01', 'POOL_DAILY')['rollover_from_prev'],
        '880.00',
      );
    });

    test(
        'creating a new pool in a new month starts at 0.00 rollover without disturbing existing pools',
        () {
      final engine = _createNovEngine();

      engine.upsertBudgetPool(
        id: 'POOL_NEW',
        name: '新增池',
        poolType: 'FLEX',
        rolloverStrategy: 'ACCUMULATE',
        isMonthlyBudget: true,
      );
      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_NEW',
        baseAllocation: '200.00',
      );

      final newPoolDec = _statusFor(engine, '2026-12', 'POOL_NEW');
      expect(newPoolDec['base_allocation'], '200.00');
      expect(newPoolDec['rollover_from_prev'], '0.00');
      expect(newPoolDec['total_available_budget'], '200.00');

      final dailyDec = _statusFor(engine, '2026-12', 'POOL_DAILY');
      expect(dailyDec['rollover_from_prev'], '380.00');
      expect(dailyDec['total_available_budget'], '880.00');
    });

    test(
        'changing rolloverStrategy between RESET and ACCUMULATE updates derived rollover immediately',
        () {
      final engine = _createNovEngine();
      expect(
        _statusFor(engine, '2026-12', 'POOL_DAILY')['rollover_from_prev'],
        '380.00',
      );

      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        rolloverStrategy: 'RESET',
      );
      final resetDec = _statusFor(engine, '2026-12', 'POOL_DAILY');
      expect(resetDec['rollover_from_prev'], '0.00');
      expect(resetDec['total_available_budget'], '500.00');

      engine.upsertBudgetPool(
        id: 'POOL_DAILY',
        rolloverStrategy: 'ACCUMULATE',
      );
      final accDec = _statusFor(engine, '2026-12', 'POOL_DAILY');
      expect(accDec['rollover_from_prev'], '380.00');
      expect(accDec['total_available_budget'], '880.00');
    });
  });
}

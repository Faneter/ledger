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
  group('Monthly budget rollover preservation', () {
    test(
        'editing baseAllocation in a rolled-over month preserves rollover_from_prev and cascades forward',
        () {
      final engine = _createNovEngine();

      expect(engine.ensureAutoRolloverForMonth('2026-12'), isTrue);
      expect(engine.ensureAutoRolloverForMonth('2027-01'), isTrue);

      final decBefore = _statusFor(engine, '2026-12', 'POOL_DAILY');
      expect(decBefore['base_allocation'], '500.00');
      expect(decBefore['rollover_from_prev'], '380.00');
      expect(decBefore['total_available_budget'], '880.00');

      final janBefore = _statusFor(engine, '2027-01', 'POOL_DAILY');
      expect(janBefore['rollover_from_prev'], '880.00');

      // Edit December's base allocation without passing rolloverFromPrev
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
        'creating a new pool in a new month starts at 0.00 rollover without disturbing existing pools',
        () {
      final engine = _createNovEngine();
      engine.ensureAutoRolloverForMonth('2026-12');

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

    test('explicitly passing rolloverFromPrev applies the override', () {
      final engine = _createNovEngine();
      engine.ensureAutoRolloverForMonth('2026-12');

      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_DAILY',
        baseAllocation: '550.00',
        rolloverFromPrev: '100.00',
      );

      final dec = _statusFor(engine, '2026-12', 'POOL_DAILY');
      expect(dec['base_allocation'], '550.00');
      expect(dec['rollover_from_prev'], '100.00');
      expect(dec['total_available_budget'], '650.00');
    });

    test(
        'changing rolloverStrategy via upsertBudgetPool recomputes existing next-month rollover',
        () {
      final engine = _createNovEngine();
      engine.ensureAutoRolloverForMonth('2026-12');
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

    test(
        'ensureAutoRolloverForMonth repairs a wiped rollover_from_prev row and is idempotent afterwards',
        () {
      final engine = _createNovEngine();
      engine.ensureAutoRolloverForMonth('2026-12');

      // Simulate legacy bug where rollover_from_prev was wiped to 0.00
      engine.setMonthlyBudget(
        yearMonth: '2026-12',
        poolId: 'POOL_DAILY',
        baseAllocation: '500.00',
        rolloverFromPrev: '0.00',
      );
      expect(
        _statusFor(engine, '2026-12', 'POOL_DAILY')['total_available_budget'],
        '500.00',
      );

      expect(engine.ensureAutoRolloverForMonth('2026-12'), isTrue);
      final repaired = _statusFor(engine, '2026-12', 'POOL_DAILY');
      expect(repaired['rollover_from_prev'], '380.00');
      expect(repaired['total_available_budget'], '880.00');

      // Second call makes no changes
      expect(engine.ensureAutoRolloverForMonth('2026-12'), isFalse);
    });
  });
}

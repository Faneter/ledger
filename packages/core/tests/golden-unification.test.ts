import fs from 'node:fs';
import path from 'node:path';
import { describe, it, expect } from 'vitest';
import {
  roundCny,
  roundRate,
  sumCny,
  equalsCny,
  evaluateMathFormula,
  parseQuickInputDsl,
  allocateSplitDiscounts,
  mergeOpLogEntries,
  toDecimal,
  type AllocationMode,
} from '../src/index.js';
import { LedgerRepository } from '../../db/src/ledger-repository.js';

const goldenPath = path.resolve(
  import.meta.dirname,
  '../../../docs/golden_test_cases.json'
);
const golden = JSON.parse(fs.readFileSync(goldenPath, 'utf8')) as {
  meta: {
    seed_budget_pools: any[];
    seed_project_tags: any[];
  };
  suites: Record<string, any[]>;
};

describe('Golden Unification (v2): Rust WASM (@ledger/core) + Server (LedgerRepository)', () => {
  it('matches all pure golden suites in @ledger/core (Rust WASM)', () => {
    const { meta, suites } = golden;

    for (const c of suites.money_rounding_and_helpers) {
      if (c.fn === 'roundCny') {
        expect(roundCny(c.input).toFixed(2)).toBe(c.expected);
      } else if (c.fn === 'roundRate') {
        const [a, b] = (c.input as string).split('/').map((s) => s.trim());
        const val = b ? toDecimal(a).div(toDecimal(b)) : toDecimal(a);
        expect(roundRate(val).toFixed(6)).toBe(c.expected);
      } else if (c.fn === 'sumCny') {
        expect(sumCny(c.input).toFixed(2)).toBe(c.expected);
      } else if (c.fn === 'equalsCny') {
        expect(equalsCny(c.input[0], c.input[1])).toBe(c.expected);
      }
    }

    for (const c of suites.math_formula_eval) {
      expect(evaluateMathFormula(c.input.expr)).toEqual(c.expected);
    }

    for (const c of suites.dsl_parser) {
      const got = parseQuickInputDsl(c.input.rawText, {
        projectTags: meta.seed_project_tags,
        budgetPools: meta.seed_budget_pools,
        txDate: c.input.txDate,
      });
      for (const [k, v] of Object.entries(c.expected)) {
        if (k === 'items') {
          expect(got.items.length).toBe((v as any[]).length);
          (v as any[]).forEach((ei, idx) => {
            expect(got.items[idx]).toMatchObject(ei);
          });
        } else {
          expect((got as any)[k]).toEqual(v);
        }
      }
    }

    for (const c of suites.split_discount_allocation) {
      const got = allocateSplitDiscounts(
        c.input.items,
        c.input.totalNetPaid,
        (c.input.mode ?? 'PROPORTIONAL') as AllocationMode,
        c.input.manualNets
      );
      expect(got.length).toBe(c.expected.length);
      c.expected.forEach((ei: any, idx: number) => {
        expect(got[idx]).toMatchObject(ei);
      });
    }
  });

  it('persists DSL split orders with single discount and enforces conservation', () => {
    const repo = new LedgerRepository(':memory:', 'server-v2');
    const tx = repo.recordFromDsl(
      '牛奶 28 #饮食 + 晾衣架 12 #日用 + 排针 15 #电子 = 50',
      '2026-11-15'
    );
    expect(tx.header.total_gross).toBe('55.00');
    expect(tx.header.discount).toBe('5.00');
    expect(tx.header.total_net).toBe('50.00');
    expect(tx.items.map((i) => i.item_net)).toEqual(['25.45', '10.91', '13.64']);

    const updated = repo.updateTransaction(tx.header.id, {
      discount: '10.00',
    });
    expect(updated.header.total_net).toBe('45.00');
    expect(updated.items.reduce((s, i) => s + Number(i.item_net), 0).toFixed(2)).toBe('45.00');

    expect(() =>
      repo.recordTransaction({
        header: {
          tx_date: '2026-11-15',
          tx_type: 'EXPENSE',
          total_gross: '50.00',
          discount: '10.00',
          total_net: '45.00',
          allocation_mode: 'SINGLE',
          raw_input_text: null,
          merchant_or_note: 'bad',
        },
        items: [],
      })
    ).toThrow(/Header conservation violation/);
  });

  it('computes dynamic month-chain rollover across months and reacts to backdated edits', () => {
    const repo = new LedgerRepository(':memory:', 'server-roll');
    repo.upsertBudgetPool({ id: 'POOL_DAILY', name: '日常', pool_type: 'DAILY', rollover_strategy: 'ACCUMULATE' });
    repo.upsertBudgetPool({ id: 'POOL_FLEX', name: '弹性', pool_type: 'FLEX', rollover_strategy: 'RESET' });

    repo.upsertMonthlyBudget({ year_month: '2026-11', pool_id: 'POOL_DAILY', base_allocation: '600.00' });
    repo.upsertMonthlyBudget({ year_month: '2026-11', pool_id: 'POOL_FLEX', base_allocation: '400.00' });
    repo.upsertMonthlyBudget({ year_month: '2026-11', pool_id: 'POOL_FIXED', base_allocation: '200.00' });
    repo.upsertMonthlyBudget({ year_month: '2026-11', pool_id: 'POOL_EMERGENCY', base_allocation: '100.00' });

    const tx = repo.recordFromDsl('食堂午餐 100 #日常', '2026-11-10');
    repo.recordFromDsl('耳机 150 #弹性', '2026-11-12');

    // 2026-12 inherits base allocations automatically; DAILY rolls over 500, FLEX resets to 0
    const dec1 = repo.getMonthlyBudgetStatus('2026-12', '2026-12-15');
    expect(dec1.pools.find((p) => p.pool_id === 'POOL_DAILY')?.rollover_from_prev).toBe('500.00');
    expect(dec1.pools.find((p) => p.pool_id === 'POOL_FLEX')?.rollover_from_prev).toBe('0.00');

    // Backdated edit in 2026-11 immediately updates 2026-12 & 2027-01 dynamically
    repo.updateTransaction(tx.header.id, { total_gross: '200.00', discount: '0.00' });
    const dec2 = repo.getMonthlyBudgetStatus('2026-12', '2026-12-15');
    expect(dec2.pools.find((p) => p.pool_id === 'POOL_DAILY')?.rollover_from_prev).toBe('400.00');
    const jan = repo.getMonthlyBudgetStatus('2027-01', '2027-01-10');
    expect(jan.pools.find((p) => p.pool_id === 'POOL_DAILY')?.rollover_from_prev).toBe('1000.00');

    // Project tag exemption: does not deduct monthly pool
    repo.upsertProjectTag({ id: 'TAG_PROJ', name: '专项测试', tag_type: 'PROJECT', target_budget: '1000.00', start_date: '2026-12-1', end_date: '2027-1-5' });
    const projTag = repo.getMetadata().projectTags.find((t) => t.id === 'TAG_PROJ')!;
    expect(projTag.start_date).toBe('2026-12-01');
    expect(projTag.end_date).toBe('2027-01-05');

    repo.recordManualTransaction({
      tx_type: 'EXPENSE',
      tx_date: '2026-12-20',
      amount: '300.00',
      budget_pool_id: 'POOL_FLEX',
      project_tag_id: 'TAG_PROJ',
      merchant_or_note: '专项大件',
    });
    const dec3 = repo.getMonthlyBudgetStatus('2026-12', '2026-12-25');
    expect(dec3.pools.find((p) => p.pool_id === 'POOL_FLEX')?.spent_net).toBe('0.00');
  });

  it('merges oplogs cleanly via Rust mergeOpLogEntries', () => {
    const server = new LedgerRepository(':memory:', 'server-sync');
    const tx = server.recordFromDsl('同步测试 25 #饮食', '2026-11-15');
    const ops = server.getOpLogs();
    const merged = mergeOpLogEntries([], ops);
    expect(merged.winningEntities.get(`TRANSACTION:${tx.header.id}`)?.entity_id).toBe(tx.header.id);
  });
});

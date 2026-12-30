import { describe, it, expect } from 'vitest';
import {
  evaluateMathFormula,
  parseQuickInputDsl,
  DEFAULT_BUDGET_POOLS,
  DEFAULT_PROJECT_TAGS,
} from '../src/dsl-parser.js';

describe('Quick-Parse Input DSL Compiler (v2: pool-routed, single discount, CNY-only)', () => {
  describe('Seed Constants', () => {
    it('DEFAULT_BUDGET_POOLS should cover the 4 monthly pools with keywords', () => {
      expect(DEFAULT_BUDGET_POOLS).toHaveLength(4);
      const daily = DEFAULT_BUDGET_POOLS.find((p) => p.id === 'POOL_DAILY');
      expect(daily?.keywords).toContain('塔斯汀');
      expect(daily?.keywords).toContain('华莱士');
      expect(daily?.rollover_strategy).toBe('ACCUMULATE');
    });

    it('DEFAULT_PROJECT_TAGS should cover default scene/stock tags', () => {
      expect(DEFAULT_PROJECT_TAGS.some((t) => t.id === 'TAG_MCU_LAB')).toBe(true);
      expect(DEFAULT_PROJECT_TAGS.some((t) => t.id === 'TAG_STOCK_EAT')).toBe(true);
    });
  });

  describe('evaluateMathFormula', () => {
    it('evaluates plain numbers, ops, discounts, and parentheses', () => {
      expect(evaluateMathFormula('28')).toEqual({ gross: '28.00', discount: '0.00', net: '28.00' });
      expect(evaluateMathFormula('3.5*2')).toEqual({ gross: '7.00', discount: '0.00', net: '7.00' });
      expect(evaluateMathFormula('16.8-0.15')).toEqual({ gross: '16.80', discount: '0.15', net: '16.65' });
      expect(evaluateMathFormula('20-1.08*3')).toEqual({ gross: '20.00', discount: '3.24', net: '16.76' });
      expect(evaluateMathFormula('50 - (5 + 3)')).toEqual({ gross: '50.00', discount: '8.00', net: '42.00' });
      expect(() => evaluateMathFormula('10 / 0')).toThrow('Division by zero');
      expect(() => evaluateMathFormula('')).toThrow('Empty arithmetic expression');
    });
  });

  describe('Standard DSL Scenarios', () => {
    it('Scenario 1: Multi-item with inline reductions and single discount field', () => {
      const input = '咸蛋黄拌面 16.8-0.15 + 饭卡充值 20-1.08*3 #饮食';
      const result = parseQuickInputDsl(input);

      expect(result.tx_type).toBe('EXPENSE');
      expect(result.total_gross).toBe('36.80');
      expect(result.discount).toBe('3.39');
      expect(result.total_net).toBe('33.41');
      expect(result.allocation_mode).toBe('MANUAL');
      expect((result as any).platform_discount).toBeUndefined();
      expect((result as any).payment_discount).toBeUndefined();
      expect((result as any).original_currency).toBeUndefined();
      expect(result.items).toHaveLength(2);
      expect(result.items[0].budget_pool_id).toBe('POOL_DAILY');
      expect((result.items[0] as any).category_id).toBeUndefined();
      expect(result.items[0].item_net).toBe('16.65');
      expect(result.items[1].item_net).toBe('16.76');
    });

    it('Scenario 2: Cross-pool split order with proportional tail difference', () => {
      const input = '牛奶 28 #饮食 + 晾衣架 12 #日用 + 排针 15 #电子 = 50 @招行信用卡';
      const result = parseQuickInputDsl(input);

      expect(result.total_gross).toBe('55.00');
      expect(result.discount).toBe('5.00');
      expect(result.total_net).toBe('50.00');
      expect(result.allocation_mode).toBe('PROPORTIONAL');
      expect(result.items[0]).toMatchObject({ item_name: '牛奶', budget_pool_id: 'POOL_DAILY', allocated_discount: '2.55', item_net: '25.45' });
      expect(result.items[1]).toMatchObject({ item_name: '晾衣架', budget_pool_id: 'POOL_FLEX', allocated_discount: '1.09', item_net: '10.91' });
      expect(result.items[2]).toMatchObject({ item_name: '排针', budget_pool_id: 'POOL_FLEX', allocated_discount: '1.36', item_net: '13.64' });
    });

    it('auto-routes budget_pool_id by pool keywords without explicit #tag', () => {
      expect(parseQuickInputDsl('塔斯汀汉堡 18.5').items[0].budget_pool_id).toBe('POOL_DAILY');
      expect(parseQuickInputDsl('洗衣液 29.9').items[0].budget_pool_id).toBe('POOL_DAILY');
      expect(parseQuickInputDsl('移动话费 50').items[0].budget_pool_id).toBe('POOL_FIXED');
      expect(parseQuickInputDsl('打车 25').items[0].budget_pool_id).toBe('POOL_FLEX');
      expect(parseQuickInputDsl('维生素 12').items[0].budget_pool_id).toBe('POOL_EMERGENCY');
    });

    it('supports custom budgetPool keywords and #pool_name tags', () => {
      const customPools = [
        {
          id: 'POOL_CUSTOM_STUDY',
          name: '学习池',
          pool_type: 'FLEX' as const,
          is_monthly_budget: true,
          rollover_strategy: 'RESET' as const,
          description: null,
          keywords: '微积分,数电,模电',
          sort_order: 1,
        },
      ];
      expect(parseQuickInputDsl('数电课本 15', { budgetPools: customPools }).items[0].budget_pool_id).toBe('POOL_CUSTOM_STUDY');
      expect(parseQuickInputDsl('奶茶 15 #学习池', { budgetPools: customPools }).items[0].budget_pool_id).toBe('POOL_CUSTOM_STUDY');
    });

    it('supports *primary marker and compound overrides (=, +=, -=, *=, /=)', () => {
      const p = parseQuickInputDsl('*MSPM0开发板 98 #电子 + 凑单零食 3 #饮食 = 91');
      expect(p.allocation_mode).toBe('PRIMARY_ITEM');
      expect(p.discount).toBe('10.00');
      expect(p.items[0].item_net).toBe('88.00');
      expect(p.items[1].item_net).toBe('3.00');

      expect(parseQuickInputDsl('牛奶 28-=5#饮食')).toMatchObject({ total_gross: '28.00', discount: '5.00', total_net: '23.00' });
      expect(parseQuickInputDsl('牛奶 28 + 晾衣架 12 *= 0.8')).toMatchObject({ total_gross: '40.00', discount: '8.00', total_net: '32.00' });
      expect(parseQuickInputDsl('汉堡 20 + 可乐 5 += 3')).toMatchObject({ total_gross: '25.00', discount: '-3.00', total_net: '28.00' });
      expect(parseQuickInputDsl('火锅 120 + 饮料 30 /= 2')).toMatchObject({ total_gross: '150.00', discount: '75.00', total_net: '75.00' });
      expect(parseQuickInputDsl('面 20-3 + 可乐 5 -= 2')).toMatchObject({ total_gross: '25.00', discount: '5.00', total_net: '20.00' });
      expect(() => parseQuickInputDsl('牛奶 28 /= 0')).toThrow();
    });
  });
});

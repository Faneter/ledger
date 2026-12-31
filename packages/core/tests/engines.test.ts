import { describe, it, expect } from 'vitest';
import {
  allocateSplitDiscounts,
  computeOrderAllocation,
} from '../src/allocation.js';
import {
  HybridLogicalClock,
  mergeOpLogEntries,
} from '../src/hlc-sync.js';
import {
  SplitItemInput,
  SyncOpLogEntry,
  TransactionAggregate,
} from '../src/types.js';
import { sumCny, formatCny } from '../src/money.js';

describe('Core Financial Engines & Distributed HLC Synchronization (v2)', () => {
  describe('allocateSplitDiscounts', () => {
    it('returns empty array when items is empty', () => {
      expect(allocateSplitDiscounts([], '100.00')).toEqual([]);
    });

    it('calculates proportional split: Milk 28 + Hanger 12 + Pin 15 = 50', () => {
      const items: SplitItemInput[] = [
        { name: '牛奶', gross: '28.00', budget_pool_id: 'POOL_DAILY' },
        { name: '晾衣架', gross: '12.00', budget_pool_id: 'POOL_FLEX' },
        { name: '排针', gross: '15.00', budget_pool_id: 'POOL_FLEX' },
      ];
      const results = allocateSplitDiscounts(items, '50.00', 'PROPORTIONAL');
      expect(results[0]).toMatchObject({ allocated_discount: '2.55', net: '25.45' });
      expect(results[1]).toMatchObject({ allocated_discount: '1.09', net: '10.91' });
      expect(results[2]).toMatchObject({ allocated_discount: '1.36', net: '13.64' });
      expect(formatCny(sumCny(results.map((r) => r.net)))).toBe('50.00');
      expect(formatCny(sumCny(results.map((r) => r.allocated_discount)))).toBe('5.00');
    });

    it('absorbs 0.01 tail diff on last item (3 x 10.00 -> net 20.00)', () => {
      const items: SplitItemInput[] = [
        { name: 'A', gross: '10.00' },
        { name: 'B', gross: '10.00' },
        { name: 'C', gross: '10.00' },
      ];
      const results = allocateSplitDiscounts(items, '20.00', 'PROPORTIONAL');
      expect(results.map((r) => r.allocated_discount)).toEqual(['3.33', '3.33', '3.34']);
      expect(results.map((r) => r.net)).toEqual(['6.67', '6.67', '6.66']);
    });

    it('handles PRIMARY_ITEM, SINGLE, MANUAL, zero/negative discount', () => {
      const primary = allocateSplitDiscounts(
        [
          { name: 'MSPM0开发板', gross: '98.00', is_primary: true },
          { name: '凑单零食', gross: '3.00', is_primary: false },
        ],
        '91.00',
        'PRIMARY_ITEM'
      );
      expect(primary[0]).toMatchObject({ allocated_discount: '10.00', net: '88.00' });
      expect(primary[1]).toMatchObject({ allocated_discount: '0.00', net: '3.00' });

      const single = allocateSplitDiscounts([{ name: '话费', gross: '86.00' }], '80.00', 'SINGLE');
      expect(single[0]).toMatchObject({ allocated_discount: '6.00', net: '80.00' });

      const manual = allocateSplitDiscounts(
        [
          { name: '1', gross: '30.00' },
          { name: '2', gross: '20.00' },
        ],
        '40.00',
        'MANUAL',
        ['22.00', '18.00']
      );
      expect(manual[0].net).toBe('22.00');
      expect(manual[1].net).toBe('18.00');
      expect(() =>
        allocateSplitDiscounts(
          [
            { name: '1', gross: '30.00' },
            { name: '2', gross: '20.00' },
          ],
          '40.00',
          'MANUAL',
          ['25.00', '18.00']
        )
      ).toThrow(/conservation law/i);

      const surcharge = allocateSplitDiscounts(
        [
          { name: '1', gross: '15.00' },
          { name: '2', gross: '25.00' },
        ],
        '42.00'
      );
      expect(surcharge[1].allocated_discount).toBe('-2.00');
      expect(surcharge[1].net).toBe('27.00');
    });
  });

  describe('computeOrderAllocation', () => {
    it('computes complete order allocation result', () => {
      const comp = computeOrderAllocation([{ name: '午餐', gross: '15.00' }], '10.99', 'SINGLE');
      expect(comp.total_gross).toBe('15.00');
      expect(comp.total_net).toBe('10.99');
      expect(comp.total_discount).toBe('4.01');
      expect((comp.items[0] as any).category_id).toBeUndefined();
    });
  });

  describe('HybridLogicalClock', () => {
    it('generates monotonic HLC and advances on receive', () => {
      const hlc = new HybridLogicalClock('node-a');
      const t1 = hlc.now(1731412800000);
      const t2 = hlc.now(1731412800000);
      expect(HybridLogicalClock.compare(t1, t2)).toBe(-1);

      const remote = '000000000002000-0005-remote-node';
      const localHlc = new HybridLogicalClock('local-node');
      localHlc.now(1000);
      const received = localHlc.receive(remote, 1500);
      expect(HybridLogicalClock.parse(received).timestampMs).toBe(2000);
      expect(HybridLogicalClock.parse(received).counter).toBe(6);
      expect(HybridLogicalClock.compare(received, remote)).toBe(1);
    });
  });

  describe('mergeOpLogEntries', () => {
    const createTx = (id: string, net: string): TransactionAggregate => ({
      header: {
        id,
        tx_date: '2026-11-12',
        tx_timestamp: '2026-11-12T10:00:00Z',
        tx_type: 'EXPENSE',
        total_gross: net,
        discount: '0.00',
        total_net: net,
        allocation_mode: 'SINGLE',
        raw_input_text: null,
        merchant_or_note: 'Test TX',
      },
      items: [
        {
          id: 1,
          header_id: id,
          item_name: 'Item 1',
          budget_pool_id: 'POOL_DAILY',
          project_tag_id: null,
          item_gross: net,
          allocated_discount: '0.00',
          item_net: net,
          is_primary_item: true,
          raw_formula_expr: null,
        },
      ],
    });

    it('is idempotent and detects CONCURRENT_TX_EDIT', () => {
      const opA: SyncOpLogEntry = {
        hlc: '000000000001000-0000-nodeA',
        node_id: 'nodeA',
        entity_type: 'TRANSACTION',
        entity_id: 'TX_100',
        op_type: 'UPSERT',
        payload_json: JSON.stringify(createTx('TX_100', '25.00')),
        created_at: '2026-11-12T10:00:00Z',
      };
      const opB: SyncOpLogEntry = {
        hlc: '000000000002000-0000-nodeB',
        node_id: 'nodeB',
        entity_type: 'TRANSACTION',
        entity_id: 'TX_100',
        op_type: 'UPSERT',
        payload_json: JSON.stringify(createTx('TX_100', '28.00')),
        created_at: '2026-11-12T10:05:00Z',
      };

      expect(mergeOpLogEntries([opA], [opA]).detectedConflicts).toHaveLength(0);
      const res = mergeOpLogEntries([opA], [opB]);
      expect(res.winningEntities.get('TRANSACTION:TX_100')?.node_id).toBe('nodeB');
      expect(res.detectedConflicts).toHaveLength(1);
      expect(res.detectedConflicts[0].conflict_type).toBe('CONCURRENT_TX_EDIT');
      expect(res.detectedConflicts[0].winner_summary).toContain('Test TX');
      expect(res.detectedConflicts[0].winner_summary).toContain('¥28.00');
      expect(res.detectedConflicts[0].winner_summary).toContain('2026-11-12');
      expect(res.detectedConflicts[0].winner_summary).toContain('nodeB');
    });

    it('suppresses conflicts on single sequential edit and multi-edit offline chains', () => {
      const op1: SyncOpLogEntry = {
        hlc: '000000000001000-0000-server-master',
        node_id: 'server-master',
        entity_type: 'TRANSACTION',
        entity_id: 'TX_200',
        op_type: 'UPSERT',
        payload_json: JSON.stringify(createTx('TX_200', '20.00')),
        created_at: '2026-12-30T14:00:00Z',
      };
      const op2: SyncOpLogEntry = {
        hlc: '000000000002000-0000-mobile-a',
        node_id: 'mobile-a',
        entity_type: 'TRANSACTION',
        entity_id: 'TX_200',
        op_type: 'UPSERT',
        payload_json: JSON.stringify({ ...createTx('TX_200', '22.00'), base_hlc: op1.hlc }),
        created_at: '2026-12-31T02:00:00Z',
      };
      const op3: SyncOpLogEntry = {
        hlc: '000000000003000-0000-mobile-a',
        node_id: 'mobile-a',
        entity_type: 'TRANSACTION',
        entity_id: 'TX_200',
        op_type: 'UPSERT',
        payload_json: JSON.stringify({ ...createTx('TX_200', '25.00'), base_hlc: op2.hlc }),
        created_at: '2026-12-31T03:00:00Z',
      };

      expect(mergeOpLogEntries([op1], [op2]).detectedConflicts).toHaveLength(0);
      expect(mergeOpLogEntries([op1], [op2, op3]).detectedConflicts).toHaveLength(0);

      // True concurrent fork after op1 still detects conflict with readable Chinese summaries
      const opS2: SyncOpLogEntry = {
        hlc: '000000000002500-0000-server-master',
        node_id: 'server-master',
        entity_type: 'TRANSACTION',
        entity_id: 'TX_200',
        op_type: 'UPSERT',
        payload_json: JSON.stringify({ ...createTx('TX_200', '19.00'), base_hlc: op1.hlc }),
        created_at: '2026-12-31T02:30:00Z',
      };
      const forkRes = mergeOpLogEntries([op1, opS2], [op2, op3]);
      expect(forkRes.detectedConflicts).toHaveLength(1);
      expect(forkRes.detectedConflicts[0].winner_summary).toContain('¥25.00');
      expect(forkRes.detectedConflicts[0].winner_summary).toContain('节点：mobile-a');
      expect(forkRes.detectedConflicts[0].loser_summary).toContain('¥19.00');
      expect(forkRes.detectedConflicts[0].loser_summary).toContain('节点：server-master');
    });
  });
});

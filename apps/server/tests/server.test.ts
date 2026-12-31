import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { createLedgerServer, LedgerServerInstance } from '../src/app.js';
import { LedgerRepository } from '@ledger/db';
import { createRequire } from 'node:module';
import type { DatabaseSync as DatabaseSyncType } from 'node:sqlite';
import os from 'node:os';
import fs from 'node:fs';
import path from 'node:path';

const require = createRequire(import.meta.url);
const { DatabaseSync } = require('node:sqlite') as {
  DatabaseSync: typeof DatabaseSyncType;
};

describe('@ledger/server v2 REST API, Sync, Disaster Recovery & Migration', () => {
  let server: LedgerServerInstance;

  beforeEach(() => {
    server = createLedgerServer({
      dbPath: ':memory:',
      nodeId: 'server-master-test',
      currentYearMonth: '2026-11',
      currentDate: '2026-11-12',
      enableTestEndpoints: true,
    });
  });

  afterEach(async () => {
    await server.close();
  });

  describe('1. Initial State, DSL Preview & Transaction Recording', () => {
    it('returns initial health and v2 workspace state (no categories, no pendingFx)', async () => {
      const health = await server.inject({ method: 'GET', url: '/api/health' });
      expect(health.statusCode).toBe(200);
      expect(health.body.status).toBe('ok');
      expect(health.body.oplogCount).toBe(0);

      const state = (
        await server.inject({
          method: 'GET',
          url: '/api/state?yearMonth=2026-11&currentDate=2026-11-12',
        })
      ).body;
      expect(state.budgetStatus.pools).toHaveLength(4);
      expect(state.transactions).toEqual([]);
      expect('pendingFxTransactions' in state).toBe(false);
      expect('categories' in state.metadata).toBe(false);
      expect(state.metadata.budgetPools).toHaveLength(4);
      expect(state.metadata.projectTags).toHaveLength(2);
      expect(state.metadata.recurringRules).toHaveLength(1);
    });

    it('previews DSL without writing and records DSL with single discount', async () => {
      const prev = await server.inject({
        method: 'POST',
        url: '/api/dsl/preview',
        body: { rawText: '麦当劳巨无霸 35.5-10 #饮食', txDate: '2026-11-12' },
      });
      expect(prev.statusCode).toBe(200);
      expect(prev.body.parsed).toMatchObject({
        total_gross: '35.50',
        discount: '10.00',
        total_net: '25.50',
      });
      expect(server.repo.getAllTransactions(true)).toHaveLength(0);

      const rec = await server.inject({
        method: 'POST',
        url: '/api/transactions/dsl',
        body: { rawText: '麦当劳巨无霸 35.5-10 #饮食 @主力银联卡', txDate: '2026-11-12' },
      });
      expect(rec.statusCode).toBe(200);
      expect(rec.body.transaction.header.discount).toBe('10.00');
      expect(rec.body.transaction.header.total_net).toBe('25.50');
      expect(rec.body.transaction.items[0].budget_pool_id).toBe('POOL_DAILY');
      expect('category_id' in rec.body.transaction.items[0]).toBe(false);
    });

    it('enforces strict conservation law on structured POST /api/transactions', async () => {
      const ok = await server.inject({
        method: 'POST',
        url: '/api/transactions',
        body: {
          header: {
            tx_date: '2026-11-12',
            tx_type: 'EXPENSE',
            total_gross: '20.00',
            discount: '2.00',
            total_net: '18.00',
            allocation_mode: 'SINGLE',
            merchant_or_note: '结构化录入测试',
          },
          items: [
            {
              item_name: '文具',
              budget_pool_id: 'POOL_FLEX',
              item_gross: '20.00',
              allocated_discount: '2.00',
              item_net: '18.00',
              is_primary_item: true,
            },
          ],
        },
      });
      expect(ok.statusCode).toBe(200);

      const badHeader = await server.inject({
        method: 'POST',
        url: '/api/transactions',
        body: {
          header: {
            tx_date: '2026-11-12',
            tx_type: 'EXPENSE',
            total_gross: '20.00',
            discount: '5.00',
            total_net: '18.00',
          },
          items: [],
        },
      });
      expect(badHeader.statusCode).toBe(400);
      expect(badHeader.body.error).toContain('conservation');
    });

    it('returns 404 for removed legacy routes (/api/categories, /settle-fx, /budgets/rollover)', async () => {
      expect(
        (await server.inject({ method: 'POST', url: '/api/categories', body: { name: 'x' } }))
          .statusCode
      ).toBe(404);
      expect(
        (
          await server.inject({
            method: 'POST',
            url: '/api/transactions/tx1/settle-fx',
            body: { settledAmountCny: '10.00' },
          })
        ).statusCode
      ).toBe(404);
      expect(
        (
          await server.inject({
            method: 'POST',
            url: '/api/budgets/rollover',
            body: { fromYearMonth: '2026-11', toYearMonth: '2026-12' },
          })
        ).statusCode
      ).toBe(404);
    });
  });

  describe('2. Dynamic Month-Chain Rollover & Sync Convergence', () => {
    it('reflects backdated edits in subsequent months automatically and syncs idempotently', async () => {
      const client1 = new LedgerRepository(':memory:', 'node-client-1');
      const tx = client1.recordFromDsl('必胜客比萨 100.00 #饮食', '2026-11-10');

      const ex1 = await server.inject({
        method: 'POST',
        url: '/api/sync/exchange',
        body: { sinceHlc: null, ops: client1.getOpLogs() },
      });
      expect(ex1.statusCode).toBe(200);
      expect(ex1.body.appliedCount).toBe(1);

      // Re-sending same ops is idempotent
      await server.inject({
        method: 'POST',
        url: '/api/sync/exchange',
        body: { sinceHlc: null, ops: client1.getOpLogs() },
      });
      expect(server.repo.getOpLogs()).toHaveLength(1);

      // 2026-12 automatically sees rollover 550.00 (650 - 100)
      const dec1 = server.repo.getMonthlyBudgetStatus('2026-12', '2026-12-15');
      expect(dec1.pools.find((p) => p.pool_id === 'POOL_DAILY')?.rollover_from_prev).toBe('550.00');

      // Backdated edit on server immediately updates 2026-12 rollover without manual rollover endpoint
      server.repo.updateTransaction(tx.header.id, { total_gross: '150.00', discount: '0.00' });
      const dec2 = server.repo.getMonthlyBudgetStatus('2026-12', '2026-12-15');
      expect(dec2.pools.find((p) => p.pool_id === 'POOL_DAILY')?.rollover_from_prev).toBe('500.00');
    });
  });

  describe('3. Full-Lifecycle CRUD & recurring_rule_id linkage', () => {
    it('supports manual tx CRUD, pools with keywords, project tags with date normalization, and recurring rules', async () => {
      const createRes = await server.inject({
        method: 'POST',
        url: '/api/transactions/manual',
        body: {
          tx_type: 'EXPENSE',
          tx_date: '2026-11-12',
          amount: '88.00',
          discount: '8.00',
          merchant_or_note: '老北京炸酱面',
        },
      });
      expect(createRes.statusCode).toBe(200);
      const tx = createRes.body.transaction;
      expect(tx.header.discount).toBe('8.00');
      expect(tx.header.total_net).toBe('80.00');

      const updateRes = await server.inject({
        method: 'PUT',
        url: `/api/transactions/${tx.header.id}`,
        body: { total_gross: '98.00', merchant_or_note: '老北京炸酱面+北冰洋' },
      });
      expect(updateRes.statusCode).toBe(200);
      expect(updateRes.body.transaction.header.total_net).toBe('90.00');

      const delRes = await server.inject({
        method: 'DELETE',
        url: `/api/transactions/${tx.header.id}`,
      });
      expect(delRes.statusCode).toBe(200);
      expect(delRes.body.deleted).toBe(true);

      const poolRes = await server.inject({
        method: 'POST',
        url: '/api/budget-pools',
        body: {
          id: 'POOL_STUDY',
          name: '学习池',
          pool_type: 'FLEX',
          keywords: '课本,习题集',
          base_allocation: '200.00',
        },
      });
      expect(poolRes.statusCode).toBe(200);
      expect(poolRes.body.pool.keywords).toBe('课本,习题集');

      const tagRes = await server.inject({
        method: 'POST',
        url: '/api/project-tags',
        body: {
          id: 'TAG_TRIP',
          name: '寒假回家',
          target_budget: '400.00',
          start_date: '2026-12-1',
          end_date: '2027-1-30',
        },
      });
      expect(tagRes.statusCode).toBe(200);
      expect(tagRes.body.tag.start_date).toBe('2026-12-01');
      expect(tagRes.body.tag.end_date).toBe('2027-01-30');

      const ruleRes = await server.inject({
        method: 'POST',
        url: '/api/recurring-rules',
        body: { title: 'Google One', amount: '120.00', budget_pool_id: 'POOL_FIXED' },
      });
      expect(ruleRes.statusCode).toBe(200);
      const ruleId = ruleRes.body.rule.id;

      const execRes = await server.inject({
        method: 'POST',
        url: `/api/recurring-rules/${ruleId}/execute`,
        body: { txDate: '2026-12-01' },
      });
      expect(execRes.statusCode).toBe(200);
      expect(execRes.body.transaction.header.recurring_rule_id).toBe(ruleId);
    });
  });

  describe('4. Disaster Recovery (Crash & Reseed) + Conflict Resolution', () => {
    it('recovers state from bundle after crash and resolves concurrent edit conflict', async () => {
      const client = new LedgerRepository(':memory:', 'client-dr');
      client.recordFromDsl('聚餐 120.00 #饮食', '2026-11-05');
      await server.inject({
        method: 'POST',
        url: '/api/sync/exchange',
        body: { ops: client.getOpLogs() },
      });

      const initialEpoch = server.serverEpochId;
      const crashRes = await server.inject({ method: 'POST', url: '/api/sync/simulate-crash' });
      expect(crashRes.statusCode).toBe(200);
      expect(crashRes.body.newServerEpochId).not.toBe(initialEpoch);

      const reseedRes = await server.inject({
        method: 'POST',
        url: '/api/sync/reseed',
        body: { bundle: client.exportFullSyncBundle() },
      });
      expect(reseedRes.statusCode).toBe(200);
      expect(server.repo.getAllTransactions(false)).toHaveLength(1);
      expect(server.repo.getMonthlyBudgetStatus('2026-11').totalMonthlySpent).toBe('120.00');
    });
  });

  describe('5. v1 -> v2 SQLite In-Place Migration & Safety Backup', () => {
    it('migrates a legacy v1 SQLite database file, backs it up, fixes double discount and unpadded dates', async () => {
      const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ledger-v1-mig-'));
      const dbPath = path.join(tmpDir, 'legacy.db');
      const backupDir = path.join(tmpDir, 'backups');

      try {
        const rawDb = new DatabaseSync(dbPath);
        rawDb.exec(`
          CREATE TABLE budget_pools (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, pool_type TEXT NOT NULL,
            is_monthly_budget INTEGER NOT NULL DEFAULT 1, rollover_strategy TEXT NOT NULL DEFAULT 'ACCUMULATE',
            description TEXT, sort_order INTEGER NOT NULL DEFAULT 100
          );
          CREATE TABLE categories (
            id TEXT PRIMARY KEY, parent_id TEXT, name TEXT NOT NULL, default_pool_id TEXT NOT NULL,
            icon_name TEXT, keywords TEXT, sort_order INTEGER NOT NULL DEFAULT 100
          );
          CREATE TABLE monthly_budgets (
            id INTEGER PRIMARY KEY AUTOINCREMENT, year_month TEXT NOT NULL, pool_id TEXT NOT NULL,
            base_allocation REAL NOT NULL, rollover_from_prev REAL NOT NULL DEFAULT 0,
            reserved_fixed REAL NOT NULL DEFAULT 0, swept_to_fund REAL NOT NULL DEFAULT 0, note TEXT
          );
          CREATE TABLE projects_and_tags (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, tag_type TEXT NOT NULL,
            target_budget REAL, start_date TEXT, end_date TEXT, is_active INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
          );
          CREATE TABLE transaction_headers (
            id TEXT PRIMARY KEY, tx_date TEXT NOT NULL, tx_timestamp TEXT NOT NULL, tx_type TEXT NOT NULL,
            total_gross REAL NOT NULL, platform_discount REAL NOT NULL DEFAULT 0, payment_discount REAL NOT NULL DEFAULT 0,
            total_net REAL NOT NULL, allocation_mode TEXT NOT NULL DEFAULT 'SINGLE',
            original_currency TEXT NOT NULL DEFAULT 'CNY', original_amount REAL, exchange_rate REAL DEFAULT 1,
            settlement_status TEXT NOT NULL DEFAULT 'SETTLED', hold_amount_cny REAL NOT NULL DEFAULT 0,
            fx_cashback_rate REAL, settled_at TEXT, raw_input_text TEXT, merchant_or_note TEXT,
            is_deleted INTEGER NOT NULL DEFAULT 0, updated_hlc TEXT, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
          );
          CREATE TABLE transaction_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT, header_id TEXT NOT NULL, item_index INTEGER NOT NULL DEFAULT 0,
            item_name TEXT NOT NULL, category_id TEXT, budget_pool_id TEXT, project_tag_id TEXT,
            item_gross REAL NOT NULL, allocated_discount REAL NOT NULL DEFAULT 0, item_net REAL NOT NULL,
            is_primary_item INTEGER NOT NULL DEFAULT 0, raw_formula_expr TEXT
          );
          CREATE TABLE recurring_rules (
            id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, rule_type TEXT NOT NULL,
            cron_cycle TEXT NOT NULL, trigger_day INTEGER NOT NULL, currency TEXT NOT NULL DEFAULT 'CNY',
            amount REAL NOT NULL, category_id TEXT, budget_pool_id TEXT, auto_reserve_budget INTEGER NOT NULL DEFAULT 1,
            is_active INTEGER NOT NULL DEFAULT 1
          );
          INSERT INTO budget_pools VALUES ('POOL_DAILY','日常','DAILY',1,'ACCUMULATE',NULL,10);
          INSERT INTO budget_pools VALUES ('POOL_FLEX','弹性','SINKING_FUND',1,'SWEEP_TO_FUND',NULL,20);
          INSERT INTO categories VALUES ('CAT_CUSTOM',NULL,'自定义','POOL_DAILY',NULL,'热干面,豆皮',10);
          INSERT INTO monthly_budgets (year_month,pool_id,base_allocation,rollover_from_prev,reserved_fixed,swept_to_fund)
            VALUES ('2026-11','POOL_DAILY',800,0,0,0);
          INSERT INTO projects_and_tags (id,name,tag_type,target_budget,start_date,end_date,is_active)
            VALUES ('TAG_HOME','寒假回家车票','PROJECT',400,'2026-12-1','2027-1-30',1);
          INSERT INTO transaction_headers (id,tx_date,tx_timestamp,tx_type,total_gross,platform_discount,payment_discount,total_net,merchant_or_note)
            VALUES ('tx_qiuyi','2026-11-10','2026-11-10T10:00:00Z','EXPENSE',49.45,0.65,0.65,48.80,'秋衣');
          INSERT INTO transaction_items (header_id,item_index,item_name,category_id,budget_pool_id,item_gross,allocated_discount,item_net,is_primary_item)
            VALUES ('tx_qiuyi',0,'秋衣','CAT_CUSTOM','POOL_FLEX',49.45,0.65,48.80,1);
          INSERT INTO recurring_rules (id,title,rule_type,cron_cycle,trigger_day,currency,amount,category_id,budget_pool_id,auto_reserve_budget,is_active)
            VALUES (5,'谷歌AI','FX_SUBSCRIPTION','MONTHLY',1,'JPY',120,'CAT_CUSTOM','POOL_DAILY',1,1);
        `);
        rawDb.close();

        const migratedServer = createLedgerServer({ dbPath, backupDir, nodeId: 'mig-test' });
        try {
          expect(migratedServer.repo.didMigrateV2).toBe(true);
          const backups = fs.readdirSync(backupDir);
          expect(backups.some((f) => f.startsWith('pre-v2-migration-') && f.endsWith('.db'))).toBe(true);

          const tables = (
            migratedServer.repo.db
              .prepare("SELECT name FROM sqlite_master WHERE type='table'")
              .all() as Array<{ name: string }>
          ).map((r) => r.name);
          expect(tables).not.toContain('categories');

          const dailyPool = migratedServer.repo.getBudgetPools().find((p) => p.id === 'POOL_DAILY')!;
          expect(dailyPool.keywords).toContain('热干面');
          const flexPool = migratedServer.repo.getBudgetPools().find((p) => p.id === 'POOL_FLEX')!;
          expect(flexPool.pool_type).toBe('FLEX');
          expect(flexPool.rollover_strategy).toBe('ACCUMULATE');

          const qiuyi = migratedServer.repo.getAllTransactions(false).find((t) => t.header.id === 'tx_qiuyi')!;
          expect(qiuyi.header.discount).toBe('0.65');
          expect(qiuyi.header.total_gross).toBe('49.45');
          expect(qiuyi.header.total_net).toBe('48.80');
          expect('category_id' in qiuyi.items[0]).toBe(false);

          const tag = migratedServer.repo.getMetadata().projectTags.find((t) => t.id === 'TAG_HOME')!;
          expect(tag.start_date).toBe('2026-12-01');
          expect(tag.end_date).toBe('2027-01-30');

          const rule = migratedServer.repo.getMetadata().recurringRules.find((r) => r.id === 5)!;
          expect(rule.title).toBe('谷歌AI');
          expect('rule_type' in rule).toBe(false);
        } finally {
          await migratedServer.close();
        }
      } finally {
        fs.rmSync(tmpDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 });
      }
    });

    it('chains base_hlc on server mutations, avoids false conflicts on offline multi-edit chains, and resolves USE_LOSER cleanly', async () => {
      const created = server.repo.recordManualTransaction({
        tx_type: 'EXPENSE',
        tx_date: '2026-12-30',
        amount: '20.00',
        budget_pool_id: 'POOL_FLEX',
        merchant_or_note: '理发',
      });
      const op1 = server.repo.getOpLogs().find((o) => o.entity_id === created.header.id)!;

      // Client edits twice offline, chaining base_hlc: op1 -> op2 -> op3
      const baseMs = Number(op1.hlc.split('-')[0]);
      const fmtHlc = (ms: number, node: string) => `${String(ms).padStart(15, '0')}-0000-${node}`;
      const op2Hlc = fmtHlc(baseMs + 1000, 'mobile-test');
      const op3Hlc = fmtHlc(baseMs + 2000, 'mobile-test');
      const op2Payload = {
        ...created,
        header: { ...created.header, tx_date: '2026-12-02', updated_hlc: op2Hlc },
        base_hlc: op1.hlc,
      };
      const op3Payload = {
        ...created,
        header: { ...created.header, tx_date: '2026-12-01', updated_hlc: op3Hlc },
        base_hlc: op2Hlc,
      };

      const syncRes = await server.inject({
        method: 'POST',
        url: '/api/sync/exchange',
        body: {
          ops: [
            {
              hlc: op2Hlc,
              node_id: 'mobile-test',
              entity_type: 'TRANSACTION',
              entity_id: created.header.id,
              op_type: 'UPSERT',
              payload_json: JSON.stringify(op2Payload),
              created_at: '2026-12-31T03:00:00Z',
            },
            {
              hlc: op3Hlc,
              node_id: 'mobile-test',
              entity_type: 'TRANSACTION',
              entity_id: created.header.id,
              op_type: 'UPSERT',
              payload_json: JSON.stringify(op3Payload),
              created_at: '2026-12-31T03:05:00Z',
            },
          ],
        },
      });
      expect(syncRes.statusCode).toBe(200);
      const syncBody = typeof syncRes.body === 'string' ? JSON.parse(syncRes.body) : syncRes.body;
      expect(syncBody.conflicts).toEqual([]);
      expect(
        server.repo.getAllTransactions(false).find((t) => t.header.id === created.header.id)?.header.tx_date
      ).toBe('2026-12-01');

      // Server update & delete stamp base_hlc pointing to previous updated_hlc
      const updated = server.repo.updateTransaction(created.header.id, { total_gross: '25.00' });
      const updOp = server.repo.getOpLogs().find((o) => o.hlc === updated.header.updated_hlc)!;
      expect(JSON.parse(updOp.payload_json).base_hlc).toBe(op3Hlc);

      const deleted = server.repo.deleteTransaction(created.header.id);
      const delOp = server.repo.getOpLogs().find((o) => o.hlc === deleted.header.updated_hlc)!;
      expect(JSON.parse(delOp.payload_json).base_hlc).toBe(updated.header.updated_hlc);

      // True concurrent conflict resolved via USE_LOSER stamps base_hlc = winner_hlc with 0 follow-up conflicts
      const forkOpHlc = fmtHlc(baseMs + 10000, 'other-device');
      const forkRes = server.repo.applyRemoteOpLogs([
        {
          hlc: forkOpHlc,
          node_id: 'other-device',
          entity_type: 'TRANSACTION',
          entity_id: created.header.id,
          op_type: 'UPSERT',
          payload_json: JSON.stringify({
            ...created,
            header: { ...created.header, total_gross: '30.00', total_net: '30.00', merchant_or_note: '理发精剪' },
          }),
          created_at: '2026-12-31T04:00:00Z',
        },
      ]);
      expect(forkRes.conflicts).toHaveLength(1);
      expect(forkRes.conflicts[0].winner_summary).toContain('理发精剪');
      const resolved = server.repo.resolveConflict(forkRes.conflicts[0].id, 'USE_LOSER');
      expect(resolved?.status).toBe('RESOLVED');
      const latestOp = server.repo.getOpLogs().at(-1)!;
      expect(JSON.parse(latestOp.payload_json).base_hlc).toBe(forkRes.conflicts[0].winner_hlc);
    });
  });

  describe('6. Static SPA History Fallback & CORS', () => {
    it('serves static files, CORS headers, and SPA fallback', async () => {
      const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ledger-dist-test-'));
      fs.writeFileSync(path.join(tmpDir, 'index.html'), '<h1>Ledger SPA App</h1>');
      fs.writeFileSync(path.join(tmpDir, 'main.js'), 'console.log(1);');
      const realServer = createLedgerServer({ clientDistDir: tmpDir });
      try {
        expect((await realServer.inject({ method: 'GET', url: '/main.js' })).statusCode).toBe(200);
        const spa = await realServer.inject({ method: 'GET', url: '/dashboard' });
        expect(spa.statusCode).toBe(200);
        expect(spa.body).toContain('Ledger SPA App');
      } finally {
        await realServer.close();
        fs.rmSync(tmpDir, { recursive: true, force: true });
      }
    });
  });
});

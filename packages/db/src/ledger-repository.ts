import { createRequire } from 'node:module';
import type { DatabaseSync as DatabaseSyncType } from 'node:sqlite';
import {
  toDecimal,
  formatCny,
  sumCny,
  equalsCny,
  getLocalTodayDateStr,
  BudgetPool,
  PoolType,
  RolloverStrategy,
  MonthlyBudget,
  MonthlyBudgetStatusRow,
  ProjectTag,
  TransactionHeader,
  TransactionItem,
  TransactionAggregate,
  AllocationMode,
  RecurringRule,
  CronCycle,
  SyncOpLogEntry,
  SyncConflict,
  HybridLogicalClock,
  mergeOpLogEntries,
  parseQuickInputDsl,
  allocateSplitDiscounts,
  SplitItemInput,
  DEFAULT_BUDGET_POOLS,
  type FullSyncBundle,
} from '@ledger/core';
import { SCHEMA_SQL, SEED_SQL } from './schema.js';

const require = createRequire(import.meta.url);
const { DatabaseSync } = require('node:sqlite') as {
  DatabaseSync: typeof DatabaseSyncType;
};

export type { FullSyncBundle };

export type BatchTransactionEntry =
  | { mode: 'dsl'; rawText: string; txDate?: string }
  | {
      mode: 'manual';
      tx_type: 'EXPENSE' | 'INCOME';
      tx_date?: string;
      amount: string;
      discount?: string;
      budget_pool_id?: string | null;
      project_tag_id?: string | null;
      merchant_or_note: string;
      recurring_rule_id?: number | null;
    };

const LEGACY_FX_SETTING_KEYS = [
  'fx_default_hold_ratio',
  'fx_default_cashback_rate',
  'fx_monthly_cashback_cap_cny',
];

const IGNORED_ENTITY_TYPES = new Set([
  'CATEGORY',
  'ACCOUNT',
  'VOUCHER',
  'FIXED_ASSET',
]);

function nextYearMonth(ym: string): string {
  const [yStr, mStr] = ym.split('-');
  let y = Number(yStr);
  let m = Number(mStr) + 1;
  if (m > 12) {
    m = 1;
    y += 1;
  }
  return `${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}`;
}

export function normalizeIsoDateStrict(
  raw: string | null | undefined,
  opts?: { allowNull?: boolean; throwOnInvalid?: boolean }
): string | null {
  if (raw == null) return null;
  const trimmed = String(raw).trim();
  if (!trimmed) return null;
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(trimmed);
  if (!match) {
    if (opts?.throwOnInvalid) {
      throw new Error(`Invalid date "${trimmed}": expected YYYY-MM-DD`);
    }
    return null;
  }
  const y = Number(match[1]);
  const m = Number(match[2]);
  const d = Number(match[3]);
  if (m < 1 || m > 12) {
    if (opts?.throwOnInvalid) {
      throw new Error(`Invalid month in date "${trimmed}"`);
    }
    return null;
  }
  const maxDay = new Date(Date.UTC(y, m, 0)).getUTCDate();
  if (d < 1 || d > maxDay) {
    if (opts?.throwOnInvalid) {
      throw new Error(`Invalid day in date "${trimmed}"`);
    }
    return null;
  }
  return `${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
}

function mergeKeywordStrings(...sources: Array<string | null | undefined>): string | null {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const src of sources) {
    if (!src) continue;
    for (const part of String(src).split(/[,，]/)) {
      const kw = part.trim();
      if (!kw) continue;
      const key = kw.toLowerCase();
      if (!seen.has(key)) {
        seen.add(key);
        out.push(kw);
      }
    }
  }
  return out.length > 0 ? out.join(',') : null;
}

function sanitizePoolType(raw: unknown): PoolType {
  if (raw === 'FIXED' || raw === 'DAILY' || raw === 'FLEX' || raw === 'EMERGENCY') {
    return raw;
  }
  return 'FLEX';
}

function sanitizeRolloverStrategy(raw: unknown): RolloverStrategy {
  return raw === 'RESET' ? 'RESET' : 'ACCUMULATE';
}

function sanitizePoolId(raw: unknown): string | null {
  if (raw == null) return null;
  const s = String(raw).trim();
  if (!s) return null;
  if (s === 'POOL_FUND' || s === 'POOL_ASSET') return 'POOL_FLEX';
  return s;
}

function computeHeaderDiscount(header: any): string {
  if (header?.discount != null && header.discount !== '') {
    return formatCny(header.discount);
  }
  const gross = toDecimal(header?.total_gross ?? 0);
  const net = toDecimal(header?.total_net ?? 0);
  return formatCny(gross.minus(net));
}

function normalizeLegacyTxPayload(raw: any): any {
  if (!raw || typeof raw !== 'object') return raw;
  const srcH = raw.header ?? raw;
  const cleanHeader: Record<string, unknown> = {
    id: srcH.id,
    tx_date: srcH.tx_date,
    tx_timestamp: srcH.tx_timestamp ?? srcH.created_at ?? `${srcH.tx_date}T00:00:00.000Z`,
    tx_type: srcH.tx_type,
    total_gross: formatCny(srcH.total_gross ?? 0),
    discount: computeHeaderDiscount(srcH),
    total_net: formatCny(srcH.total_net ?? 0),
    allocation_mode: srcH.allocation_mode ?? 'SINGLE',
    raw_input_text: srcH.raw_input_text ?? null,
    merchant_or_note: srcH.merchant_or_note ?? null,
    recurring_rule_id:
      srcH.recurring_rule_id != null ? Number(srcH.recurring_rule_id) : null,
    is_deleted: Boolean(srcH.is_deleted),
    updated_hlc: srcH.updated_hlc ?? null,
    created_at: srcH.created_at ?? srcH.tx_timestamp ?? `${srcH.tx_date}T00:00:00.000Z`,
  };
  const srcItems = Array.isArray(raw.items) ? raw.items : [];
  const cleanItems = srcItems.map((it: any, idx: number) => ({
    id: it.id,
    header_id: it.header_id ?? it.tx_id ?? srcH.id,
    item_index:
      typeof it.item_index === 'number' && Number.isFinite(it.item_index)
        ? it.item_index
        : idx,
    item_name: String(it.item_name ?? ''),
    budget_pool_id: sanitizePoolId(it.budget_pool_id),
    project_tag_id: it.project_tag_id ?? null,
    item_gross: formatCny(it.item_gross ?? 0),
    allocated_discount: formatCny(it.allocated_discount ?? 0),
    item_net: formatCny(it.item_net ?? 0),
    is_primary_item: Boolean(it.is_primary_item),
    raw_formula_expr: it.raw_formula_expr ?? null,
  }));
  const baseHlc =
    typeof raw.base_hlc === 'string' && raw.base_hlc.length > 0
      ? raw.base_hlc
      : typeof srcH.base_hlc === 'string' && srcH.base_hlc.length > 0
        ? srcH.base_hlc
        : undefined;
  return baseHlc
    ? { header: cleanHeader, items: cleanItems, base_hlc: baseHlc }
    : { header: cleanHeader, items: cleanItems };
}

export class LedgerRepository {
  public readonly db: DatabaseSyncType;
  public readonly nodeId: string;
  public readonly hlc: HybridLogicalClock;
  public didMigrateV2 = false;
  private txDepth = 0;

  /**
   * Read-only probe to check if an existing SQLite file on disk uses legacy v1 schema.
   * Safe to call before constructing LedgerRepository (so the server can copy a safety backup first).
   */
  public static isLegacyV1DatabaseFile(dbPath: string): boolean {
    if (!dbPath || dbPath === ':memory:') return false;
    let probe: DatabaseSyncType | undefined;
    try {
      probe = new DatabaseSync(dbPath, { readOnly: true });
      const tables = new Set(
        (
          probe
            .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
            .all() as Array<{ name: string }>
        ).map((r) => r.name)
      );
      if (!tables.has('transaction_headers')) return false;
      if (tables.has('categories')) return true;
      const thCols = probe
        .prepare('PRAGMA table_info(transaction_headers)')
        .all() as Array<{ name: string }>;
      if (
        thCols.some((c) => c.name === 'platform_discount' || c.name === 'original_currency') ||
        !thCols.some((c) => c.name === 'discount' || c.name === 'recurring_rule_id')
      ) {
        return true;
      }
      const mbCols = probe
        .prepare('PRAGMA table_info(monthly_budgets)')
        .all() as Array<{ name: string }>;
      if (mbCols.some((c) => c.name === 'rollover_from_prev' || c.name === 'swept_to_fund')) {
        return true;
      }
      return false;
    } catch {
      return false;
    } finally {
      try {
        probe?.close();
      } catch {
        // ignore
      }
    }
  }

  constructor(dbPath = ':memory:', nodeId = 'local-node') {
    this.nodeId = nodeId;
    this.db = new DatabaseSync(dbPath);

    this.db.exec('PRAGMA foreign_keys = ON;');
    this.db.exec('PRAGMA busy_timeout = 5000;');
    if (dbPath !== ':memory:') {
      this.db.exec('PRAGMA journal_mode = WAL;');
      this.db.exec('PRAGMA synchronous = NORMAL;');
    }

    // If an existing v1 database is opened, run the v2 schema cleanup migration BEFORE
    // executing SCHEMA_SQL (which creates indexes on v2 columns like recurring_rule_id).
    this.ensureV2SchemaCleanupMigration();
    this.db.exec(SCHEMA_SQL);

    // Seed initial defaults only for a genuinely empty database so deleted rules/tags
    // on migrated production databases are never resurrected.
    const poolCountRow = this.db
      .prepare('SELECT COUNT(*) AS cnt FROM budget_pools')
      .get() as { cnt: number };
    if (poolCountRow.cnt === 0) {
      this.db.exec(SEED_SQL);
    }

    this.db
      .prepare('INSERT OR IGNORE INTO schema_migrations (version, name) VALUES (?, ?)')
      .run(2, '202612_v2_schema_cleanup');

    const maxHlcRow = this.db
      .prepare('SELECT MAX(hlc) as max_hlc FROM sync_oplog')
      .get() as { max_hlc: string | null } | undefined;
    this.hlc = new HybridLogicalClock(nodeId, maxHlcRow?.max_hlc ?? undefined);
  }

  private runInTransaction<T>(
    fn: () => T,
    options?: { disableForeignKeys?: boolean }
  ): T {
    if (this.txDepth > 0) {
      const spName = `sp_${this.txDepth}`;
      this.db.exec(`SAVEPOINT ${spName};`);
      this.txDepth += 1;
      try {
        const result = fn();
        this.db.exec(`RELEASE SAVEPOINT ${spName};`);
        return result;
      } catch (err) {
        try {
          this.db.exec(`ROLLBACK TO SAVEPOINT ${spName};`);
          this.db.exec(`RELEASE SAVEPOINT ${spName};`);
        } catch {
          // ignore
        }
        throw err;
      } finally {
        this.txDepth -= 1;
      }
    }

    const disableFk = Boolean(options?.disableForeignKeys);
    if (disableFk) {
      this.db.exec('PRAGMA foreign_keys = OFF;');
    }
    this.db.exec('BEGIN IMMEDIATE;');
    this.txDepth += 1;
    try {
      const result = fn();
      this.db.exec('COMMIT;');
      return result;
    } catch (err) {
      try {
        this.db.exec('ROLLBACK;');
      } catch {
        // ignore
      }
      throw err;
    } finally {
      this.txDepth -= 1;
      if (disableFk) {
        this.db.exec('PRAGMA foreign_keys = ON;');
      }
    }
  }

  private getTableNames(): Set<string> {
    const rows = this.db
      .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
      .all() as Array<{ name: string }>;
    return new Set(rows.map((r) => r.name));
  }

  private getColumnNames(table: string): Set<string> {
    const rows = this.db
      .prepare(`PRAGMA table_info(${table})`)
      .all() as Array<{ name: string }>;
    return new Set(rows.map((r) => r.name));
  }

  /**
   * Idempotent in-place migration v1 -> v2 (202612_v2_schema_cleanup).
   * Preserves all user transactions, pools, monthly base allocations, project tags,
   * recurring rules, and non-FX settings while dropping legacy schema clutter.
   */
  private ensureV2SchemaCleanupMigration(): void {
    const tables = this.getTableNames();
    if (!tables.has('budget_pools') && !tables.has('transaction_headers')) {
      return; // Brand new database
    }

    const poolCols = tables.has('budget_pools') ? this.getColumnNames('budget_pools') : new Set<string>();
    const mbCols = tables.has('monthly_budgets') ? this.getColumnNames('monthly_budgets') : new Set<string>();
    const thCols = tables.has('transaction_headers') ? this.getColumnNames('transaction_headers') : new Set<string>();
    const tiCols = tables.has('transaction_items') ? this.getColumnNames('transaction_items') : new Set<string>();
    const rrCols = tables.has('recurring_rules') ? this.getColumnNames('recurring_rules') : new Set<string>();

    const needsMigration =
      tables.has('categories') ||
      !poolCols.has('keywords') ||
      mbCols.has('rollover_from_prev') ||
      mbCols.has('reserved_fixed') ||
      mbCols.has('swept_to_fund') ||
      thCols.has('platform_discount') ||
      thCols.has('payment_discount') ||
      thCols.has('original_currency') ||
      !thCols.has('discount') ||
      !thCols.has('recurring_rule_id') ||
      tiCols.has('category_id') ||
      !tiCols.has('item_index') ||
      rrCols.has('rule_type') ||
      rrCols.has('currency') ||
      rrCols.has('category_id') ||
      rrCols.has('auto_reserve_budget');

    if (!needsMigration) {
      return;
    }

    this.runInTransaction(
      () => {
        this.db.exec(`
          CREATE TABLE IF NOT EXISTS app_settings (
              key                 VARCHAR(64) PRIMARY KEY,
              value               TEXT NOT NULL,
              updated_hlc         VARCHAR(64) DEFAULT NULL,
              updated_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
          );
          CREATE TABLE IF NOT EXISTS schema_migrations (
              version             INTEGER PRIMARY KEY,
              name                VARCHAR(128) NOT NULL,
              applied_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
          );
          CREATE TABLE IF NOT EXISTS sync_meta (
              key                 VARCHAR(64) PRIMARY KEY,
              value               TEXT NOT NULL
          );
          DROP VIEW IF EXISTS v_monthly_budget_status;
          DROP INDEX IF EXISTS idx_tx_items_category;
          DROP INDEX IF EXISTS idx_tx_headers_status;
        `);

        // 1. Collect keywords from legacy categories table grouped by default_pool_id
        const kwByPool = new Map<string, string[]>();
        if (tables.has('categories')) {
          const oldCats = this.db
            .prepare('SELECT default_pool_id, keywords FROM categories ORDER BY sort_order ASC')
            .all() as Array<{ default_pool_id: string | null; keywords: string | null }>;
          for (const c of oldCats) {
            const pid = sanitizePoolId(c.default_pool_id);
            if (!pid || !c.keywords) continue;
            const list = kwByPool.get(pid) ?? [];
            list.push(c.keywords);
            kwByPool.set(pid, list);
          }
        }

        // 2. Rebuild budget_pools
        const oldPools = tables.has('budget_pools')
          ? (this.db.prepare('SELECT * FROM budget_pools').all() as any[])
          : [];
        this.db.exec(`
          DROP TABLE IF EXISTS budget_pools_new;
          CREATE TABLE budget_pools_new (
              id                  VARCHAR(32) PRIMARY KEY,
              name                VARCHAR(64) NOT NULL,
              pool_type           VARCHAR(24) NOT NULL CHECK (pool_type IN ('FIXED','DAILY','FLEX','EMERGENCY')),
              is_monthly_budget   BOOLEAN NOT NULL DEFAULT 1,
              rollover_strategy   VARCHAR(24) NOT NULL DEFAULT 'ACCUMULATE' CHECK (rollover_strategy IN ('ACCUMULATE','RESET')),
              description         TEXT,
              keywords            TEXT DEFAULT NULL,
              sort_order          SMALLINT NOT NULL DEFAULT 100
          );
        `);
        const insPool = this.db.prepare(`
          INSERT OR REPLACE INTO budget_pools_new (
            id, name, pool_type, is_monthly_budget, rollover_strategy, description, keywords, sort_order
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        `);
        for (const p of oldPools) {
          if (p.id === 'POOL_FUND' || p.id === 'POOL_ASSET') continue;
          const mergedKw = mergeKeywordStrings(p.keywords, ...(kwByPool.get(p.id) ?? []));
          insPool.run(
            p.id,
            p.name,
            sanitizePoolType(p.pool_type),
            p.is_monthly_budget ? 1 : 0,
            sanitizeRolloverStrategy(p.rollover_strategy),
            p.description ?? null,
            mergedKw,
            p.sort_order ?? 100
          );
        }
        this.db.exec('DROP TABLE IF EXISTS budget_pools; ALTER TABLE budget_pools_new RENAME TO budget_pools;');

        // 3. Rebuild monthly_budgets
        const oldMbs = tables.has('monthly_budgets')
          ? (this.db.prepare('SELECT * FROM monthly_budgets').all() as any[])
          : [];
        this.db.exec(`
          DROP TABLE IF EXISTS monthly_budgets_new;
          CREATE TABLE monthly_budgets_new (
              id                  INTEGER PRIMARY KEY AUTOINCREMENT,
              year_month          CHAR(7) NOT NULL,
              pool_id             VARCHAR(32) NOT NULL REFERENCES budget_pools(id),
              base_allocation     NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
              note                TEXT,
              UNIQUE (year_month, pool_id)
          );
        `);
        const insMb = this.db.prepare(`
          INSERT OR IGNORE INTO monthly_budgets_new (year_month, pool_id, base_allocation, note)
          VALUES (?, ?, ?, ?)
        `);
        for (const mb of oldMbs) {
          const pid = sanitizePoolId(mb.pool_id);
          if (!pid) continue;
          insMb.run(mb.year_month, pid, formatCny(mb.base_allocation ?? 0), mb.note ?? null);
        }
        this.db.exec('DROP TABLE IF EXISTS monthly_budgets; ALTER TABLE monthly_budgets_new RENAME TO monthly_budgets;');

        // 4. Rebuild/normalize projects_and_tags (strict YYYY-MM-DD dates)
        const oldTags = tables.has('projects_and_tags')
          ? (this.db.prepare('SELECT * FROM projects_and_tags').all() as any[])
          : [];
        this.db.exec(`
          DROP TABLE IF EXISTS projects_and_tags_new;
          CREATE TABLE projects_and_tags_new (
              id                  VARCHAR(32) PRIMARY KEY,
              name                VARCHAR(64) NOT NULL UNIQUE,
              tag_type            VARCHAR(24) NOT NULL CHECK (tag_type IN ('PROJECT','SCENE','STOCK_CONSUME','OFFSET')),
              target_budget       NUMERIC(10, 2) DEFAULT NULL,
              start_date          DATE DEFAULT NULL,
              end_date            DATE DEFAULT NULL,
              is_active           BOOLEAN NOT NULL DEFAULT 1,
              created_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
          );
        `);
        const insTag = this.db.prepare(`
          INSERT OR REPLACE INTO projects_and_tags_new (
            id, name, tag_type, target_budget, start_date, end_date, is_active, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        `);
        for (const t of oldTags) {
          insTag.run(
            t.id,
            t.name,
            t.tag_type ?? 'PROJECT',
            t.target_budget != null ? formatCny(t.target_budget) : null,
            normalizeIsoDateStrict(t.start_date),
            normalizeIsoDateStrict(t.end_date),
            t.is_active ? 1 : 0,
            t.created_at ?? new Date().toISOString()
          );
        }
        this.db.exec('DROP TABLE IF EXISTS projects_and_tags; ALTER TABLE projects_and_tags_new RENAME TO projects_and_tags;');

        // 5. Rebuild recurring_rules
        const oldRules = tables.has('recurring_rules')
          ? (this.db.prepare('SELECT * FROM recurring_rules').all() as any[])
          : [];
        this.db.exec(`
          DROP TABLE IF EXISTS recurring_rules_new;
          CREATE TABLE recurring_rules_new (
              id                  INTEGER PRIMARY KEY AUTOINCREMENT,
              title               VARCHAR(64) NOT NULL,
              cron_cycle          VARCHAR(16) NOT NULL CHECK (cron_cycle IN ('MONTHLY', 'YEARLY')),
              trigger_day         SMALLINT NOT NULL,
              amount              NUMERIC(10, 2) NOT NULL,
              budget_pool_id      VARCHAR(32) REFERENCES budget_pools(id),
              is_active           BOOLEAN NOT NULL DEFAULT 1
          );
        `);
        const insRule = this.db.prepare(`
          INSERT OR REPLACE INTO recurring_rules_new (
            id, title, cron_cycle, trigger_day, amount, budget_pool_id, is_active
          ) VALUES (?, ?, ?, ?, ?, ?, ?)
        `);
        for (const r of oldRules) {
          if (r.rule_type === 'AUTO_INVEST') continue;
          insRule.run(
            r.id,
            r.title,
            r.cron_cycle === 'YEARLY' ? 'YEARLY' : 'MONTHLY',
            Math.min(31, Math.max(1, Number(r.trigger_day ?? 1))),
            formatCny(r.amount ?? 0),
            sanitizePoolId(r.budget_pool_id),
            r.is_active ? 1 : 0
          );
        }
        this.db.exec('DROP TABLE IF EXISTS recurring_rules; ALTER TABLE recurring_rules_new RENAME TO recurring_rules;');

        // 6. Rebuild transaction_headers (single discount = total_gross - total_net, no FX cols)
        const oldHeaders = tables.has('transaction_headers')
          ? (this.db.prepare('SELECT * FROM transaction_headers').all() as any[])
          : [];
        this.db.exec(`
          DROP TABLE IF EXISTS transaction_headers_new;
          CREATE TABLE transaction_headers_new (
              id                  VARCHAR(36) PRIMARY KEY,
              tx_date             DATE NOT NULL,
              tx_timestamp        TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
              tx_type             VARCHAR(24) NOT NULL CHECK (tx_type IN ('EXPENSE','INCOME')),
              total_gross         NUMERIC(12, 2) NOT NULL,
              discount            NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
              total_net           NUMERIC(12, 2) NOT NULL,
              allocation_mode     VARCHAR(20) NOT NULL DEFAULT 'PROPORTIONAL' CHECK (allocation_mode IN ('SINGLE','PROPORTIONAL','PRIMARY_ITEM','MANUAL')),
              raw_input_text      TEXT,
              merchant_or_note    TEXT,
              recurring_rule_id   INTEGER DEFAULT NULL REFERENCES recurring_rules(id) ON DELETE SET NULL,
              is_deleted          INTEGER NOT NULL DEFAULT 0,
              updated_hlc         VARCHAR(64) DEFAULT NULL,
              created_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
          );
        `);
        const insHeader = this.db.prepare(`
          INSERT OR REPLACE INTO transaction_headers_new (
            id, tx_date, tx_timestamp, tx_type, total_gross, discount, total_net,
            allocation_mode, raw_input_text, merchant_or_note, recurring_rule_id,
            is_deleted, updated_hlc, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `);
        const validTxIds = new Set<string>();
        for (const h of oldHeaders) {
          if (h.tx_type !== 'EXPENSE' && h.tx_type !== 'INCOME') continue;
          const gross = toDecimal(h.total_gross ?? 0);
          const net = toDecimal(h.total_net ?? 0);
          const discount =
            h.discount != null && h.discount !== '' && !thCols.has('platform_discount')
              ? formatCny(h.discount)
              : formatCny(gross.minus(net));
          const mode = ['SINGLE', 'PROPORTIONAL', 'PRIMARY_ITEM', 'MANUAL'].includes(
            h.allocation_mode
          )
            ? h.allocation_mode
            : 'SINGLE';
          insHeader.run(
            h.id,
            normalizeIsoDateStrict(h.tx_date) ?? h.tx_date,
            h.tx_timestamp ?? h.created_at ?? `${h.tx_date}T00:00:00.000Z`,
            h.tx_type,
            formatCny(gross),
            discount,
            formatCny(net),
            mode,
            h.raw_input_text ?? null,
            h.merchant_or_note ?? null,
            h.recurring_rule_id != null ? Number(h.recurring_rule_id) : null,
            h.is_deleted ? 1 : 0,
            h.updated_hlc ?? null,
            h.created_at ?? h.tx_timestamp ?? `${h.tx_date}T00:00:00.000Z`
          );
          validTxIds.add(h.id);
        }
        this.db.exec('DROP TABLE IF EXISTS transaction_headers; ALTER TABLE transaction_headers_new RENAME TO transaction_headers;');

        // 7. Rebuild transaction_items (drop category_id)
        const oldItems = tables.has('transaction_items')
          ? (this.db.prepare('SELECT * FROM transaction_items ORDER BY header_id ASC, id ASC').all() as any[])
          : [];
        this.db.exec(`
          DROP TABLE IF EXISTS transaction_items_new;
          CREATE TABLE transaction_items_new (
              id                  INTEGER PRIMARY KEY AUTOINCREMENT,
              header_id           VARCHAR(36) NOT NULL REFERENCES transaction_headers(id) ON DELETE CASCADE,
              item_index          INTEGER NOT NULL DEFAULT 0,
              item_name           VARCHAR(128) NOT NULL,
              budget_pool_id      VARCHAR(32) DEFAULT NULL REFERENCES budget_pools(id),
              project_tag_id      VARCHAR(32) REFERENCES projects_and_tags(id),
              item_gross          NUMERIC(12, 2) NOT NULL,
              allocated_discount  NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
              item_net            NUMERIC(12, 2) NOT NULL,
              is_primary_item     BOOLEAN NOT NULL DEFAULT 0,
              raw_formula_expr    VARCHAR(64) DEFAULT NULL
          );
        `);
        const insItem = this.db.prepare(`
          INSERT INTO transaction_items_new (
            id, header_id, item_index, item_name, budget_pool_id, project_tag_id,
            item_gross, allocated_discount, item_net, is_primary_item, raw_formula_expr
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `);
        const idxCounterByHeader = new Map<string, number>();
        for (const it of oldItems) {
          if (!validTxIds.has(it.header_id)) continue;
          const nextIdx = idxCounterByHeader.get(it.header_id) ?? 0;
          const itemIndex =
            tiCols.has('item_index') && typeof it.item_index === 'number'
              ? it.item_index
              : nextIdx;
          idxCounterByHeader.set(it.header_id, nextIdx + 1);
          insItem.run(
            it.id,
            it.header_id,
            itemIndex,
            it.item_name,
            sanitizePoolId(it.budget_pool_id),
            it.project_tag_id ?? null,
            formatCny(it.item_gross ?? 0),
            formatCny(it.allocated_discount ?? 0),
            formatCny(it.item_net ?? 0),
            it.is_primary_item ? 1 : 0,
            it.raw_formula_expr ?? null
          );
        }
        this.db.exec('DROP TABLE IF EXISTS transaction_items; ALTER TABLE transaction_items_new RENAME TO transaction_items;');

        // 8. Drop legacy categories / accounts / vouchers tables if present
        this.db.exec(`
          DROP TABLE IF EXISTS categories;
          DROP TABLE IF EXISTS vouchers;
          DROP TABLE IF EXISTS accounts;
          DROP TABLE IF EXISTS fixed_assets;
        `);

        // 9. Prune FX settings keys
        const delSetting = this.db.prepare('DELETE FROM app_settings WHERE key = ?');
        for (const k of LEGACY_FX_SETTING_KEYS) {
          delSetting.run(k);
        }

        // 10. Clean legacy sync_oplog entries & rotate server_epoch_id if DB had user rows
        if (tables.has('sync_oplog')) {
          this.db.exec(`
            DELETE FROM sync_oplog
            WHERE entity_type IN ('CATEGORY','ACCOUNT','VOUCHER','FIXED_ASSET');
          `);
          // Rewrite legacy TRANSACTION / BUDGET_POOL / MONTHLY_BUDGET / RECURRING_RULE oplog payloads
          const ops = this.db
            .prepare('SELECT hlc, entity_type, payload_json FROM sync_oplog')
            .all() as Array<{ hlc: string; entity_type: string; payload_json: string }>;
          const updOp = this.db.prepare('UPDATE sync_oplog SET payload_json = ? WHERE hlc = ?');
          for (const op of ops) {
            try {
              const p = JSON.parse(op.payload_json);
              if (op.entity_type === 'TRANSACTION') {
                updOp.run(JSON.stringify(normalizeLegacyTxPayload(p)), op.hlc);
              } else if (op.entity_type === 'MONTHLY_BUDGET' || op.entity_type === 'BUDGET') {
                if (p && typeof p === 'object') {
                  delete p.rollover_from_prev;
                  delete p.reserved_fixed;
                  delete p.swept_to_fund;
                  updOp.run(JSON.stringify(p), op.hlc);
                }
              } else if (op.entity_type === 'RECURRING_RULE') {
                if (p && typeof p === 'object') {
                  delete p.rule_type;
                  delete p.currency;
                  delete p.category_id;
                  delete p.auto_reserve_budget;
                  updOp.run(JSON.stringify(p), op.hlc);
                }
              } else if (op.entity_type === 'BUDGET_POOL') {
                if (p && typeof p === 'object') {
                  p.pool_type = sanitizePoolType(p.pool_type);
                  p.rollover_strategy = sanitizeRolloverStrategy(p.rollover_strategy);
                  updOp.run(JSON.stringify(p), op.hlc);
                }
              }
            } catch {
              // skip unparseable legacy payload
            }
          }
        }
        if (tables.has('sync_conflicts')) {
          this.db.exec(`
            DELETE FROM sync_conflicts
            WHERE conflict_type IN ('VOUCHER_DOUBLE_SPEND','CONCURRENT_FX_SETTLE');
          `);
        }

        if (validTxIds.size > 0) {
          const newEpoch = `epoch_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
          this.db
            .prepare(
              "INSERT INTO sync_meta (key, value) VALUES ('server_epoch_id', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value"
            )
            .run(newEpoch);
        }

        const fkErrors = this.db.prepare('PRAGMA foreign_key_check').all();
        if (fkErrors.length > 0) {
          throw new Error(
            `v2 schema migration foreign key check failed: ${JSON.stringify(fkErrors)}`
          );
        }

        this.didMigrateV2 = true;
      },
      { disableForeignKeys: true }
    );
  }

  private assertConservationLaw(agg: {
    header: { tx_type: string; total_gross: string; discount: string; total_net: string };
    items: Array<{ item_gross: string; allocated_discount: string; item_net: string }>;
  }): void {
    const h = agg.header;
    if (h.tx_type !== 'EXPENSE') return;
    const expectedNet = formatCny(toDecimal(h.total_gross).minus(toDecimal(h.discount)));
    if (!equalsCny(expectedNet, h.total_net)) {
      throw new Error(
        `Header conservation violation: gross (${h.total_gross}) - discount (${h.discount}) != net (${h.total_net})`
      );
    }
    if (agg.items.length > 0) {
      const sumGross = formatCny(sumCny(agg.items.map((it) => it.item_gross)));
      const sumDisc = formatCny(sumCny(agg.items.map((it) => it.allocated_discount)));
      const sumNet = formatCny(sumCny(agg.items.map((it) => it.item_net)));
      if (!equalsCny(sumGross, h.total_gross)) {
        throw new Error(
          `Conservation violation: sum(item_gross)=${sumGross} != total_gross=${h.total_gross}`
        );
      }
      if (!equalsCny(sumDisc, h.discount)) {
        throw new Error(
          `Conservation violation: sum(allocated_discount)=${sumDisc} != discount=${h.discount}`
        );
      }
      if (!equalsCny(sumNet, h.total_net)) {
        throw new Error(
          `Conservation violation: sum(item_net)=${sumNet} != total_net=${h.total_net}`
        );
      }
    }
  }

  // ==========================================================================
  // Dynamic Derived Monthly Rollover (Plan 2)
  // ==========================================================================

  private getPoolSpentByMonth(): Map<string, { gross: string; discount: string; net: string }> {
    const rows = this.db
      .prepare(`
        SELECT
          strftime('%Y-%m', th.tx_date) AS ym,
          ti.budget_pool_id AS pool_id,
          COALESCE(SUM(ti.item_gross), 0.00) AS spent_gross,
          COALESCE(SUM(ti.allocated_discount), 0.00) AS saved_discount,
          COALESCE(SUM(ti.item_net), 0.00) AS spent_net
        FROM transaction_headers th
        JOIN transaction_items ti ON ti.header_id = th.id
        JOIN budget_pools bp ON bp.id = ti.budget_pool_id
        WHERE th.is_deleted = 0
          AND th.tx_type = 'EXPENSE'
          AND (ti.project_tag_id IS NULL OR bp.is_monthly_budget = 0)
        GROUP BY ym, ti.budget_pool_id
      `)
      .all() as Array<{
      ym: string;
      pool_id: string;
      spent_gross: number;
      saved_discount: number;
      spent_net: number;
    }>;

    const map = new Map<string, { gross: string; discount: string; net: string }>();
    for (const r of rows) {
      map.set(`${r.ym}|${r.pool_id}`, {
        gross: formatCny(r.spent_gross),
        discount: formatCny(r.saved_discount),
        net: formatCny(r.spent_net),
      });
    }
    return map;
  }

  public getMonthlyBudgetStatus(
    yearMonth: string,
    currentDateStr?: string
  ): {
    pools: MonthlyBudgetStatusRow[];
    dailyPoolRemainingPerDay: string;
    totalMonthlyBudget: string;
    totalMonthlySpent: string;
    totalMonthlySaved: string;
  } {
    const allPools = (
      this.db.prepare('SELECT * FROM budget_pools ORDER BY id ASC').all() as any[]
    ).map((p) => ({
      ...p,
      is_monthly_budget: Boolean(p.is_monthly_budget),
      pool_type: sanitizePoolType(p.pool_type),
      rollover_strategy: sanitizeRolloverStrategy(p.rollover_strategy),
    })) as BudgetPool[];

    const mbRows = this.db
      .prepare('SELECT year_month, pool_id, base_allocation FROM monthly_budgets ORDER BY year_month ASC')
      .all() as Array<{ year_month: string; pool_id: string; base_allocation: number }>;

    const baseByKey = new Map<string, string>();
    let earliestYm: string | null = null;
    for (const r of mbRows) {
      baseByKey.set(`${r.year_month}|${r.pool_id}`, formatCny(r.base_allocation));
      if (earliestYm === null || r.year_month < earliestYm) {
        earliestYm = r.year_month;
      }
    }

    const spentByKey = this.getPoolSpentByMonth();
    const pools: MonthlyBudgetStatusRow[] = [];

    if (earliestYm === null || yearMonth < earliestYm) {
      for (const p of allPools) {
        const sp = spentByKey.get(`${yearMonth}|${p.id}`) ?? {
          gross: '0.00',
          discount: '0.00',
          net: '0.00',
        };
        const remaining = formatCny(toDecimal(0).minus(toDecimal(sp.net)));
        pools.push({
          year_month: yearMonth,
          pool_id: p.id,
          pool_name: p.name,
          pool_type: p.pool_type,
          base_allocation: '0.00',
          rollover_from_prev: '0.00',
          total_available_budget: '0.00',
          spent_gross: sp.gross,
          total_saved_discount: sp.discount,
          spent_net: sp.net,
          remaining_budget: remaining,
        });
      }
    } else {
      const lastBase = new Map<string, string>();
      const prevRemaining = new Map<string, string>();
      let cur = earliestYm;
      let steps = 0;
      while (cur <= yearMonth && steps < 240) {
        steps += 1;
        const isFirst = cur === earliestYm;
        for (const p of allPools) {
          const explicitBase = baseByKey.get(`${cur}|${p.id}`);
          const base = explicitBase ?? lastBase.get(p.id) ?? '0.00';
          lastBase.set(p.id, base);

          const rollover =
            isFirst || p.rollover_strategy === 'RESET'
              ? '0.00'
              : (prevRemaining.get(p.id) ?? '0.00');
          const totalAvail = formatCny(toDecimal(base).plus(toDecimal(rollover)));
          const sp = spentByKey.get(`${cur}|${p.id}`) ?? {
            gross: '0.00',
            discount: '0.00',
            net: '0.00',
          };
          const remaining = formatCny(toDecimal(totalAvail).minus(toDecimal(sp.net)));
          prevRemaining.set(p.id, remaining);

          if (cur === yearMonth) {
            pools.push({
              year_month: yearMonth,
              pool_id: p.id,
              pool_name: p.name,
              pool_type: p.pool_type,
              base_allocation: base,
              rollover_from_prev: rollover,
              total_available_budget: totalAvail,
              spent_gross: sp.gross,
              total_saved_discount: sp.discount,
              spent_net: sp.net,
              remaining_budget: remaining,
            });
          }
        }
        cur = nextYearMonth(cur);
      }
    }

    const [y, m] = yearMonth.split('-').map(Number);
    const daysInMonth = new Date(y, m, 0).getDate();
    let remainingDays = daysInMonth;
    if (currentDateStr && currentDateStr.startsWith(yearMonth)) {
      const curDay = parseInt(currentDateStr.split('-')[2], 10);
      if (!Number.isNaN(curDay)) {
        remainingDays = Math.max(1, daysInMonth - curDay + 1);
      }
    }

    const dailyPool = pools.find(
      (p) => p.pool_id === 'POOL_DAILY' || p.pool_type === 'DAILY'
    );
    const dailyPoolRemainingPerDay = dailyPool
      ? formatCny(toDecimal(dailyPool.remaining_budget).dividedBy(remainingDays))
      : '0.00';

    const monthlyPoolIds = new Set(
      allPools.filter((p) => p.is_monthly_budget).map((p) => p.id)
    );
    const monthlyPools = pools.filter((p) => monthlyPoolIds.has(p.pool_id));

    return {
      pools,
      dailyPoolRemainingPerDay,
      totalMonthlyBudget: formatCny(sumCny(monthlyPools.map((p) => p.total_available_budget))),
      totalMonthlySpent: formatCny(sumCny(monthlyPools.map((p) => p.spent_net))),
      totalMonthlySaved: formatCny(sumCny(monthlyPools.map((p) => p.total_saved_discount))),
    };
  }

  // ==========================================================================
  // Transaction CRUD
  // ==========================================================================

  public recordTransaction(
    input: Omit<TransactionAggregate, 'header' | 'items'> & {
      header: Omit<TransactionHeader, 'id' | 'tx_timestamp'> & {
        id?: string;
        tx_timestamp?: string;
      };
      items: Array<
        Omit<TransactionItem, 'id' | 'header_id'> & {
          id?: number;
          header_id?: string;
        }
      >;
    }
  ): TransactionAggregate {
    return this.runInTransaction(() => {
      const txId =
        input.header.id ??
        `tx_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
      const txDate =
        normalizeIsoDateStrict(input.header.tx_date, { throwOnInvalid: true }) ??
        getLocalTodayDateStr();
      const nowIso = new Date().toISOString();
      const txTimestamp = input.header.tx_timestamp ?? nowIso;
      const hlc = this.hlc.now();

      const header: TransactionHeader = {
        id: txId,
        tx_date: txDate,
        tx_timestamp: txTimestamp,
        tx_type: input.header.tx_type,
        total_gross: formatCny(input.header.total_gross),
        discount: formatCny(input.header.discount ?? 0),
        total_net: formatCny(input.header.total_net),
        allocation_mode: input.header.allocation_mode ?? 'SINGLE',
        raw_input_text: input.header.raw_input_text ?? null,
        merchant_or_note: input.header.merchant_or_note ?? null,
        recurring_rule_id: input.header.recurring_rule_id ?? null,
        is_deleted: Boolean(input.header.is_deleted),
        updated_hlc: hlc,
        created_at: nowIso,
      };

      const items: TransactionItem[] = input.items.map((it, idx) => ({
        id: it.id ?? 0,
        header_id: txId,
        item_index: it.item_index ?? idx,
        item_name: it.item_name,
        budget_pool_id: sanitizePoolId(it.budget_pool_id),
        project_tag_id: it.project_tag_id ?? null,
        item_gross: formatCny(it.item_gross),
        allocated_discount: formatCny(it.allocated_discount ?? 0),
        item_net: formatCny(it.item_net),
        is_primary_item: Boolean(it.is_primary_item),
        raw_formula_expr: it.raw_formula_expr ?? null,
      }));

      this.assertConservationLaw({ header, items });

      this.db
        .prepare(`
          INSERT INTO transaction_headers (
            id, tx_date, tx_timestamp, tx_type, total_gross, discount, total_net,
            allocation_mode, raw_input_text, merchant_or_note, recurring_rule_id,
            is_deleted, updated_hlc, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `)
        .run(
          header.id,
          header.tx_date,
          header.tx_timestamp,
          header.tx_type,
          header.total_gross,
          header.discount,
          header.total_net,
          header.allocation_mode,
          header.raw_input_text,
          header.merchant_or_note,
          header.recurring_rule_id ?? null,
          header.is_deleted ? 1 : 0,
          hlc,
          nowIso
        );

      const insItem = this.db.prepare(`
        INSERT INTO transaction_items (
          header_id, item_index, item_name, budget_pool_id, project_tag_id,
          item_gross, allocated_discount, item_net, is_primary_item, raw_formula_expr
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      `);
      const hydratedItems: TransactionItem[] = [];
      for (const it of items) {
        const res = insItem.run(
          txId,
          it.item_index ?? 0,
          it.item_name,
          it.budget_pool_id,
          it.project_tag_id,
          it.item_gross,
          it.allocated_discount,
          it.item_net,
          it.is_primary_item ? 1 : 0,
          it.raw_formula_expr
        );
        hydratedItems.push({ ...it, id: Number(res.lastInsertRowid) });
      }

      const agg: TransactionAggregate = { header, items: hydratedItems };
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'TRANSACTION',
        entity_id: txId,
        op_type: 'UPSERT',
        payload_json: JSON.stringify(agg),
        created_at: nowIso,
      });
      return agg;
    });
  }

  public recordFromDsl(rawText: string, txDate?: string): TransactionAggregate {
    const budgetPools = this.getBudgetPools();
    const { projectTags } = this.getMetadata();
    const parsed = parseQuickInputDsl(rawText, {
      budgetPools,
      projectTags,
      txDate,
    });
    const effectiveDate = txDate ?? getLocalTodayDateStr();

    return this.recordTransaction({
      header: {
        tx_date: effectiveDate,
        tx_type: parsed.tx_type,
        total_gross: parsed.total_gross,
        discount: parsed.discount,
        total_net: parsed.total_net,
        allocation_mode: parsed.allocation_mode,
        raw_input_text: parsed.raw_input_text,
        merchant_or_note: parsed.merchant_or_note,
      },
      items: parsed.items.map((it, idx) => ({
        item_index: idx,
        item_name: it.item_name,
        budget_pool_id: it.budget_pool_id,
        project_tag_id: it.project_tag_id,
        item_gross: it.item_gross,
        allocated_discount: it.allocated_discount,
        item_net: it.item_net,
        is_primary_item: it.is_primary_item,
        raw_formula_expr: it.raw_formula_expr,
      })),
    });
  }

  public recordManualTransaction(params: {
    tx_type: 'EXPENSE' | 'INCOME';
    tx_date?: string;
    amount: string;
    discount?: string;
    budget_pool_id?: string | null;
    project_tag_id?: string | null;
    merchant_or_note: string;
    recurring_rule_id?: number | null;
  }): TransactionAggregate {
    const txDate = params.tx_date
      ? (normalizeIsoDateStrict(params.tx_date, { throwOnInvalid: true }) as string)
      : getLocalTodayDateStr();
    const gross = formatCny(params.amount);
    const discount = params.tx_type === 'INCOME' ? '0.00' : formatCny(params.discount ?? 0);
    const net =
      params.tx_type === 'INCOME'
        ? gross
        : formatCny(toDecimal(gross).minus(toDecimal(discount)));

    let poolId = sanitizePoolId(params.budget_pool_id);
    if (params.tx_type === 'EXPENSE' && !poolId && !params.project_tag_id) {
      const pools = this.getBudgetPools();
      poolId = pools.find((p) => p.id === 'POOL_DAILY')?.id ?? pools[0]?.id ?? null;
    }

    return this.recordTransaction({
      header: {
        tx_date: txDate,
        tx_type: params.tx_type,
        total_gross: gross,
        discount,
        total_net: net,
        allocation_mode: 'SINGLE',
        raw_input_text: `手动录入：${params.merchant_or_note} ${gross}`,
        merchant_or_note: params.merchant_or_note,
        recurring_rule_id: params.recurring_rule_id ?? null,
      },
      items:
        params.tx_type === 'EXPENSE'
          ? [
              {
                item_index: 0,
                item_name: params.merchant_or_note,
                budget_pool_id: poolId,
                project_tag_id: params.project_tag_id ?? null,
                item_gross: gross,
                allocated_discount: discount,
                item_net: net,
                is_primary_item: true,
                raw_formula_expr: null,
              },
            ]
          : [],
    });
  }

  public recordBatchTransactions(
    entries: BatchTransactionEntry[],
    maxBatchSize = 100
  ): TransactionAggregate[] {
    if (!Array.isArray(entries) || entries.length === 0) {
      throw new Error('Batch entries must be a non-empty array');
    }
    if (entries.length > maxBatchSize) {
      throw new Error(
        `Batch exceeds maximum size of ${maxBatchSize} entries (got ${entries.length})`
      );
    }
    return this.runInTransaction(() =>
      entries.map((entry, idx) => {
        try {
          if (entry.mode === 'dsl') {
            return this.recordFromDsl(entry.rawText, entry.txDate);
          }
          if (entry.mode === 'manual') {
            return this.recordManualTransaction(entry);
          }
          throw new Error(`Unsupported batch entry mode at index ${idx}`);
        } catch (err) {
          const msg = err instanceof Error ? err.message : String(err);
          throw new Error(`Batch item #${idx + 1} failed: ${msg}`);
        }
      })
    );
  }

  public updateTransaction(
    txId: string,
    patch: {
      tx_date?: string;
      total_gross?: string;
      discount?: string;
      total_net?: string;
      merchant_or_note?: string;
      budget_pool_id?: string | null;
      project_tag_id?: string | null;
      recurring_rule_id?: number | null;
      item_updates?: Array<{
        index?: number;
        id?: number;
        item_name?: string;
        budget_pool_id?: string | null;
        project_tag_id?: string | null;
      }>;
    }
  ): TransactionAggregate {
    const existing = this.getAllTransactions(true).find((t) => t.header.id === txId);
    if (!existing) {
      throw new Error(`Transaction "${txId}" not found`);
    }

    const h = existing.header;
    const prevGross = h.total_gross;
    const prevNet = h.total_net;

    if (patch.tx_date !== undefined) {
      h.tx_date = normalizeIsoDateStrict(patch.tx_date, { throwOnInvalid: true }) ?? h.tx_date;
    }
    if (patch.merchant_or_note !== undefined) h.merchant_or_note = patch.merchant_or_note;
    if (patch.recurring_rule_id !== undefined) h.recurring_rule_id = patch.recurring_rule_id;
    if (patch.total_gross !== undefined) h.total_gross = formatCny(patch.total_gross);
    if (patch.discount !== undefined) h.discount = formatCny(patch.discount);

    if (patch.total_net !== undefined) {
      h.total_net = formatCny(patch.total_net);
      if (patch.discount === undefined) {
        h.discount = formatCny(toDecimal(h.total_gross).minus(toDecimal(h.total_net)));
      }
    } else if (patch.total_gross !== undefined || patch.discount !== undefined) {
      h.total_net = formatCny(toDecimal(h.total_gross).minus(toDecimal(h.discount)));
    }

    const amountsChanged =
      !equalsCny(prevGross, h.total_gross) || !equalsCny(prevNet, h.total_net);

    const prevHlc = h.updated_hlc ?? null;
    const hlc = this.hlc.now();
    h.updated_hlc = hlc;

    return this.runInTransaction(() => {
      if (existing.items.length === 1) {
        const primary = existing.items[0];
        const ip = patch.item_updates?.find(
          (u) => u.index === 0 || (u.id != null && u.id === primary.id)
        );
        if (ip?.item_name !== undefined) primary.item_name = ip.item_name;
        else if (patch.merchant_or_note !== undefined) primary.item_name = patch.merchant_or_note;
        primary.item_gross = h.total_gross;
        primary.allocated_discount = h.discount;
        primary.item_net = h.total_net;
        if (ip && 'budget_pool_id' in ip) primary.budget_pool_id = sanitizePoolId(ip.budget_pool_id);
        else if ('budget_pool_id' in patch) primary.budget_pool_id = sanitizePoolId(patch.budget_pool_id);
        if (ip && 'project_tag_id' in ip) primary.project_tag_id = ip.project_tag_id ?? null;
        else if ('project_tag_id' in patch) primary.project_tag_id = patch.project_tag_id ?? null;
      } else if (existing.items.length > 1) {
        for (let i = 0; i < existing.items.length; i++) {
          const item = existing.items[i];
          const ip = patch.item_updates?.find(
            (u) => u.index === i || (u.id != null && u.id !== 0 && u.id === item.id)
          );
          if (ip) {
            if (ip.item_name !== undefined) item.item_name = ip.item_name;
            if ('budget_pool_id' in ip) item.budget_pool_id = sanitizePoolId(ip.budget_pool_id);
            if ('project_tag_id' in ip) item.project_tag_id = ip.project_tag_id ?? null;
          } else if (item.is_primary_item) {
            if ('budget_pool_id' in patch) item.budget_pool_id = sanitizePoolId(patch.budget_pool_id);
            if ('project_tag_id' in patch) item.project_tag_id = patch.project_tag_id ?? null;
          }
        }
        if (amountsChanged) {
          const oldGrossDec = toDecimal(prevGross);
          const newGrossDec = toDecimal(h.total_gross);
          let scaledGrosses: string[];
          if (!equalsCny(prevGross, h.total_gross) && oldGrossDec.greaterThan(0)) {
            scaledGrosses = existing.items.map((it) =>
              formatCny(toDecimal(it.item_gross).times(newGrossDec).dividedBy(oldGrossDec))
            );
            const diff = toDecimal(h.total_gross).minus(sumCny(scaledGrosses));
            if (!diff.isZero()) {
              scaledGrosses[0] = formatCny(toDecimal(scaledGrosses[0]).plus(diff));
            }
          } else {
            scaledGrosses = existing.items.map((it) => it.item_gross);
          }

          const splitInputs: SplitItemInput[] = existing.items.map((it, i) => ({
            name: it.item_name,
            gross: scaledGrosses[i],
            budget_pool_id: it.budget_pool_id,
            project_tag_id: it.project_tag_id,
            is_primary: it.is_primary_item,
          }));
          const mode: AllocationMode =
            h.allocation_mode === 'MANUAL' ? 'PROPORTIONAL' : h.allocation_mode;
          const allocated = allocateSplitDiscounts(splitInputs, h.total_net, mode);
          for (let i = 0; i < existing.items.length; i++) {
            existing.items[i].item_gross = allocated[i].gross;
            existing.items[i].allocated_discount = allocated[i].allocated_discount;
            existing.items[i].item_net = allocated[i].net;
          }
        }
      }

      this.assertConservationLaw(existing);

      this.db
        .prepare(`
          UPDATE transaction_headers SET
            tx_date = ?, total_gross = ?, discount = ?, total_net = ?,
            merchant_or_note = ?, recurring_rule_id = ?, updated_hlc = ?
          WHERE id = ?
        `)
        .run(
          h.tx_date,
          h.total_gross,
          h.discount,
          h.total_net,
          h.merchant_or_note,
          h.recurring_rule_id ?? null,
          hlc,
          txId
        );

      const updItem = this.db.prepare(`
        UPDATE transaction_items SET
          item_name = ?, budget_pool_id = ?, project_tag_id = ?,
          item_gross = ?, allocated_discount = ?, item_net = ?
        WHERE id = ?
      `);
      for (const it of existing.items) {
        updItem.run(
          it.item_name,
          it.budget_pool_id,
          it.project_tag_id,
          it.item_gross,
          it.allocated_discount,
          it.item_net,
          it.id
        );
      }

      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'TRANSACTION',
        entity_id: txId,
        op_type: 'UPSERT',
        payload_json: JSON.stringify(prevHlc ? { ...existing, base_hlc: prevHlc } : existing),
        created_at: new Date().toISOString(),
      });
      return existing;
    });
  }

  public deleteTransaction(txId: string): TransactionAggregate {
    const existing = this.getAllTransactions(true).find((t) => t.header.id === txId);
    if (!existing) throw new Error(`Transaction "${txId}" not found`);
    const prevHlc = existing.header.updated_hlc ?? null;
    const hlc = this.hlc.now();
    existing.header.is_deleted = true;
    existing.header.updated_hlc = hlc;

    return this.runInTransaction(() => {
      this.db
        .prepare('UPDATE transaction_headers SET is_deleted = 1, updated_hlc = ? WHERE id = ?')
        .run(hlc, txId);
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'TRANSACTION',
        entity_id: txId,
        op_type: 'UPSERT',
        payload_json: JSON.stringify(prevHlc ? { ...existing, base_hlc: prevHlc } : existing),
        created_at: new Date().toISOString(),
      });
      return existing;
    });
  }

  // ==========================================================================
  // Budget Pools, Monthly Budgets, Project Tags & Recurring Rules
  // ==========================================================================

  public getBudgetPools(): BudgetPool[] {
    return (
      this.db.prepare('SELECT * FROM budget_pools ORDER BY sort_order ASC').all() as any[]
    ).map((p) => ({
      ...p,
      is_monthly_budget: Boolean(p.is_monthly_budget),
      pool_type: sanitizePoolType(p.pool_type),
      rollover_strategy: sanitizeRolloverStrategy(p.rollover_strategy),
      keywords: p.keywords ?? null,
    }));
  }

  public upsertBudgetPool(
    pool: Partial<BudgetPool> & { name: string; base_allocation?: string },
    baseAllocation?: string
  ): BudgetPool {
    const id = pool.id ?? `POOL_${Date.now()}`;
    const existing = this.db
      .prepare('SELECT * FROM budget_pools WHERE id = ?')
      .get(id) as any;

    const record: BudgetPool = {
      id,
      name: pool.name.trim(),
      pool_type: sanitizePoolType(pool.pool_type ?? existing?.pool_type ?? 'FLEX'),
      is_monthly_budget:
        pool.is_monthly_budget !== undefined
          ? Boolean(pool.is_monthly_budget)
          : existing
            ? Boolean(existing.is_monthly_budget)
            : true,
      rollover_strategy: sanitizeRolloverStrategy(
        pool.rollover_strategy ?? existing?.rollover_strategy ?? 'ACCUMULATE'
      ),
      description:
        pool.description !== undefined ? pool.description : (existing?.description ?? null),
      keywords:
        pool.keywords !== undefined
          ? mergeKeywordStrings(pool.keywords)
          : (existing?.keywords ?? null),
      sort_order: pool.sort_order ?? existing?.sort_order ?? 50,
    };

    const hlc = this.hlc.now();
    this.runInTransaction(() => {
      this.db
        .prepare(`
          INSERT OR REPLACE INTO budget_pools (
            id, name, pool_type, is_monthly_budget, rollover_strategy, description, keywords, sort_order
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        `)
        .run(
          record.id,
          record.name,
          record.pool_type,
          record.is_monthly_budget ? 1 : 0,
          record.rollover_strategy,
          record.description,
          record.keywords ?? null,
          record.sort_order
        );
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'BUDGET_POOL',
        entity_id: id,
        op_type: 'UPSERT',
        payload_json: JSON.stringify(record),
        created_at: new Date().toISOString(),
      });
      const effectiveBase = baseAllocation ?? pool.base_allocation;
      if (effectiveBase !== undefined && !existing) {
        const currentYm = getLocalTodayDateStr().slice(0, 7);
        this.upsertMonthlyBudget({
          year_month: currentYm,
          pool_id: id,
          base_allocation: effectiveBase,
        });
      }
    });
    return record;
  }

  public deleteBudgetPool(poolId: string): void {
    const inItems = this.db
      .prepare(
        `SELECT COUNT(*) AS cnt FROM transaction_items ti
         JOIN transaction_headers th ON th.id = ti.header_id
         WHERE ti.budget_pool_id = ? AND th.is_deleted = 0`
      )
      .get(poolId) as { cnt: number };
    if (inItems.cnt > 0) {
      throw new Error('预算池正在被交易使用，无法直接删除！请先重新分配相关交易。');
    }
    const hlc = this.hlc.now();
    this.runInTransaction(() => {
      this.db.prepare('DELETE FROM monthly_budgets WHERE pool_id = ?').run(poolId);
      this.db.prepare('DELETE FROM budget_pools WHERE id = ?').run(poolId);
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'BUDGET_POOL',
        entity_id: poolId,
        op_type: 'DELETE',
        payload_json: JSON.stringify({ id: poolId }),
        created_at: new Date().toISOString(),
      });
    });
  }

  public upsertMonthlyBudget(params: {
    year_month: string;
    pool_id: string;
    base_allocation: string;
    note?: string | null;
  }): MonthlyBudget {
    const base = formatCny(params.base_allocation);
    const note = params.note ?? null;
    const hlc = this.hlc.now();
    return this.runInTransaction(() => {
      this.db
        .prepare(`
          INSERT INTO monthly_budgets (year_month, pool_id, base_allocation, note)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(year_month, pool_id) DO UPDATE SET
            base_allocation=excluded.base_allocation,
            note=excluded.note
        `)
        .run(params.year_month, params.pool_id, base, note);
      const row = this.db
        .prepare('SELECT * FROM monthly_budgets WHERE year_month = ? AND pool_id = ?')
        .get(params.year_month, params.pool_id) as any;
      const result: MonthlyBudget = {
        id: row.id,
        year_month: row.year_month,
        pool_id: row.pool_id,
        base_allocation: formatCny(row.base_allocation),
        note: row.note ?? null,
      };
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'MONTHLY_BUDGET',
        entity_id: `${params.year_month}:${params.pool_id}`,
        op_type: 'UPSERT',
        payload_json: JSON.stringify(result),
        created_at: new Date().toISOString(),
      });
      return result;
    });
  }

  public upsertProjectTag(tag: Partial<ProjectTag> & { name: string }): ProjectTag {
    const cleanName = tag.name.trim();
    if (!cleanName) throw new Error('专项名称不能为空');
    const existing = tag.id
      ? (this.db.prepare('SELECT * FROM projects_and_tags WHERE id = ?').get(tag.id) as any)
      : (this.db.prepare('SELECT * FROM projects_and_tags WHERE name = ?').get(cleanName) as any);
    const id = tag.id ?? existing?.id ?? `TAG_${Date.now()}`;
    const startDate =
      tag.start_date !== undefined
        ? normalizeIsoDateStrict(tag.start_date, { throwOnInvalid: true })
        : (existing?.start_date ?? null);
    const endDate =
      tag.end_date !== undefined
        ? normalizeIsoDateStrict(tag.end_date, { throwOnInvalid: true })
        : (existing?.end_date ?? null);
    const targetBudget =
      tag.target_budget !== undefined
        ? tag.target_budget != null && String(tag.target_budget).trim() !== ''
          ? formatCny(tag.target_budget)
          : null
        : existing?.target_budget != null
          ? formatCny(existing.target_budget)
          : null;

    const record: ProjectTag = {
      id,
      name: cleanName,
      tag_type: tag.tag_type ?? existing?.tag_type ?? 'PROJECT',
      target_budget: targetBudget,
      start_date: startDate,
      end_date: endDate,
      is_active:
        tag.is_active !== undefined
          ? Boolean(tag.is_active)
          : existing
            ? Boolean(existing.is_active)
            : true,
    };

    const hlc = this.hlc.now();
    this.runInTransaction(() => {
      this.db
        .prepare(`
          INSERT OR REPLACE INTO projects_and_tags (
            id, name, tag_type, target_budget, start_date, end_date, is_active
          ) VALUES (?, ?, ?, ?, ?, ?, ?)
        `)
        .run(
          record.id,
          record.name,
          record.tag_type,
          record.target_budget,
          record.start_date ?? null,
          record.end_date ?? null,
          record.is_active ? 1 : 0
        );
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'PROJECT_TAG',
        entity_id: id,
        op_type: 'UPSERT',
        payload_json: JSON.stringify(record),
        created_at: new Date().toISOString(),
      });
    });
    return record;
  }

  public deleteProjectTag(tagId: string): void {
    const inUse = this.db
      .prepare(
        `SELECT COUNT(*) AS cnt FROM transaction_items ti
         JOIN transaction_headers th ON th.id = ti.header_id
         WHERE ti.project_tag_id = ? AND th.is_deleted = 0`
      )
      .get(tagId) as { cnt: number };
    if (inUse.cnt > 0) {
      throw new Error('专项预算已被交易流水引用，无法直接删除！');
    }
    const hlc = this.hlc.now();
    this.runInTransaction(() => {
      this.db.prepare('DELETE FROM projects_and_tags WHERE id = ?').run(tagId);
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'PROJECT_TAG',
        entity_id: tagId,
        op_type: 'DELETE',
        payload_json: JSON.stringify({ id: tagId }),
        created_at: new Date().toISOString(),
      });
    });
  }

  public upsertRecurringRule(
    rule: Partial<RecurringRule> & { title: string; amount: string }
  ): RecurringRule {
    const title = rule.title.trim();
    if (!title) throw new Error('规则名称不能为空');
    const cronCycle: CronCycle = rule.cron_cycle === 'YEARLY' ? 'YEARLY' : 'MONTHLY';
    const triggerDay = Math.min(31, Math.max(1, Number(rule.trigger_day ?? 1)));
    const amount = formatCny(rule.amount);
    const poolId = sanitizePoolId(rule.budget_pool_id);
    const isActive = rule.is_active !== undefined ? Boolean(rule.is_active) : true;
    const hlc = this.hlc.now();

    return this.runInTransaction(() => {
      let id = rule.id;
      if (id != null) {
        this.db
          .prepare(`
            INSERT OR REPLACE INTO recurring_rules (
              id, title, cron_cycle, trigger_day, amount, budget_pool_id, is_active
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
          `)
          .run(id, title, cronCycle, triggerDay, amount, poolId, isActive ? 1 : 0);
      } else {
        const res = this.db
          .prepare(`
            INSERT INTO recurring_rules (
              title, cron_cycle, trigger_day, amount, budget_pool_id, is_active
            ) VALUES (?, ?, ?, ?, ?, ?)
          `)
          .run(title, cronCycle, triggerDay, amount, poolId, isActive ? 1 : 0);
        id = Number(res.lastInsertRowid);
      }
      const record: RecurringRule = {
        id,
        title,
        cron_cycle: cronCycle,
        trigger_day: triggerDay,
        amount,
        budget_pool_id: poolId,
        is_active: isActive,
      };
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'RECURRING_RULE',
        entity_id: String(id),
        op_type: 'UPSERT',
        payload_json: JSON.stringify(record),
        created_at: new Date().toISOString(),
      });
      return record;
    });
  }

  public deleteRecurringRule(id: number): void {
    const hlc = this.hlc.now();
    this.runInTransaction(() => {
      this.db.prepare('DELETE FROM recurring_rules WHERE id = ?').run(id);
      this.recordOpLog({
        hlc,
        node_id: this.nodeId,
        entity_type: 'RECURRING_RULE',
        entity_id: String(id),
        op_type: 'DELETE',
        payload_json: JSON.stringify({ id }),
        created_at: new Date().toISOString(),
      });
    });
  }

  public executeRecurringRule(id: number, txDate?: string): TransactionAggregate {
    const rule = this.db
      .prepare('SELECT * FROM recurring_rules WHERE id = ?')
      .get(id) as any;
    if (!rule) throw new Error(`Recurring rule "${id}" not found`);
    return this.recordManualTransaction({
      tx_type: 'EXPENSE',
      tx_date: txDate,
      amount: formatCny(rule.amount),
      discount: '0.00',
      budget_pool_id: sanitizePoolId(rule.budget_pool_id) ?? 'POOL_FIXED',
      merchant_or_note: rule.title,
      recurring_rule_id: Number(rule.id),
    });
  }

  // ==========================================================================
  // Sync, Conflicts, Backup & Reseed
  // ==========================================================================

  private recordOpLog(entry: SyncOpLogEntry): void {
    this.db
      .prepare(`
        INSERT OR IGNORE INTO sync_oplog (
          hlc, node_id, entity_type, entity_id, op_type, payload_json, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
      `)
      .run(
        entry.hlc,
        entry.node_id,
        entry.entity_type,
        entry.entity_id,
        entry.op_type,
        entry.payload_json,
        entry.created_at
      );
  }

  private isIncomingHlcStale(
    existingHlc: string | null | undefined,
    incomingHlc: string | null | undefined
  ): boolean {
    if (!existingHlc || !incomingHlc) return false;
    try {
      return HybridLogicalClock.compare(existingHlc, incomingHlc) > 0;
    } catch {
      return false;
    }
  }

  private upsertTransactionAggregate(
    rawTx: any,
    opts?: { hlc?: string | null; respectNewerHlc?: boolean }
  ): void {
    const norm = normalizeLegacyTxPayload(rawTx);
    const h = norm?.header;
    const items: any[] = Array.isArray(norm?.items) ? norm.items : [];
    if (!h?.id || (h.tx_type !== 'EXPENSE' && h.tx_type !== 'INCOME')) return;

    const existing = this.db
      .prepare('SELECT updated_hlc FROM transaction_headers WHERE id = ?')
      .get(h.id) as { updated_hlc: string | null } | undefined;
    const targetHlc = opts?.hlc ?? h.updated_hlc ?? null;
    if (opts?.respectNewerHlc && existing && this.isIncomingHlcStale(existing.updated_hlc, targetHlc)) {
      return;
    }

    this.db
      .prepare(`
        INSERT INTO transaction_headers (
          id, tx_date, tx_timestamp, tx_type, total_gross, discount, total_net,
          allocation_mode, raw_input_text, merchant_or_note, recurring_rule_id,
          is_deleted, updated_hlc, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          tx_date=excluded.tx_date,
          tx_timestamp=excluded.tx_timestamp,
          tx_type=excluded.tx_type,
          total_gross=excluded.total_gross,
          discount=excluded.discount,
          total_net=excluded.total_net,
          allocation_mode=excluded.allocation_mode,
          raw_input_text=excluded.raw_input_text,
          merchant_or_note=excluded.merchant_or_note,
          recurring_rule_id=excluded.recurring_rule_id,
          is_deleted=excluded.is_deleted,
          updated_hlc=excluded.updated_hlc
      `)
      .run(
        h.id,
        normalizeIsoDateStrict(h.tx_date) ?? h.tx_date,
        h.tx_timestamp,
        h.tx_type,
        h.total_gross,
        h.discount,
        h.total_net,
        h.allocation_mode,
        h.raw_input_text,
        h.merchant_or_note,
        h.recurring_rule_id ?? null,
        h.is_deleted ? 1 : 0,
        targetHlc,
        h.created_at
      );

    this.db.prepare('DELETE FROM transaction_items WHERE header_id = ?').run(h.id);
    const insItem = this.db.prepare(`
      INSERT INTO transaction_items (
        header_id, item_index, item_name, budget_pool_id, project_tag_id,
        item_gross, allocated_discount, item_net, is_primary_item, raw_formula_expr
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    for (let i = 0; i < items.length; i++) {
      const it = items[i];
      insItem.run(
        h.id,
        it.item_index ?? i,
        it.item_name,
        sanitizePoolId(it.budget_pool_id),
        it.project_tag_id ?? null,
        it.item_gross,
        it.allocated_discount,
        it.item_net,
        it.is_primary_item ? 1 : 0,
        it.raw_formula_expr ?? null
      );
    }
  }

  public applyRemoteOpLogs(incomingOps: SyncOpLogEntry[]): {
    appliedCount: number;
    conflicts: SyncConflict[];
  } {
    if (incomingOps.length === 0) return { appliedCount: 0, conflicts: [] };

    const filtered: SyncOpLogEntry[] = [];
    for (const op of incomingOps) {
      if (IGNORED_ENTITY_TYPES.has(op.entity_type as string)) continue;
      if (op.entity_type === 'TRANSACTION') {
        try {
          const parsed = JSON.parse(op.payload_json);
          const h = parsed?.header ?? parsed;
          if (h?.tx_type != null && h.tx_type !== 'EXPENSE' && h.tx_type !== 'INCOME') {
            continue;
          }
          filtered.push({
            ...op,
            payload_json: JSON.stringify(normalizeLegacyTxPayload(parsed)),
          });
          continue;
        } catch {
          // keep as-is
        }
      }
      filtered.push(op);
    }

    if (filtered.length === 0) {
      return { appliedCount: incomingOps.length, conflicts: [] };
    }

    const existingOps = this.getOpLogs();
    const { winningEntities, detectedConflicts } = mergeOpLogEntries(existingOps, filtered);
    const cleanConflicts = detectedConflicts.filter(
      (c) => (c.conflict_type as string) === 'CONCURRENT_TX_EDIT'
    );

    const entityOrder: Record<string, number> = {
      BUDGET_POOL: 1,
      PROJECT_TAG: 2,
      MONTHLY_BUDGET: 3,
      BUDGET: 3,
      RECURRING_RULE: 4,
      TRANSACTION: 5,
    };
    const sortedWinning = Array.from(winningEntities.values()).sort(
      (a, b) => (entityOrder[a.entity_type] ?? 99) - (entityOrder[b.entity_type] ?? 99)
    );

    this.runInTransaction(
      () => {
        for (const op of filtered) {
          this.recordOpLog(op);
        }
        const insConflict = this.db.prepare(`
          INSERT OR IGNORE INTO sync_conflicts (
            id, conflict_type, entity_id, winner_hlc, loser_hlc,
            winner_summary, loser_summary, loser_payload_json, status, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `);
        for (const c of cleanConflicts) {
          insConflict.run(
            c.id,
            c.conflict_type,
            c.entity_id,
            c.winner_hlc,
            c.loser_hlc,
            c.winner_summary,
            c.loser_summary,
            c.loser_payload_json,
            c.status,
            c.created_at
          );
        }

        for (const win of sortedWinning) {
          let payload: any = {};
          try {
            payload = JSON.parse(win.payload_json);
          } catch {
            continue;
          }
          if (win.entity_type === 'BUDGET_POOL') {
            if (win.op_type === 'DELETE') {
              this.db.prepare('DELETE FROM budget_pools WHERE id = ?').run(win.entity_id);
            } else if (payload.id && payload.name && payload.id !== 'POOL_FUND' && payload.id !== 'POOL_ASSET') {
              this.db
                .prepare(`
                  INSERT OR REPLACE INTO budget_pools (
                    id, name, pool_type, is_monthly_budget, rollover_strategy, description, keywords, sort_order
                  ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                `)
                .run(
                  payload.id,
                  payload.name,
                  sanitizePoolType(payload.pool_type),
                  payload.is_monthly_budget === false ? 0 : 1,
                  sanitizeRolloverStrategy(payload.rollover_strategy),
                  payload.description ?? null,
                  payload.keywords ?? null,
                  payload.sort_order ?? 50
                );
            }
          } else if (win.entity_type === 'PROJECT_TAG') {
            if (win.op_type === 'DELETE') {
              this.db.prepare('DELETE FROM projects_and_tags WHERE id = ?').run(win.entity_id);
            } else if (payload.id && payload.name) {
              this.db
                .prepare(`
                  INSERT OR REPLACE INTO projects_and_tags (
                    id, name, tag_type, target_budget, start_date, end_date, is_active
                  ) VALUES (?, ?, ?, ?, ?, ?, ?)
                `)
                .run(
                  payload.id,
                  payload.name,
                  payload.tag_type ?? 'PROJECT',
                  payload.target_budget != null ? formatCny(payload.target_budget) : null,
                  normalizeIsoDateStrict(payload.start_date),
                  normalizeIsoDateStrict(payload.end_date),
                  payload.is_active === false ? 0 : 1
                );
            }
          } else if (win.entity_type === 'MONTHLY_BUDGET' || win.entity_type === 'BUDGET') {
            if (win.op_type === 'DELETE') {
              this.db
                .prepare("DELETE FROM monthly_budgets WHERE id = ? OR (year_month || ':' || pool_id) = ?")
                .run(win.entity_id, win.entity_id);
            } else if (payload.year_month && payload.pool_id) {
              const pid = sanitizePoolId(payload.pool_id);
              if (!pid) continue;
              this.db
                .prepare(`
                  INSERT INTO monthly_budgets (year_month, pool_id, base_allocation, note)
                  VALUES (?, ?, ?, ?)
                  ON CONFLICT(year_month, pool_id) DO UPDATE SET
                    base_allocation=excluded.base_allocation,
                    note=excluded.note
                `)
                .run(
                  payload.year_month,
                  pid,
                  formatCny(payload.base_allocation ?? 0),
                  payload.note ?? null
                );
            }
          } else if (win.entity_type === 'RECURRING_RULE') {
            if (win.op_type === 'DELETE') {
              this.db.prepare('DELETE FROM recurring_rules WHERE id = ?').run(win.entity_id);
            } else if (payload.rule_type !== 'AUTO_INVEST') {
              this.db
                .prepare(`
                  INSERT OR REPLACE INTO recurring_rules (
                    id, title, cron_cycle, trigger_day, amount, budget_pool_id, is_active
                  ) VALUES (?, ?, ?, ?, ?, ?, ?)
                `)
                .run(
                  payload.id || Number(win.entity_id),
                  payload.title,
                  payload.cron_cycle === 'YEARLY' ? 'YEARLY' : 'MONTHLY',
                  Math.min(31, Math.max(1, Number(payload.trigger_day ?? 1))),
                  formatCny(payload.amount ?? 0),
                  sanitizePoolId(payload.budget_pool_id),
                  payload.is_active === false ? 0 : 1
                );
            }
          } else if (win.entity_type === 'TRANSACTION') {
            const h = payload.header ?? payload;
            const txId = h?.id || win.entity_id;
            if (win.op_type === 'DELETE' || h?.is_deleted) {
              const existingRow = this.db
                .prepare('SELECT updated_hlc FROM transaction_headers WHERE id = ?')
                .get(txId) as { updated_hlc: string | null } | undefined;
              if (existingRow) {
                if (!this.isIncomingHlcStale(existingRow.updated_hlc, win.hlc)) {
                  this.db
                    .prepare('UPDATE transaction_headers SET is_deleted = 1, updated_hlc = ? WHERE id = ?')
                    .run(win.hlc, txId);
                }
              } else if (txId && h?.tx_date && (h.tx_type === 'EXPENSE' || h.tx_type === 'INCOME')) {
                this.upsertTransactionAggregate(
                  { header: { ...h, id: txId, is_deleted: true }, items: payload.items ?? [] },
                  { hlc: win.hlc, respectNewerHlc: true }
                );
              }
            } else {
              this.upsertTransactionAggregate(
                { header: { ...h, id: txId, is_deleted: false }, items: payload.items ?? [] },
                { hlc: win.hlc, respectNewerHlc: true }
              );
            }
          }
        }
      },
      { disableForeignKeys: true }
    );

    for (const op of filtered) {
      this.hlc.receive(op.hlc);
    }

    return { appliedCount: incomingOps.length, conflicts: cleanConflicts };
  }

  public getSettings(): Record<string, string> {
    const rows = this.db
      .prepare('SELECT key, value FROM app_settings ORDER BY key ASC')
      .all() as Array<{ key: string; value: string }>;
    const out: Record<string, string> = {};
    for (const row of rows) out[row.key] = row.value;
    return out;
  }

  public upsertSetting(key: string, value: string, hlc?: string | null): void {
    if (LEGACY_FX_SETTING_KEYS.includes(key)) return;
    this.db
      .prepare(`
        INSERT INTO app_settings (key, value, updated_hlc, updated_at)
        VALUES (?, ?, ?, CURRENT_TIMESTAMP)
        ON CONFLICT(key) DO UPDATE SET
          value=excluded.value,
          updated_hlc=excluded.updated_hlc,
          updated_at=CURRENT_TIMESTAMP
      `)
      .run(key, value, hlc ?? null);
  }

  public replaceSettings(settings: Record<string, string>, hlc?: string | null): void {
    this.runInTransaction(() => {
      this.db.exec('DELETE FROM app_settings;');
      const stmt = this.db.prepare(`
        INSERT INTO app_settings (key, value, updated_hlc, updated_at)
        VALUES (?, ?, ?, CURRENT_TIMESTAMP)
      `);
      for (const [k, v] of Object.entries(settings)) {
        if (!k.trim() || LEGACY_FX_SETTING_KEYS.includes(k)) continue;
        stmt.run(k, v == null ? '' : String(v), hlc ?? null);
      }
    });
  }

  public getOpLogs(): SyncOpLogEntry[] {
    return this.db
      .prepare('SELECT * FROM sync_oplog ORDER BY hlc ASC')
      .all() as unknown as SyncOpLogEntry[];
  }

  public exportFullSyncBundle(): FullSyncBundle {
    const oplogs = this.getOpLogs();
    const monthlyBudgets = (
      this.db.prepare('SELECT * FROM monthly_budgets ORDER BY year_month ASC, pool_id ASC').all() as any[]
    ).map((b) => ({
      id: b.id,
      year_month: b.year_month,
      pool_id: b.pool_id,
      base_allocation: formatCny(b.base_allocation),
      note: b.note ?? null,
    }));
    const budgetPools = this.getBudgetPools();
    const { projectTags, recurringRules } = this.getMetadata();
    const transactions = this.getAllTransactions(true);
    const settings = this.getSettings();

    const bundle: FullSyncBundle = {
      nodeId: this.nodeId,
      exportedAt: new Date().toISOString(),
      budgetPools,
      projectTags,
      recurringRules,
      oplogs,
      monthlyBudgets,
      transactions,
    };
    if (Object.keys(settings).length > 0) {
      bundle.settings = settings;
    }
    return bundle;
  }

  /**
   * Atomically restore DB from either a v2 or legacy v1 FullSyncBundle.
   */
  public reseedFromBundle(bundle: FullSyncBundle & { categories?: any[] }): void {
    this.runInTransaction(
      () => {
        this.db.exec(`
          DELETE FROM transaction_items;
          DELETE FROM transaction_headers;
          DELETE FROM sync_oplog;
          DELETE FROM sync_conflicts;
          DELETE FROM monthly_budgets;
          DELETE FROM recurring_rules;
          DELETE FROM projects_and_tags;
          DELETE FROM budget_pools;
          DELETE FROM app_settings;
        `);

        // Merge any legacy categories keywords if importing a v1 bundle
        const legacyKwByPool = new Map<string, string[]>();
        if (Array.isArray(bundle.categories)) {
          for (const c of bundle.categories) {
            const pid = sanitizePoolId(c.default_pool_id);
            if (!pid || !c.keywords) continue;
            const list = legacyKwByPool.get(pid) ?? [];
            list.push(c.keywords);
            legacyKwByPool.set(pid, list);
          }
        }

        const pools = Array.isArray(bundle.budgetPools) && bundle.budgetPools.length > 0
          ? bundle.budgetPools
          : DEFAULT_BUDGET_POOLS;
        const insPool = this.db.prepare(`
          INSERT OR REPLACE INTO budget_pools (
            id, name, pool_type, is_monthly_budget, rollover_strategy, description, keywords, sort_order
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        `);
        for (const p of pools) {
          if (p.id === 'POOL_FUND' || p.id === 'POOL_ASSET') continue;
          const kw = mergeKeywordStrings(p.keywords, ...(legacyKwByPool.get(p.id) ?? []));
          insPool.run(
            p.id,
            p.name,
            sanitizePoolType(p.pool_type),
            p.is_monthly_budget === false ? 0 : 1,
            sanitizeRolloverStrategy(p.rollover_strategy),
            p.description ?? null,
            kw,
            p.sort_order ?? 50
          );
        }

        if (Array.isArray(bundle.projectTags)) {
          const insTag = this.db.prepare(`
            INSERT OR REPLACE INTO projects_and_tags (
              id, name, tag_type, target_budget, start_date, end_date, is_active
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
          `);
          for (const t of bundle.projectTags) {
            insTag.run(
              t.id,
              t.name,
              t.tag_type ?? 'PROJECT',
              t.target_budget != null ? formatCny(t.target_budget) : null,
              normalizeIsoDateStrict(t.start_date),
              normalizeIsoDateStrict(t.end_date),
              t.is_active === false ? 0 : 1
            );
          }
        }

        if (Array.isArray(bundle.recurringRules)) {
          const insRule = this.db.prepare(`
            INSERT OR REPLACE INTO recurring_rules (
              id, title, cron_cycle, trigger_day, amount, budget_pool_id, is_active
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
          `);
          for (const r of bundle.recurringRules as any[]) {
            if (r.rule_type === 'AUTO_INVEST') continue;
            insRule.run(
              r.id,
              r.title,
              r.cron_cycle === 'YEARLY' ? 'YEARLY' : 'MONTHLY',
              Math.min(31, Math.max(1, Number(r.trigger_day ?? 1))),
              formatCny(r.amount ?? 0),
              sanitizePoolId(r.budget_pool_id),
              r.is_active === false ? 0 : 1
            );
          }
        }

        if (Array.isArray(bundle.monthlyBudgets)) {
          const insMb = this.db.prepare(`
            INSERT OR IGNORE INTO monthly_budgets (year_month, pool_id, base_allocation, note)
            VALUES (?, ?, ?, ?)
          `);
          for (const b of bundle.monthlyBudgets) {
            const pid = sanitizePoolId(b.pool_id);
            if (!pid) continue;
            insMb.run(b.year_month, pid, formatCny(b.base_allocation ?? 0), b.note ?? null);
          }
        }

        if (bundle.settings && typeof bundle.settings === 'object') {
          this.replaceSettings(bundle.settings);
        }

        if (Array.isArray(bundle.transactions)) {
          for (const tx of bundle.transactions) {
            this.upsertTransactionAggregate(tx);
          }
        }

        if (Array.isArray(bundle.oplogs) && bundle.oplogs.length > 0) {
          this.applyRemoteOpLogs(bundle.oplogs);
        }
      },
      { disableForeignKeys: true }
    );
  }

  private hydrateTransactionAggregates(headers: any[]): TransactionAggregate[] {
    const itemStmt = this.db.prepare(
      'SELECT * FROM transaction_items WHERE header_id = ? ORDER BY item_index ASC, id ASC'
    );
    return headers.map((h) => {
      const rawItems = itemStmt.all(h.id) as any[];
      return {
        header: {
          id: h.id,
          tx_date: h.tx_date,
          tx_timestamp: h.tx_timestamp,
          tx_type: h.tx_type,
          total_gross: formatCny(h.total_gross),
          discount: formatCny(h.discount ?? 0),
          total_net: formatCny(h.total_net),
          allocation_mode: h.allocation_mode,
          raw_input_text: h.raw_input_text ?? null,
          merchant_or_note: h.merchant_or_note ?? null,
          recurring_rule_id:
            h.recurring_rule_id != null ? Number(h.recurring_rule_id) : null,
          is_deleted: Boolean(h.is_deleted),
          updated_hlc: h.updated_hlc ?? undefined,
          created_at: h.created_at,
        },
        items: rawItems.map((it) => ({
          id: it.id,
          header_id: it.header_id,
          item_index:
            typeof it.item_index === 'number' && Number.isFinite(it.item_index)
              ? it.item_index
              : 0,
          item_name: it.item_name,
          budget_pool_id: it.budget_pool_id ?? null,
          project_tag_id: it.project_tag_id ?? null,
          item_gross: formatCny(it.item_gross),
          allocated_discount: formatCny(it.allocated_discount ?? 0),
          item_net: formatCny(it.item_net),
          is_primary_item: Boolean(it.is_primary_item),
          raw_formula_expr: it.raw_formula_expr ?? null,
        })),
      };
    });
  }

  public getAllTransactions(includeDeleted = true): TransactionAggregate[] {
    const headers = (
      includeDeleted
        ? this.db
            .prepare(
              'SELECT * FROM transaction_headers ORDER BY tx_date DESC, tx_timestamp DESC, id DESC'
            )
            .all()
        : this.db
            .prepare(
              'SELECT * FROM transaction_headers WHERE is_deleted = 0 ORDER BY tx_date DESC, tx_timestamp DESC, id DESC'
            )
            .all()
    ) as any[];
    return this.hydrateTransactionAggregates(headers);
  }

  public getRecentTransactions(limit = 50): TransactionAggregate[] {
    const headers = this.db
      .prepare(
        'SELECT * FROM transaction_headers WHERE is_deleted = 0 ORDER BY tx_date DESC, tx_timestamp DESC, id DESC LIMIT ?'
      )
      .all(limit) as any[];
    return this.hydrateTransactionAggregates(headers);
  }

  public getMetadata(): {
    budgetPools: BudgetPool[];
    projectTags: ProjectTag[];
    recurringRules: RecurringRule[];
  } {
    const budgetPools = this.getBudgetPools();
    const projectTags = (
      this.db.prepare('SELECT * FROM projects_and_tags ORDER BY id ASC').all() as any[]
    ).map((t) => ({
      ...t,
      target_budget: t.target_budget != null ? formatCny(t.target_budget) : null,
      is_active: Boolean(t.is_active),
    }));
    const recurringRules = (
      this.db.prepare('SELECT * FROM recurring_rules ORDER BY id ASC').all() as any[]
    ).map((r) => ({
      id: r.id,
      title: r.title,
      cron_cycle: r.cron_cycle as CronCycle,
      trigger_day: Number(r.trigger_day),
      amount: formatCny(r.amount),
      budget_pool_id: r.budget_pool_id ?? null,
      is_active: Boolean(r.is_active),
    }));
    return { budgetPools, projectTags, recurringRules };
  }

  public getConflicts(): SyncConflict[] {
    return this.db
      .prepare('SELECT * FROM sync_conflicts ORDER BY created_at DESC')
      .all() as unknown as SyncConflict[];
  }

  public resolveConflict(
    conflictId: string,
    resolution: 'KEEP_WINNER' | 'USE_LOSER'
  ): SyncConflict | null {
    return this.runInTransaction(() => {
      const conflict = this.db
        .prepare('SELECT * FROM sync_conflicts WHERE id = ?')
        .get(conflictId) as unknown as SyncConflict | undefined;
      if (!conflict) return null;

      if (resolution === 'USE_LOSER') {
        try {
          const loserPayload = JSON.parse(conflict.loser_payload_json);
          if (loserPayload?.header) {
            const newHlc = this.hlc.now();
            loserPayload.header.updated_hlc = newHlc;
            loserPayload.base_hlc = conflict.winner_hlc;
            this.applyRemoteOpLogs([
              {
                hlc: newHlc,
                node_id: this.nodeId,
                entity_type: 'TRANSACTION',
                entity_id: loserPayload.header.id,
                op_type: 'UPSERT',
                payload_json: JSON.stringify(loserPayload),
                created_at: new Date().toISOString(),
              },
            ]);
          }
        } catch {
          // ignore
        }
      }

      this.db
        .prepare("UPDATE sync_conflicts SET status = 'RESOLVED' WHERE id = ?")
        .run(conflictId);

      return { ...conflict, status: 'RESOLVED' };
    });
  }

  public close(): void {
    this.db.close();
  }
}

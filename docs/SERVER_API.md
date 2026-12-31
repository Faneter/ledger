# Geek Ledger Server API & MCP Reference (v2)

Machine- and human-readable API specification for `@ledger/server` (`apps/server`).  
Last synced with source (v2 refactor, commit `6ecab87`): `apps/server/src/app.ts`, `apps/server/src/mcp.ts`, `apps/server/src/auth.ts`, `apps/server/src/rate-limit.ts`, `apps/server/src/snapshots.ts`, `packages/core/src/types.ts`, and `packages/db/src/ledger-repository.ts`.

---

## v1 → v2 Breaking Changes & Migration Notes

The ledger backend has migrated to **Schema v2 (pure-CNY, category-free, dynamic rollover)**:

- **Removed REST endpoints (4)**:
  - `POST /api/transactions/:id/settle-fx` (FX pre-auth lifecycle removed; record estimated CNY directly)
  - `POST /api/budgets/rollover` (monthly rollover is now dynamically derived along the month chain)
  - `POST /api/categories`, `DELETE /api/categories/:id` (categories removed; route directly via `budget_pools.keywords` and `#tags`)
- **Removed MCP tools (2)**: `list_pending_fx`, `settle_fx_transaction`.
- **Schema simplifications**:
  - Pure CNY: removed `original_currency`, `original_amount`, `exchange_rate`, `settlement_status`, `hold_amount_cny`, `fx_cashback_rate`, `settled_at`, `fx_default_*` concepts.
  - Unified discount: `platform_discount` + `payment_discount` merged into a single `discount` field on `transaction_headers`.
  - Category-free: removed `categories` table and `category_id` column everywhere; DSL auto-routing uses `budget_pools.keywords` and `#pool` / `#project` tags.
  - Simplified pools & rules: `PoolType` is `FIXED | DAILY | FLEX | EMERGENCY`; `RolloverStrategy` is `ACCUMULATE | RESET`; `RecurringRule` has no `rule_type` or `currency`.
  - Added `recurring_rule_id` (nullable int) on `transaction_headers` to link executed recurring bills.
  - Sync conflict types simplified to `CONCURRENT_TX_EDIT` only.
- **Automatic safe upgrade**: When opening a legacy v1 SQLite file on disk with `BACKUP_DIR` configured, the server copies a raw safety backup (`pre-v2-migration-<timestamp>.db` plus `-wal`/`-shm`) before running the idempotent v1 → v2 migration (`schema_migrations` version `2: 202612_v2_schema_cleanup`). `POST /api/sync/reseed` still accepts both v2 and legacy v1 bundles.

---

## 1. Overview & Transport

- **Default Base URL**: `http://<host>:3456` (e.g., `http://127.0.0.1:3456` locally, `http://10.0.0.100:3456` on LAN, or `https://<domain>` behind a reverse proxy).
- **Content Format**: UTF-8 JSON (`Content-Type: application/json`).
- **Response Compression**: Responses on `/api/*` larger than `1024` bytes are gzip-compressed asynchronously (`zlib.gzip`) when `Accept-Encoding: gzip` is sent.
- **Security Response Headers**: All responses set `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, and `Referrer-Policy: no-referrer`. Responses on `/api/*` and `/mcp` also set `Cache-Control: private, no-store` to prevent accidental CDN/proxy caching.
- **HTTP Timeouts**: Defaults are `keepAliveTimeout=15s`, `headersTimeout=20s`, `requestTimeout=60s` (configurable via `HTTP_KEEP_ALIVE_TIMEOUT_MS`, `HTTP_HEADERS_TIMEOUT_MS`, `HTTP_REQUEST_TIMEOUT_MS`).
- **Access & Audit Logging**: Enabled by default (`ACCESS_LOG=true`). Emits single-line JSON entries (`http_request`, `security_event` for `401`/`403`/`429`/malformed requests, `audit_event` for `reseed`/`restore`/`simulate_crash`, and `server_error`) with IP, method, path (no query string), status, and duration — never logging API keys or request bodies.
- **Request Body Limits**:
  - Default limit: `1 MB` (`MAX_BODY_BYTES=1048576`)
  - `POST /api/sync/reseed`: `20 MB` (`MAX_RESEED_BODY_BYTES=20971520`)
  - Auth & rate-limit checks and `Content-Length` pre-checks run **before** reading/parsing request bodies.
  - Exceeding the limit returns `413 Payload Too Large` with `Connection: close`.
- **CORS Allowed Headers**: `Content-Type`, `Authorization`, `X-API-Key`, `X-Requested-With`, `X-Node-Id`, `Mcp-Session-Id` (configured via `CORS_ORIGINS`).
- **Exposed Headers**: `Mcp-Session-Id`.
- **Summary**: **29 REST endpoints** under `/api/*` + **1 stateless Remote MCP endpoint** at `POST /mcp` (**9 tools** in read-write mode, **4 tools** in read-only mode).

---

## 2. Authentication & Role Scoping

The server starts **fail-closed** unless at least one of `API_KEY`, `MCP_API_KEY`, or `ALLOW_UNAUTHENTICATED=true` (dev only) is configured.

### Supplying Credentials
Credentials are read **strictly from HTTP headers** (URL query parameters such as `?api_key=` are ignored/rejected):
1. Primary: `X-API-Key: <key>`
2. Fallback: `Authorization: Bearer <key>`

Keys are verified in constant time using SHA-256 digests + `crypto.timingSafeEqual`.

### Role Access Matrix

| Role | Credential Env Var | `GET /api/health` | `POST /mcp` | All other `/api/*` | Static SPA (when `SERVE_STATIC=true`) |
|---|---|---|---|---|---|
| `anonymous` | None / invalid | `200` (`{ "status": "ok" }` only) | `401` | `401` | `200` |
| `mcp` | `MCP_API_KEY` | `200` (`{ "status": "ok" }` only) | `200` | `403` | `200` |
| `admin` | `API_KEY` | `200` (full telemetry) | `200` | `200` | `200` |

> **Best practice**: Give `API_KEY` to Flutter sync clients / backup scripts, and give the scoped `MCP_API_KEY` to AI agents. Set `MCP_READ_ONLY=true` to disable all write tools on `/mcp`.

---

## 3. Rate Limiting & Brute-Force Protection

When `RATE_LIMIT_ENABLED=true` (default in `src/index.ts`), all `/api/*` and `/mcp` requests pass through per-IP fixed-window rate limits and auth failure lockout.

### Response Headers
- `X-RateLimit-Limit`: Bucket quota per window
- `X-RateLimit-Remaining`: Remaining requests in current window
- `X-RateLimit-Reset`: Unix epoch seconds when the window resets
- `Retry-After`: Seconds until retry is allowed (included on `429` responses)

### Tiers

| Tier | Default Limit | Matching Routes |
|---|---|---|
| `health` | `300 / 60s` | `GET /api/health` |
| `heavy` | `5 / 60s` | `POST /api/sync/reseed`, `POST /api/snapshots/:id/restore` |
| `api` | `90 / 60s` | `POST /mcp`, all other `/api/*` routes |

### Auth Brute-Force Lockout
- `15` failed `401` attempts from the same IP within `15 minutes` locks that IP out for `15 minutes`.
- During lockout, even requests with a valid key return `429` on all non-health routes.
- A successful authenticated request before reaching the threshold resets the IP's failure counter.

### Client IP Resolution (`TRUST_PROXY`)
- `TRUST_PROXY=false` (default): Uses socket remote address; completely ignores proxy headers to prevent spoofing.
- `TRUST_PROXY=true` or positive integer `N`: Reads the `N`-th IP from the **right** of `X-Forwarded-For` (never the spoofable leftmost entry).
- `TRUST_PROXY=cloudflare`: Recommended for **Cloudflare Tunnel** (with inbound ports closed and server bound to `127.0.0.1`). Prefers `CF-Connecting-IP`, falling back to rightmost `X-Forwarded-For`, `X-Real-IP`, then socket remote address.

### Minimal Route Surface Switches
Instead of maintaining complex WAF URI rules, you can trim active routes directly via `.env`:
- `ENABLE_ADMIN_API=false` (default `true`): Keeps only core client sync/conflict routes (`GET /api/health`, `GET /api/sync/status`, `POST /api/sync/exchange`, `POST /api/sync/reseed`, `GET /api/conflicts`, `POST /api/conflicts/:id/resolve`) and `POST /mcp`. All other `/api/*` endpoints return `404`.
- `ALLOW_RESEED=false` (default `true`): Disables `POST /api/sync/reseed` with `403` (checked before reading the 20 MB body). Keep `false` during normal operation and toggle `true` temporarily for disaster recovery.

### Docker Non-Root Volume Permissions
The production container runs as non-root user `node` (`UID:GID = 1000:1000`) with `init: true`, `no-new-privileges`, `cap_drop: [ALL]`, `mem_limit: 512m`, and `pids_limit: 128`. Before starting against an existing host `./data` directory, ensure ownership matches:
```bash
chown -R 1000:1000 ./data
```

---

## 4. Data Conventions, Errors & DSL Cheat Sheet

### Conventions
- **Currency**: Pure CNY only. For foreign-currency spending, enter the estimated CNY amount and note the original currency in the item text / note.
- **Money fields**: 2-decimal string (e.g., `"30.00"`, `"1234.56"`).
- **Dates**: `YYYY-MM-DD` (local timezone default when omitted); months are `YYYY-MM`.
- **Timestamps**: ISO-8601 UTC string (e.g., `"2026-12-30T12:00:00.000Z"`).
- **HLC string**: `<15-digit-epoch-ms>-<4-digit-counter>-<nodeId>`.
- **Deletes on transactions**: Soft delete (`is_deleted: true`) with an emitted HLC `sync_oplog` entry so Flutter devices reconcile cleanly.
- **Sync side effect**: Every write operation on REST or MCP calls `LedgerRepository`, which automatically appends an HLC `sync_oplog` entry visible to Flutter via `POST /api/sync/exchange`.

### HTTP Error Codes

| Status | Meaning |
|---|---|
| `400` | Validation error, malformed JSON (`-32700` on `/mcp`), DSL error, or rolled-back batch item |
| `401` | Missing or invalid API key (`WWW-Authenticate: Bearer` header included) |
| `403` | Valid `MCP_API_KEY` used on `/api/*`, or blocked static path traversal |
| `404` | Unknown endpoint, disabled `simulate-crash`, or missing conflict / snapshot |
| `405` | Non-`POST` method on `/mcp` (stateless mode rejects `GET` / `DELETE`) |
| `409` | `SERVER_EPOCH_MISMATCH` on `POST /api/sync/exchange` (rejected **before** writing ops) |
| `413` | Request body exceeds `MAX_BODY_BYTES` or `MAX_RESEED_BODY_BYTES` |
| `429` | Rate limit exceeded or temporary auth-failure lockout |
| `500` | Unexpected internal error |
| `503` | Snapshot endpoint called when `BACKUP_DIR` is not configured |

### Quick-Input DSL Cheat Sheet (v2 Pure-CNY)
Supported by `POST /api/dsl/preview`, `POST /api/transactions/dsl`, `POST /api/transactions/batch`, `preview_dsl`, `record_transaction_dsl`, and `record_transactions_batch`:
- Basic expense: `"食堂午餐 25 #饮食"`
- Inline arithmetic / discount: `"麦当劳巨无霸 35.5-10 #饮食"`
- Multi-item split (`+`): `"教材 80 + 餐饮 40 #弹性"`
- Net override (`=`, `+=`, `-=`, `*=`, `/=` with math expressions): `"打车 30 = 18.5+2"`
- Primary item marker (`*` or `!`) for `PRIMARY_ITEM` discount allocation: `"*主商品 100 + 配件 20 - 15"`
- Routing: `#pool` / `#project` tags (e.g., `#饮食`, `#固定`, `#弹性`, `#应急`, `#JLPT_N2考试专项`) or automatic keyword matching against `budget_pools.keywords` (categories no longer exist in v2).
- Foreign-currency note example: `"Porkbun域名(USD 10.37) 75 #弹性"`

---

## 5. Remote MCP Server (`POST /mcp`)

Stateless MCP Streamable HTTP endpoint built with `@modelcontextprotocol/sdk` (`StreamableHTTPServerTransport` with `sessionIdGenerator: undefined`, `enableJsonResponse: true`).

### Protocol Requirements
- **Method**: `POST /mcp` only (`GET` / `DELETE` / others return `405`).
- **Required Headers**:
  - `Content-Type: application/json`
  - `Accept: application/json, text/event-stream`
  - `X-API-Key: <MCP_API_KEY or API_KEY>` (or `Authorization: Bearer <key>`)
- **Server Info**: `{ "name": "geek-ledger", "version": "0.2.0" }`.
- **Tool Return Format**: Standard MCP `{ "content": [{ "type": "text", "text": "<pretty JSON>" }] }` (or `{ "isError": true, "content": [{ "type": "text", "text": "<error message>" }] }`).

### MCP Client Configuration Example
```json
{
  "mcpServers": {
    "geek-ledger": {
      "url": "http://10.0.0.100:3456/mcp",
      "headers": {
        "X-API-Key": "<MCP_API_KEY>"
      }
    }
  }
}
```

### Read-Only Tools (4 — always registered)

| Tool Name | Input Schema (Zod) | Return Payload (JSON in `content[0].text`) |
|---|---|---|
| `get_budget_status` | `{ yearMonth?: "YYYY-MM", currentDate?: "YYYY-MM-DD" }` | `{ yearMonth, currentDate, pools[], dailyPoolRemainingPerDay, totalMonthlyBudget, totalMonthlySpent, totalMonthlySaved }` |
| `list_transactions` | `{ limit?: int(1..200, default 30), yearMonth?: "YYYY-MM", poolId?: string, projectTagId?: string, query?: string, txType?: "EXPENSE" \| "INCOME" }` | `{ count, totalMatched, transactions: TransactionAggregate[] }` (excludes soft-deleted) |
| `get_metadata` | `{}` | `{ budgetPools[], projectTags[], recurringRules[], settings: Record<string,string> }` |
| `preview_dsl` | `{ rawText: string (min 1), txDate?: "YYYY-MM-DD" }` | `{ parsed }` (read-only; does not write DB) |

### Write Tools (5 — hidden when `MCP_READ_ONLY=true`)

Every write tool automatically persists via `LedgerRepository` and emits HLC `sync_oplog` entries for Flutter sync.

| Tool Name | Input Schema (Zod) | Return Payload (JSON in `content[0].text`) |
|---|---|---|
| `record_transaction_dsl` | `{ rawText: string (min 1), txDate?: "YYYY-MM-DD" }` | `{ transaction: TransactionAggregate }` |
| `record_manual_transaction` | `{ tx_type: "EXPENSE" \| "INCOME", amount: string, merchant_or_note: string, tx_date?: "YYYY-MM-DD", discount?: string, budget_pool_id?: string \| null, project_tag_id?: string \| null, recurring_rule_id?: int \| null }` | `{ transaction: TransactionAggregate }` |
| `record_transactions_batch` | `{ entries: Array<DslEntry \| ManualEntry> (min 1, max 100) }` — discriminated by `mode`: `"dsl"` (`{ mode: "dsl", rawText, txDate? }`) or `"manual"` (`{ mode: "manual", tx_type, amount, merchant_or_note, tx_date?, discount?, budget_pool_id?, project_tag_id?, recurring_rule_id? }`) | `{ count, transactions: TransactionAggregate[] }` (single SQLite transaction; all-or-nothing rollback) |
| `update_transaction` | `{ txId: string, tx_date?: "YYYY-MM-DD", total_gross?: string, discount?: string, total_net?: string, merchant_or_note?: string, budget_pool_id?: string \| null, project_tag_id?: string \| null, recurring_rule_id?: int \| null }` | `{ transaction: TransactionAggregate }` |
| `delete_transaction` | `{ txId: string }` | `{ deleted: true, transaction: TransactionAggregate }` (soft delete) |

---

## 6. REST API Reference (29 Endpoints)

Unless noted otherwise, all `/api/*` endpoints require `admin` role (`API_KEY`) and use the `api` rate-limit tier (`90 / 60s`).

### 6.1 System & Workspace State

| Method & Path | Auth / Tier | Request | Response (`200`) |
|---|---|---|---|
| `GET /api/health` | Any / `health` | — | Anonymous or `mcp`: `{ "status": "ok" }`.<br>`admin`: `{ status, nodeId, serverEpochId, oplogCount }` |
| `GET /api/state` | `admin` / `api` | Query: `?yearMonth=YYYY-MM&currentDate=YYYY-MM-DD` (defaults to local current month/day) | `{ nodeId, serverEpochId, yearMonth, currentDate, budgetStatus, transactions (latest 100), metadata, conflicts, oplogCount, latestHlc }` |

### 6.2 Sync, Conflicts & Disaster Recovery

| Method & Path | Auth / Tier | Request Body | Response (`200` unless noted) |
|---|---|---|---|
| `GET /api/sync/status` | `admin` / `api` | — | `{ nodeId, serverEpochId, oplogCount, latestHlc }` |
| `POST /api/sync/exchange` | `admin` / `api` | `{ sinceHlc?: string \| null, ops?: SyncOpLogEntry[], expectedServerEpochId?: string, includeFullBundle?: boolean (default true) }` | `200`: `{ serverNodeId, serverEpochId, appliedCount, serverOps, conflicts, latestHlc, fullBundle? }` (`fullBundle` omitted when `includeFullBundle === false`).<br>`409` (checked **before** writing ops): `{ error: "SERVER_EPOCH_MISMATCH", message, serverNodeId, serverEpochId, expectedServerEpochId, serverResetDetected: true }` |
| `POST /api/sync/reseed` | `admin` / `heavy` (`20 MB` cap) | `{ bundle: FullSyncBundle }` (accepts v2 or legacy v1 bundle; must contain `oplogs[]` or `transactions[]`) | Atomically resets business tables, creates automatic `pre-reseed` snapshot when DB is non-empty, restores `settings` + `transactions` snapshot, then replays `oplogs`. Returns `{ restored: true, serverEpochId, oplogCount, transactionsCount, backupSnapshotId }` |
| `GET /api/conflicts` | `admin` / `api` | — | `SyncConflict[]` |
| `POST /api/conflicts/:id/resolve` | `admin` / `api` | `{ resolution: "KEEP_WINNER" \| "USE_LOSER" }` | `{ conflict, conflicts }` (`404` if not found) |
| `POST /api/sync/simulate-crash` | `admin` / `api` | — | Only active when `ENABLE_TEST_ENDPOINTS=true` (otherwise `404`). Wipes DB and rotates epoch: `{ crashed: true, newServerEpochId, oplogCount: 0 }` |

### 6.3 Backups & Snapshots

| Method & Path | Auth / Tier | Request | Response (`200`) |
|---|---|---|---|
| `GET /api/backup/export` | `admin` / `api` | — | `FullSyncBundle` (omits `settings` key when `app_settings` is empty) |
| `GET /api/snapshots` | `admin` / `api` | — | `{ snapshots: SnapshotSummary[] }` (`503` if `BACKUP_DIR` unset) |
| `POST /api/snapshots` | `admin` / `api` | `{ reason?: string }` (default `"manual"`) | `{ snapshot: SnapshotSummary }` (`503` if disabled) |
| `GET /api/snapshots/:id` | `admin` / `api` | Path `:id` (`^[a-zA-Z0-9._-]+$`) | `{ meta: SnapshotSummary, bundle: FullSyncBundle }` (`404` if missing) |
| `POST /api/snapshots/:id/restore` | `admin` / `heavy` | — | Auto-creates `pre-restore` safety backup if DB is non-empty, then reseeds. Returns `{ restored: true, snapshot, safetyBackup, serverEpochId, oplogCount, transactionsCount }` (`404` if missing) |

### 6.4 Transactions, Batch & DSL

| Method & Path | Request | Response (`200`) |
|---|---|---|
| `POST /api/dsl/preview` | `{ rawText: string, txDate?: "YYYY-MM-DD" }` | `{ parsed }` (no DB write) |
| `POST /api/transactions/dsl` | `{ rawText: string, txDate?: "YYYY-MM-DD" }` | `{ transaction: TransactionAggregate }` |
| `POST /api/transactions/batch` | `{ entries: Array<string \| DslEntry \| ManualEntry> }` (`items` alias also accepted; `1..100` items; atomic) | `{ count, transactions: TransactionAggregate[] }` (`400` rolls back entire batch) |
| `POST /api/transactions` | Structured `{ header, items }` (`TransactionAggregate` input; enforces conservation law on `EXPENSE`) | `{ transaction: TransactionAggregate }` |
| `POST /api/transactions/manual` | `{ tx_type: "EXPENSE" \| "INCOME", tx_date?, amount, discount?, budget_pool_id?, project_tag_id?, recurring_rule_id?, merchant_or_note }` | `{ transaction: TransactionAggregate }` |
| `GET /api/transactions` | Query: `?limit=100` | `TransactionAggregate[]` (non-deleted, newest first) |
| `PUT /api/transactions/:id` | `{ tx_date?, total_gross?, discount?, total_net?, merchant_or_note?, budget_pool_id?, project_tag_id?, recurring_rule_id?, item_updates?: [{ index?, id?, item_name?, budget_pool_id?, project_tag_id? }] }` (auto re-allocates split items if totals change) | `{ transaction: TransactionAggregate }` |
| `DELETE /api/transactions/:id` | — | `{ transaction: TransactionAggregate, deleted: true }` (soft delete) |

### 6.5 Budgets

| Method & Path | Request Body | Response (`200`) |
|---|---|---|
| `POST /api/budget-pools` | `{ id?, name, pool_type?, is_monthly_budget?, rollover_strategy?, description?, keywords?, sort_order?, base_allocation? }` (`pool_type`: `FIXED \| DAILY \| FLEX \| EMERGENCY`; `rollover_strategy`: `ACCUMULATE \| RESET`) | `{ pool }` |
| `DELETE /api/budget-pools/:id` | — | `{ success: true }` |
| `POST /api/budgets/monthly` | `{ year_month: "YYYY-MM", pool_id, base_allocation, note? }` (rollover is dynamically computed across months) | `{ budget }` |

### 6.6 Project Tags & Recurring Rules

| Method & Path | Request Body | Response (`200`) |
|---|---|---|
| `POST /api/project-tags` | `{ id?, name, tag_type?, target_budget?, start_date?, end_date?, is_active? }` (`tag_type`: `PROJECT \| SCENE \| STOCK_CONSUME \| OFFSET`) | `{ tag }` |
| `DELETE /api/project-tags/:id` | — | `{ success: true }` |
| `POST /api/recurring-rules` | `{ id?, title, amount, cron_cycle?, trigger_day?, budget_pool_id?, is_active? }` (`cron_cycle`: `MONTHLY \| YEARLY`) | `{ rule }` |
| `DELETE /api/recurring-rules/:id` | — | `{ success: true }` |
| `POST /api/recurring-rules/:id/execute` | `{ txDate?: "YYYY-MM-DD" }` | `{ transaction: TransactionAggregate }` |

---

## 7. Core JSON Entity Schemas (v2)

### `BudgetPool`
```json
{
  "id": "POOL_DAILY",
  "name": "高频饮食与洗护池",
  "pool_type": "DAILY",
  "is_monthly_budget": true,
  "rollover_strategy": "ACCUMULATE",
  "description": null,
  "keywords": "饭卡,食堂,华莱士,牛奶,水果,洗发水",
  "sort_order": 20
}
```

### `MonthlyBudget` & `MonthlyBudgetStatusRow`
```json
{
  "id": 1,
  "year_month": "2026-12",
  "pool_id": "POOL_DAILY",
  "base_allocation": "650.00",
  "note": null
}
```
`get_budget_status` / `budgetStatus.pools[]` returns derived fields alongside `base_allocation`:
`{ year_month, pool_id, pool_name, pool_type, base_allocation, rollover_from_prev, total_available_budget, spent_gross, total_saved_discount, spent_net, remaining_budget }`.

### `TransactionAggregate`
```json
{
  "header": {
    "id": "TX_...",
    "tx_date": "2026-12-30",
    "tx_timestamp": "2026-12-30T12:00:00.000Z",
    "tx_type": "EXPENSE",
    "total_gross": "35.00",
    "discount": "5.00",
    "total_net": "30.00",
    "allocation_mode": "SINGLE",
    "raw_input_text": "华莱士 35-5 #饮食",
    "merchant_or_note": "华莱士",
    "recurring_rule_id": null,
    "is_deleted": false,
    "updated_hlc": "001798634765121-0001-server-master",
    "created_at": "2026-12-30T12:00:00.000Z"
  },
  "items": [
    {
      "id": 1,
      "header_id": "TX_...",
      "item_index": 0,
      "item_name": "华莱士",
      "budget_pool_id": "POOL_DAILY",
      "project_tag_id": null,
      "item_gross": "35.00",
      "allocated_discount": "5.00",
      "item_net": "30.00",
      "is_primary_item": true,
      "raw_formula_expr": "35-5"
    }
  ]
}
```
> **Flutter compatibility**: Incoming sync ops accept missing `tx_timestamp` (falls back to `created_at` → `<tx_date>T00:00:00.000Z`), `items[].tx_id` as an alias for `header_id`, `items[].item_index` ordering, and `null` for `budget_pool_id`.

### `RecurringRule`
```json
{
  "id": 1,
  "title": "每月固定话费",
  "cron_cycle": "MONTHLY",
  "trigger_day": 1,
  "amount": "86.00",
  "budget_pool_id": "POOL_FIXED",
  "is_active": true
}
```

### `SyncOpLogEntry` & `SyncConflict`
```json
{
  "hlc": "001798634765121-0001-mobile-flutter",
  "node_id": "mobile-flutter",
  "entity_type": "TRANSACTION",
  "entity_id": "tx_mobile_1",
  "op_type": "UPSERT",
  "payload_json": "{...}",
  "created_at": "2026-12-30T12:00:00.000Z"
}
```
- Supported `entity_type`: `TRANSACTION`, `BUDGET_POOL`, `MONTHLY_BUDGET`, `BUDGET`, `PROJECT_TAG`, `RECURRING_RULE`. Legacy `CATEGORY`, `ACCOUNT`, `VOUCHER`, `FIXED_ASSET` ops are ignored on ingest.
- `conflict_type`: `CONCURRENT_TX_EDIT` only (`status`: `PENDING | RESOLVED`).

### `FullSyncBundle`
```json
{
  "nodeId": "server-master",
  "exportedAt": "2026-12-30T12:00:00.000Z",
  "budgetPools": [],
  "projectTags": [],
  "recurringRules": [],
  "monthlyBudgets": [],
  "transactions": [],
  "oplogs": [],
  "settings": { "theme_mode": "system" }
}
```
(`settings` is omitted on export when `app_settings` is empty so Flutter's local settings are never wiped.)

### `SnapshotSummary`
```json
{
  "id": "snapshot_20261230-120000-123-ab12_pre-reseed",
  "filename": "snapshot_20261230-120000-123-ab12_pre-reseed.json",
  "reason": "pre-reseed",
  "createdAt": "2026-12-30T12:00:00.123Z",
  "sizeBytes": 12480,
  "transactionsCount": 218,
  "oplogCount": 202
}
```

---

## 8. Environment Variables (`apps/server/.env.example`)

| Variable | Default | Purpose |
|---|---|---|
| `HOST` | `0.0.0.0` | Listen address |
| `PORT` | `3456` | Listen port |
| `DB_PATH` | `./ledger-server.db` (`/data/ledger-server.db` in Docker) | SQLite database file (must sit on native Linux `ext4` for WAL) |
| `BACKUP_DIR` | `<dirname(DB_PATH)>/backups` | Snapshot JSON storage & `pre-v2-migration-*.db` backup directory |
| `NODE_ID` | `server-master` | HLC node identifier |
| `API_KEY` | *(required unless dev opt-out)* | Full admin key for `/api/*` and `/mcp` |
| `MCP_API_KEY` | *(optional)* | Scoped key restricted strictly to `POST /mcp` |
| `MCP_READ_ONLY` | `false` | When `true`, hides all 5 write tools on `/mcp` |
| `ALLOW_UNAUTHENTICATED` | `false` | Dev-only bypass for fail-closed auth guard |
| `ENABLE_TEST_ENDPOINTS` | `false` | Enables `POST /api/sync/simulate-crash` |
| `ENABLE_ADMIN_API` | `true` | When `false`, only core sync/conflict routes and `/mcp` remain active; other `/api/*` return `404` |
| `ALLOW_RESEED` | `true` | When `false`, `POST /api/sync/reseed` returns `403` before body read |
| `ACCESS_LOG` | `true` | Emit structured JSON access & security audit logs (never prints keys) |
| `HTTP_KEEP_ALIVE_TIMEOUT_MS` | `15000` | Node `server.keepAliveTimeout` (ms) |
| `HTTP_HEADERS_TIMEOUT_MS` | `20000` | Node `server.headersTimeout` (ms) |
| `HTTP_REQUEST_TIMEOUT_MS` | `60000` | Node `server.requestTimeout` (ms) |
| `SERVE_STATIC` | auto (`false` in Docker) | Serves `CLIENT_DIST_DIR` SPA for non-API routes |
| `CLIENT_DIST_DIR` | `../../client/dist` | Static frontend build directory |
| `CORS_ORIGINS` | `*` | Comma-separated origin whitelist or `*` |
| `MAX_SNAPSHOTS` | `20` | Max retained snapshot files |
| `AUTO_BACKUP_INTERVAL_MINUTES` | `0` | Periodic snapshot timer in minutes (`0` disables) |
| `MAX_BODY_BYTES` | `1048576` | General request body limit (bytes) |
| `MAX_RESEED_BODY_BYTES` | `20971520` | `POST /api/sync/reseed` body limit (bytes) |
| `RATE_LIMIT_ENABLED` | `true` | Enable tiered rate limiting & lockout |
| `TRUST_PROXY` | `false` | `false`, `true` (1 hop), positive integer hop count, or `cloudflare` (`CF-Connecting-IP`) |
| `RATE_LIMIT_API_WINDOW_MS` | `60000` | General `/api/*` + `/mcp` window (ms) |
| `RATE_LIMIT_API_MAX` | `90` | General bucket max requests per window |
| `RATE_LIMIT_HEAVY_WINDOW_MS` | `60000` | Heavy endpoints window (ms) |
| `RATE_LIMIT_HEAVY_MAX` | `5` | Heavy bucket max requests per window |
| `RATE_LIMIT_AUTH_WINDOW_MS` | `900000` | Failed `401` tracking window (ms) |
| `RATE_LIMIT_AUTH_MAX_FAILURES` | `15` | Failed `401` count before lockout |
| `RATE_LIMIT_AUTH_BLOCK_MS` | `900000` | Lockout duration after threshold (ms) |

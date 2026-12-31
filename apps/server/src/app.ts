import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { promisify } from 'node:util';
import { URL } from 'node:url';

const gzipAsync = promisify(zlib.gzip);
import {
  ProjectTag,
  SyncOpLogEntry,
  getLocalTodayDateStr,
  getLocalYearMonthStr,
  parseQuickInputDsl,
} from '@ledger/core';
import {
  LedgerRepository,
  type BatchTransactionEntry,
} from '@ledger/db';
import {
  authenticateRequest,
  isAuthorizedForPath,
  type AuthConfig,
  type AuthResult,
} from './auth.js';
import {
  RateLimiter,
  classifyRateLimitTier,
  resolveClientIp,
  type RateLimitConfig,
} from './rate-limit.js';
import { SnapshotManager } from './snapshots.js';
import { handleMcpHttpRequest } from './mcp.js';

export interface ServerLogEntry {
  ts: string;
  level: 'info' | 'warn' | 'error';
  event: 'http_request' | 'security_event' | 'audit_event' | 'server_error';
  ip: string;
  method: string;
  path: string;
  status: number;
  durationMs: number;
  role?: string;
  reason?: string;
  detail?: Record<string, unknown>;
}

export interface LedgerServerOptions {
  dbPath?: string;
  nodeId?: string;
  clientDistDir?: string;
  serveStatic?: boolean;
  currentYearMonth?: string;
  currentDate?: string;
  apiKey?: string;
  mcpApiKey?: string;
  requireAuth?: boolean;
  mcpReadOnly?: boolean;
  enableTestEndpoints?: boolean;
  enableAdminApi?: boolean;
  allowReseed?: boolean;
  headersTimeoutMs?: number;
  requestTimeoutMs?: number;
  keepAliveTimeoutMs?: number;
  enableAccessLog?: boolean;
  logger?: (entry: ServerLogEntry) => void;
  corsOrigins?: string[] | '*';
  backupDir?: string;
  maxSnapshots?: number;
  autoBackupIntervalMinutes?: number;
  maxBodyBytes?: number;
  maxReseedBodyBytes?: number;
  rateLimit?: RateLimitConfig;
}

export interface InjectRequest {
  method: string;
  url: string;
  body?: unknown;
  headers?: Record<string, string>;
  clientIp?: string;
}

export interface InjectResponse {
  statusCode: number;
  headers: Record<string, string>;
  body: any;
}

export interface LedgerServerInstance {
  inject(req: InjectRequest): Promise<InjectResponse>;
  listen(port: number, host?: string): Promise<http.Server>;
  close(timeoutMs?: number): Promise<void>;
  readonly repo: LedgerRepository;
  readonly serverEpochId: string;
  readonly server: http.Server | null;
}

const MIME_TYPES: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.ttf': 'font/ttf',
  '.wasm': 'application/wasm',
  '.txt': 'text/plain; charset=utf-8',
};

interface DispatchResult {
  statusCode: number;
  headers?: Record<string, string>;
  body?: any;
  isStatic?: boolean;
  filePath?: string;
}

const YEAR_MONTH_RE = /^\d{4}-(0[1-9]|1[0-2])$/;
const ISO_DATE_RE = /^(\d{4})-(\d{2})-(\d{2})$/;
const CONFLICT_RESOLVE_RE = /^\/api\/conflicts\/[^/]+\/resolve$/;

function safeDecodeParam(raw: string): string | null {
  try {
    return decodeURIComponent(raw);
  } catch {
    return null;
  }
}

function isValidYearMonth(ym: string): boolean {
  return YEAR_MONTH_RE.test(ym);
}

function isValidIsoDate(d: string): boolean {
  const m = ISO_DATE_RE.exec(d);
  if (!m) return false;
  const year = Number(m[1]);
  const month = Number(m[2]);
  const day = Number(m[3]);
  const dt = new Date(Date.UTC(year, month - 1, day));
  return (
    dt.getUTCFullYear() === year &&
    dt.getUTCMonth() === month - 1 &&
    dt.getUTCDate() === day
  );
}

function parseTransactionLimit(raw: string | null): number | null {
  if (raw === null || raw.trim() === '') return 100;
  const trimmed = raw.trim();
  if (!/^\d+$/.test(trimmed)) return null;
  const num = Number(trimmed);
  if (!Number.isSafeInteger(num) || num < 1) return null;
  return Math.min(num, 1000);
}

function isCoreClientApiRoute(method: string, pathname: string): boolean {
  if (method === 'GET' && pathname === '/api/health') return true;
  if (method === 'GET' && pathname === '/api/sync/status') return true;
  if (method === 'POST' && pathname === '/api/sync/exchange') return true;
  if (method === 'POST' && pathname === '/api/sync/reseed') return true;
  if (method === 'GET' && pathname === '/api/conflicts') return true;
  if (method === 'POST' && CONFLICT_RESOLVE_RE.test(pathname)) return true;
  return false;
}

function getSecurityHeaders(pathname: string): Record<string, string> {
  const headers: Record<string, string> = {
    'X-Content-Type-Options': 'nosniff',
    'X-Frame-Options': 'DENY',
    'Referrer-Policy': 'no-referrer',
  };
  if (pathname === '/mcp' || pathname.startsWith('/api')) {
    headers['Cache-Control'] = 'private, no-store';
  }
  return headers;
}

function applySecurityHeaders(
  pathname: string,
  res: http.ServerResponse
): void {
  const headers = getSecurityHeaders(pathname);
  for (const [k, v] of Object.entries(headers)) {
    res.setHeader(k, v);
  }
}

function defaultServerLogger(entry: ServerLogEntry): void {
  const line = JSON.stringify(entry);
  if (entry.level === 'error') {
    console.error(line);
  } else if (entry.level === 'warn') {
    console.warn(line);
  } else {
    console.log(line);
  }
}

function readRequestBody(
  req: http.IncomingMessage,
  limit: number
): Promise<
  { ok: true; raw: string } | { ok: false; reason: 'too_large' | 'aborted' }
> {
  return new Promise((resolve) => {
    const chunks: Buffer[] = [];
    let totalBytes = 0;
    let settled = false;

    const cleanup = () => {
      req.removeListener('data', onData);
      req.removeListener('end', onEnd);
      req.removeListener('error', onError);
      req.removeListener('aborted', onAborted);
    };

    const finish = (
      result:
        | { ok: true; raw: string }
        | { ok: false; reason: 'too_large' | 'aborted' }
    ) => {
      if (settled) return;
      settled = true;
      cleanup();
      resolve(result);
    };

    const onData = (chunk: Buffer | string) => {
      const buf = typeof chunk === 'string' ? Buffer.from(chunk) : chunk;
      totalBytes += buf.length;
      if (totalBytes > limit) {
        req.pause();
        finish({ ok: false, reason: 'too_large' });
        return;
      }
      chunks.push(buf);
    };

    const onEnd = () => {
      if (settled) return;
      finish({ ok: true, raw: Buffer.concat(chunks).toString('utf-8') });
    };

    const onError = () => {
      finish({ ok: false, reason: 'aborted' });
    };

    const onAborted = () => {
      finish({ ok: false, reason: 'aborted' });
    };

    req.on('data', onData);
    req.on('end', onEnd);
    req.on('error', onError);
    req.on('aborted', onAborted);
  });
}

export function createLedgerServer(
  options: LedgerServerOptions = {}
): LedgerServerInstance {
  const dbPath = options.dbPath ?? ':memory:';
  const nodeId = options.nodeId ?? 'server-master';
  const clientDistDir = options.clientDistDir;
  const serveStatic =
    options.serveStatic !== undefined
      ? options.serveStatic
      : Boolean(clientDistDir);
  const enableTestEndpoints = Boolean(options.enableTestEndpoints);
  const enableAdminApi = options.enableAdminApi ?? true;
  const allowReseed = options.allowReseed ?? true;
  const headersTimeoutMs = options.headersTimeoutMs ?? 20_000;
  const requestTimeoutMs = options.requestTimeoutMs ?? 60_000;
  const keepAliveTimeoutMs = options.keepAliveTimeoutMs ?? 15_000;
  const logSink =
    options.logger ?? (options.enableAccessLog ? defaultServerLogger : null);
  const mcpReadOnly = Boolean(options.mcpReadOnly);
  const corsOrigins: string[] | '*' = options.corsOrigins ?? '*';
  const maxBodyBytes = options.maxBodyBytes ?? 1024 * 1024;
  const maxReseedBodyBytes = options.maxReseedBodyBytes ?? 20 * 1024 * 1024;

  function emitLog(entry: ServerLogEntry): void {
    if (!logSink) return;
    try {
      logSink(entry);
    } catch {
      // Never let logging failures break request handling
    }
  }

  const authConfig: AuthConfig = {
    apiKey: options.apiKey,
    mcpApiKey: options.mcpApiKey,
    requireAuth: options.requireAuth,
  };

  const trustProxy = options.rateLimit?.trustProxy ?? false;
  const rateLimiter = options.rateLimit?.enabled
    ? new RateLimiter(options.rateLimit)
    : null;

  const snapshotManager = options.backupDir
    ? new SnapshotManager(options.backupDir, options.maxSnapshots ?? 20)
    : null;

  // Before opening/migrating a legacy v1 SQLite file on disk, copy a raw safety backup.
  if (
    options.backupDir &&
    dbPath &&
    dbPath !== ':memory:' &&
    fs.existsSync(dbPath) &&
    LedgerRepository.isLegacyV1DatabaseFile(dbPath)
  ) {
    try {
      fs.mkdirSync(options.backupDir, { recursive: true });
      const ts = new Date().toISOString().replace(/[:.]/g, '-');
      const baseDest = path.join(options.backupDir, `pre-v2-migration-${ts}.db`);
      fs.copyFileSync(dbPath, baseDest);
      for (const suffix of ['-wal', '-shm']) {
        const sidecar = `${dbPath}${suffix}`;
        if (fs.existsSync(sidecar)) {
          fs.copyFileSync(sidecar, `${baseDest}${suffix}`);
        }
      }
    } catch (err) {
      console.error('[LedgerServer] Failed to create pre-v2-migration DB backup:', err);
    }
  }

  let repo = new LedgerRepository(dbPath, nodeId);

  let autoBackupTimer: NodeJS.Timeout | null = null;
  if (
    snapshotManager &&
    options.autoBackupIntervalMinutes &&
    options.autoBackupIntervalMinutes > 0
  ) {
    autoBackupTimer = setInterval(() => {
      try {
        snapshotManager.createSnapshot(repo, 'scheduled');
      } catch (err) {
        console.error('[LedgerServer] Scheduled backup failed:', err);
      }
    }, options.autoBackupIntervalMinutes * 60_000);
    autoBackupTimer.unref?.();
  }

  // 初始化或读取服务器纪元标识 serverEpochId
  let serverEpochId: string;
  try {
    const row = repo.db
      .prepare("SELECT value FROM sync_meta WHERE key = 'server_epoch_id'")
      .get() as { value: string } | undefined;
    if (row?.value) {
      serverEpochId = row.value;
    } else {
      serverEpochId = `epoch_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
      repo.db
        .prepare(
          "INSERT OR REPLACE INTO sync_meta (key, value) VALUES ('server_epoch_id', ?)"
        )
        .run(serverEpochId);
    }
  } catch {
    serverEpochId = `epoch_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
  }

  let serverInstance: http.Server | null = null;
  let closePromise: Promise<void> | null = null;

  function getCorsHeaders(
    reqHeaders: Record<string, string | string[] | undefined>
  ): Record<string, string> {
    const out: Record<string, string> = {
      'Access-Control-Allow-Methods':
        'GET, POST, PUT, DELETE, OPTIONS, PATCH',
      'Access-Control-Allow-Headers':
        'Content-Type, Authorization, X-API-Key, X-Requested-With, X-Node-Id, Mcp-Session-Id',
      'Access-Control-Expose-Headers': 'Mcp-Session-Id',
    };
    if (corsOrigins === '*') {
      out['Access-Control-Allow-Origin'] = '*';
      return out;
    }
    const rawOrigin = reqHeaders.origin ?? reqHeaders.Origin;
    const origin = Array.isArray(rawOrigin) ? rawOrigin[0] : rawOrigin;
    if (origin && corsOrigins.includes(origin)) {
      out['Access-Control-Allow-Origin'] = origin;
      out['Vary'] = 'Origin';
    }
    return out;
  }

  function applyCorsHeaders(
    req: http.IncomingMessage,
    res: http.ServerResponse
  ): void {
    const cors = getCorsHeaders(req.headers);
    for (const [k, v] of Object.entries(cors)) {
      res.setHeader(k, v);
    }
  }

  function normalizeBatchEntries(rawList: unknown[]): BatchTransactionEntry[] {
    return rawList.map((item, idx) => {
      if (typeof item === 'string') {
        return { mode: 'dsl', rawText: item };
      }
      if (!item || typeof item !== 'object') {
        throw new Error(`Batch item #${idx}: expected string or object`);
      }
      const obj = item as Record<string, any>;
      if (obj.mode === 'dsl' || (!obj.mode && typeof obj.rawText === 'string')) {
        return {
          mode: 'dsl',
          rawText: obj.rawText,
          txDate: typeof obj.txDate === 'string' ? obj.txDate : undefined,
        };
      }
      if (
        obj.mode === 'manual' ||
        (!obj.mode &&
          typeof obj.amount === 'string' &&
          typeof obj.merchant_or_note === 'string')
      ) {
        return {
          mode: 'manual',
          tx_type: obj.tx_type === 'INCOME' ? 'INCOME' : 'EXPENSE',
          tx_date: obj.tx_date,
          amount: obj.amount,
          discount: obj.discount,
          budget_pool_id: obj.budget_pool_id,
          project_tag_id: obj.project_tag_id,
          merchant_or_note: obj.merchant_or_note,
          recurring_rule_id: obj.recurring_rule_id,
        };
      }
      throw new Error(
        `Batch item #${idx}: specify mode "dsl" (with rawText) or "manual" (with amount and merchant_or_note)`
      );
    });
  }

  function evaluateRateLimitAndAuth(
    method: string,
    pathname: string,
    headers: Record<string, string | string[] | undefined>,
    clientIp: string
  ):
    | { ok: true; auth: AuthResult; rateHeaders: Record<string, string> }
    | {
        ok: false;
        statusCode: 401 | 403 | 429;
        headers: Record<string, string>;
        body: Record<string, unknown>;
      } {
    let rateHeaders: Record<string, string> = {};
    const tier = classifyRateLimitTier(method, pathname);

    if (rateLimiter && tier !== null) {
      if (pathname !== '/api/health') {
        const blockDecision = rateLimiter.checkAuthBlock(clientIp);
        if (!blockDecision.allowed) {
          return {
            ok: false,
            statusCode: 429,
            headers: rateLimiter.buildHeaders(blockDecision),
            body: {
              error:
                'Too many failed authentication attempts; temporarily blocked',
              retryAfterSeconds: blockDecision.retryAfterSeconds,
            },
          };
        }
      }

      const decision = rateLimiter.consume(tier, clientIp);
      rateHeaders = rateLimiter.buildHeaders(decision);
      if (!decision.allowed) {
        return {
          ok: false,
          statusCode: 429,
          headers: rateHeaders,
          body: {
            error: 'Too Many Requests',
            retryAfterSeconds: decision.retryAfterSeconds,
          },
        };
      }
    }

    const auth = authenticateRequest(headers, authConfig);
    const authCheck = isAuthorizedForPath(pathname, auth);
    if (!authCheck.ok) {
      const statusCode = authCheck.statusCode ?? 401;
      const errHeaders: Record<string, string> = { ...rateHeaders };
      if (statusCode === 401) {
        errHeaders['WWW-Authenticate'] = 'Bearer';
        rateLimiter?.recordAuthFailure(clientIp);
      }
      return {
        ok: false,
        statusCode,
        headers: errHeaders,
        body: { error: authCheck.error ?? 'Unauthorized' },
      };
    }

    if (auth.authEnabled && auth.authenticated && rateLimiter) {
      rateLimiter.resetAuthFailures(clientIp);
    }

    return { ok: true, auth, rateHeaders };
  }

  async function dispatch(req: {
    method: string;
    pathname: string;
    query: URLSearchParams;
    body: any;
    headers: Record<string, string>;
    clientIp: string;
  }): Promise<DispatchResult> {
    const { method, pathname, query, body, headers, clientIp } = req;

    const gate = evaluateRateLimitAndAuth(method, pathname, headers, clientIp);
    if (!gate.ok) {
      return {
        statusCode: gate.statusCode,
        headers: gate.headers,
        body: gate.body,
      };
    }
    const { auth, rateHeaders } = gate;

    const innerResult = await dispatchAuthed({
      method,
      pathname,
      query,
      body,
      auth,
    });
    if (Object.keys(rateHeaders).length > 0) {
      return {
        ...innerResult,
        headers: {
          ...rateHeaders,
          ...(innerResult.headers ?? {}),
        },
      };
    }
    return innerResult;
  }

  async function dispatchAuthed(req: {
    method: string;
    pathname: string;
    query: URLSearchParams;
    body: any;
    auth: AuthResult;
  }): Promise<DispatchResult> {
    const { method, pathname, query, body, auth } = req;

    if (
      pathname.startsWith('/api') &&
      !enableAdminApi &&
      !isCoreClientApiRoute(method, pathname) &&
      !(enableTestEndpoints && method === 'POST' && pathname === '/api/sync/simulate-crash')
    ) {
      return {
        statusCode: 404,
        body: { error: `Endpoint not found: ${method} ${pathname}` },
      };
    }

    // 1. GET /api/health
    if (method === 'GET' && pathname === '/api/health') {
      if (auth.authEnabled && auth.role !== 'admin') {
        return {
          statusCode: 200,
          body: { status: 'ok' },
        };
      }
      const oplogs = repo.getOpLogs();
      return {
        statusCode: 200,
        body: {
          status: 'ok',
          nodeId: repo.nodeId,
          serverEpochId,
          oplogCount: oplogs.length,
        },
      };
    }

    // 2. GET /api/state
    if (method === 'GET' && pathname === '/api/state') {
      const rawYm = query.get('yearMonth');
      if (rawYm !== null && rawYm.trim() !== '' && !isValidYearMonth(rawYm.trim())) {
        return {
          statusCode: 400,
          body: { error: 'yearMonth must be a valid YYYY-MM string' },
        };
      }
      const rawCd = query.get('currentDate');
      if (rawCd !== null && rawCd.trim() !== '' && !isValidIsoDate(rawCd.trim())) {
        return {
          statusCode: 400,
          body: { error: 'currentDate must be a valid YYYY-MM-DD date' },
        };
      }
      const ym =
        (rawYm && rawYm.trim()) ||
        options.currentYearMonth ||
        getLocalYearMonthStr();
      const cd =
        (rawCd && rawCd.trim()) ||
        options.currentDate ||
        getLocalTodayDateStr();
      const oplogs = repo.getOpLogs();
      const latestHlc =
        oplogs.length > 0 ? oplogs[oplogs.length - 1].hlc : null;

      return {
        statusCode: 200,
        body: {
          nodeId: repo.nodeId,
          serverEpochId,
          yearMonth: ym,
          currentDate: cd,
          budgetStatus: repo.getMonthlyBudgetStatus(ym, cd),
          transactions: repo.getRecentTransactions(100),
          metadata: repo.getMetadata(),
          conflicts: repo.getConflicts(),
          oplogCount: oplogs.length,
          latestHlc,
        },
      };
    }

    // 3. POST /api/dsl/preview
    if (method === 'POST' && pathname === '/api/dsl/preview') {
      const { rawText, txDate } = (body as any) || {};
      if (!rawText || typeof rawText !== 'string') {
        return { statusCode: 400, body: { error: 'rawText is required' } };
      }
      try {
        const budgetPools = repo.getBudgetPools();
        const projectTags = repo.db
          .prepare('SELECT * FROM projects_and_tags')
          .all() as unknown as ProjectTag[];

        const parsed = parseQuickInputDsl(rawText, {
          budgetPools,
          projectTags,
          txDate,
        });

        return {
          statusCode: 200,
          body: {
            parsed,
          },
        };
      } catch (err) {
        return {
          statusCode: 400,
          body: { error: err instanceof Error ? err.message : String(err) },
        };
      }
    }

    // 4. POST /api/transactions/dsl
    if (method === 'POST' && pathname === '/api/transactions/dsl') {
      const { rawText, txDate } = (body as any) || {};
      if (!rawText || typeof rawText !== 'string') {
        return { statusCode: 400, body: { error: 'rawText is required' } };
      }
      try {
        const transaction = repo.recordFromDsl(rawText, txDate);
        return { statusCode: 200, body: { transaction } };
      } catch (err) {
        return {
          statusCode: 400,
          body: { error: err instanceof Error ? err.message : String(err) },
        };
      }
    }

    // 4b. POST /api/transactions/batch (atomic multi-tx recording, max 100)
    if (method === 'POST' && pathname === '/api/transactions/batch') {
      const rawList = Array.isArray((body as any)?.entries)
        ? (body as any).entries
        : Array.isArray((body as any)?.items)
          ? (body as any).items
          : null;
      if (!rawList) {
        return {
          statusCode: 400,
          body: { error: 'entries array is required' },
        };
      }
      try {
        const entries = normalizeBatchEntries(rawList);
        const transactions = repo.recordBatchTransactions(entries, 100);
        return {
          statusCode: 200,
          body: { count: transactions.length, transactions },
        };
      } catch (err) {
        return {
          statusCode: 400,
          body: { error: err instanceof Error ? err.message : String(err) },
        };
      }
    }

    // 5. POST /api/transactions
    if (method === 'POST' && pathname === '/api/transactions') {
      try {
        const transaction = repo.recordTransaction(body as any);
        return { statusCode: 200, body: { transaction } };
      } catch (err) {
        return {
          statusCode: 400,
          body: { error: err instanceof Error ? err.message : String(err) },
        };
      }
    }

    // 12. POST /api/conflicts/:id/resolve
    const conflictResolveMatch = pathname.match(/^\/api\/conflicts\/([^/]+)\/resolve$/);
    if (method === 'POST' && conflictResolveMatch) {
      const id = safeDecodeParam(conflictResolveMatch[1]);
      if (id === null) {
        return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
      }
      const { resolution } = (body as any) || {};
      if (resolution !== 'KEEP_WINNER' && resolution !== 'USE_LOSER') {
        return {
          statusCode: 400,
          body: { error: 'resolution must be KEEP_WINNER or USE_LOSER' },
        };
      }
      try {
        const conflict = repo.resolveConflict(id, resolution);
        if (!conflict) {
          return {
            statusCode: 404,
            body: { error: `Conflict with ID "${id}" not found` },
          };
        }
        return {
          statusCode: 200,
          body: { conflict, conflicts: repo.getConflicts() },
        };
      } catch (err) {
        return {
          statusCode: 400,
          body: { error: err instanceof Error ? err.message : String(err) },
        };
      }
    }

    // 13. GET /api/sync/status
    if (method === 'GET' && pathname === '/api/sync/status') {
      const oplogs = repo.getOpLogs();
      const latestHlc =
        oplogs.length > 0 ? oplogs[oplogs.length - 1].hlc : null;
      return {
        statusCode: 200,
        body: {
          nodeId: repo.nodeId,
          serverEpochId,
          oplogCount: oplogs.length,
          latestHlc,
        },
      };
    }

    // 14. POST /api/sync/exchange
    if (method === 'POST' && pathname === '/api/sync/exchange') {
      const { sinceHlc, ops, expectedServerEpochId, includeFullBundle } =
        (body as any) || {};
      if (
        typeof expectedServerEpochId === 'string' &&
        expectedServerEpochId.length > 0 &&
        expectedServerEpochId !== serverEpochId
      ) {
        return {
          statusCode: 409,
          body: {
            error: 'SERVER_EPOCH_MISMATCH',
            message: 'Server epoch has changed; resolve reset before syncing ops',
            serverNodeId: repo.nodeId,
            serverEpochId,
            expectedServerEpochId,
            serverResetDetected: true,
          },
        };
      }
      try {
        const incomingOps: SyncOpLogEntry[] = Array.isArray(ops) ? ops : [];
        const { appliedCount } = repo.applyRemoteOpLogs(incomingOps);
        const serverOps = sinceHlc
          ? (repo.db
              .prepare('SELECT * FROM sync_oplog WHERE hlc > ? ORDER BY hlc ASC')
              .all(sinceHlc) as unknown as SyncOpLogEntry[])
          : repo.getOpLogs();
        const latestRow = repo.db
          .prepare('SELECT MAX(hlc) as latest FROM sync_oplog')
          .get() as { latest: string | null } | undefined;

        const payload: Record<string, unknown> = {
          serverNodeId: repo.nodeId,
          serverEpochId,
          appliedCount,
          serverOps,
          conflicts: repo.getConflicts(),
          latestHlc: latestRow?.latest ?? null,
        };
        if (includeFullBundle !== false) {
          payload.fullBundle = repo.exportFullSyncBundle();
        }

        return {
          statusCode: 200,
          body: payload,
        };
      } catch (err) {
        return {
          statusCode: 400,
          body: { error: err instanceof Error ? err.message : String(err) },
        };
      }
    }

    // 15. POST /api/sync/reseed
    if (method === 'POST' && pathname === '/api/sync/reseed') {
      if (!allowReseed) {
        return {
          statusCode: 403,
          body: {
            error: 'Reseed is disabled on this server (ALLOW_RESEED=false)',
          },
        };
      }
      const { bundle } = (body as any) || {};
      if (
        !bundle ||
        typeof bundle !== 'object' ||
        (!Array.isArray(bundle.oplogs) && !Array.isArray(bundle.transactions))
      ) {
        return {
          statusCode: 400,
          body: { error: 'Missing valid bundle in request body' },
        };
      }
      try {
        let backupSnapshotId: string | null = null;
        if (
          snapshotManager &&
          (repo.getAllTransactions(true).length > 0 ||
            repo.getOpLogs().length > 0)
        ) {
          backupSnapshotId = snapshotManager.createSnapshot(
            repo,
            'pre-reseed'
          ).id;
        }
        repo.reseedFromBundle(bundle);
        return {
          statusCode: 200,
          body: {
            restored: true,
            serverEpochId,
            oplogCount: repo.getOpLogs().length,
            transactionsCount: repo.getAllTransactions(false).length,
            backupSnapshotId,
          },
        };
      } catch (err) {
        return {
          statusCode: 400,
          body: { error: err instanceof Error ? err.message : String(err) },
        };
      }
    }

    // 16. POST /api/sync/simulate-crash (only enabled when enableTestEndpoints=true)
    if (method === 'POST' && pathname === '/api/sync/simulate-crash') {
      if (!enableTestEndpoints) {
        return {
          statusCode: 404,
          body: { error: `Endpoint not found: ${method} ${pathname}` },
        };
      }
      try {
        repo.close();
        if (dbPath && dbPath !== ':memory:') {
          try {
            if (fs.existsSync(dbPath)) {
              fs.unlinkSync(dbPath);
            }
          } catch {}
        }
        repo = new LedgerRepository(dbPath, nodeId);
        serverEpochId = `epoch_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
        repo.db
          .prepare(
            "INSERT OR REPLACE INTO sync_meta (key, value) VALUES ('server_epoch_id', ?)"
          )
          .run(serverEpochId);

        return {
          statusCode: 200,
          body: {
            crashed: true,
            newServerEpochId: serverEpochId,
            oplogCount: 0,
          },
        };
      } catch (err) {
        return {
          statusCode: 500,
          body: { error: err instanceof Error ? err.message : String(err) },
        };
      }
    }

    // 17. GET /api/backup/export
    if (method === 'GET' && pathname === '/api/backup/export') {
      return {
        statusCode: 200,
        body: repo.exportFullSyncBundle(),
      };
    }

    // 17b. Snapshot management endpoints (/api/snapshots*)
    if (pathname === '/api/snapshots' || pathname.startsWith('/api/snapshots/')) {
      if (!snapshotManager) {
        return {
          statusCode: 503,
          body: { error: 'Snapshots are disabled (BACKUP_DIR not configured)' },
        };
      }

      if (method === 'GET' && pathname === '/api/snapshots') {
        return {
          statusCode: 200,
          body: { snapshots: snapshotManager.listSnapshots() },
        };
      }

      if (method === 'POST' && pathname === '/api/snapshots') {
        const reason =
          typeof (body as any)?.reason === 'string'
            ? (body as any).reason
            : 'manual';
        try {
          const snapshot = snapshotManager.createSnapshot(repo, reason);
          return {
            statusCode: 200,
            body: { snapshot },
          };
        } catch (err) {
          return {
            statusCode: 500,
            body: { error: err instanceof Error ? err.message : String(err) },
          };
        }
      }

      const snapRestoreMatch = pathname.match(
        /^\/api\/snapshots\/([^/]+)\/restore$/
      );
      if (method === 'POST' && snapRestoreMatch) {
        const id = safeDecodeParam(snapRestoreMatch[1]);
        if (id === null) {
          return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
        }
        try {
          const result = snapshotManager.restoreSnapshot(repo, id);
          if (!result) {
            return {
              statusCode: 404,
              body: { error: `Snapshot "${id}" not found` },
            };
          }
          return {
            statusCode: 200,
            body: {
              restored: true,
              snapshot: result.restored,
              safetyBackup: result.safetyBackup,
              serverEpochId,
              oplogCount: repo.getOpLogs().length,
              transactionsCount: repo.getAllTransactions(false).length,
            },
          };
        } catch (err) {
          return {
            statusCode: 400,
            body: { error: err instanceof Error ? err.message : String(err) },
          };
        }
      }

      const snapGetMatch = pathname.match(/^\/api\/snapshots\/([^/]+)$/);
      if (method === 'GET' && snapGetMatch) {
        const id = safeDecodeParam(snapGetMatch[1]);
        if (id === null) {
          return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
        }
        const found = snapshotManager.getSnapshotBundle(id);
        if (!found) {
          return {
            statusCode: 404,
            body: { error: `Snapshot "${id}" not found` },
          };
        }
        return {
          statusCode: 200,
          body: found,
        };
      }
    }

    // 附加只读接口便于查询
    if (method === 'GET' && pathname === '/api/conflicts') {
      return { statusCode: 200, body: repo.getConflicts() };
    }
    if (method === 'GET' && pathname === '/api/transactions') {
      const limit = parseTransactionLimit(query.get('limit'));
      if (limit === null) {
        return {
          statusCode: 400,
          body: { error: 'limit must be a positive integer (1..1000)' },
        };
      }
      return { statusCode: 200, body: repo.getRecentTransactions(limit) };
    }

    // ========================================================================
    // Stage 8: 全生命周期 CRUD REST Endpoints
    // ========================================================================

    // 18. POST /api/transactions/manual
    if (method === 'POST' && pathname === '/api/transactions/manual') {
      try {
        const tx = repo.recordManualTransaction(body as any);
        return { statusCode: 200, body: { transaction: tx } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 19. PUT /api/transactions/:id
    let txMatch = pathname.match(/^\/api\/transactions\/([^/]+)$/);
    if (method === 'PUT' && txMatch) {
      const id = safeDecodeParam(txMatch[1]);
      if (id === null) {
        return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
      }
      try {
        const tx = repo.updateTransaction(id, body as any);
        return { statusCode: 200, body: { transaction: tx } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 20. DELETE /api/transactions/:id
    if (method === 'DELETE' && txMatch) {
      const id = safeDecodeParam(txMatch[1]);
      if (id === null) {
        return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
      }
      try {
        const tx = repo.deleteTransaction(id);
        return { statusCode: 200, body: { transaction: tx, deleted: true } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 24. POST /api/budget-pools
    if (method === 'POST' && pathname === '/api/budget-pools') {
      try {
        const pool = repo.upsertBudgetPool(body as any);
        return { statusCode: 200, body: { pool } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 25. DELETE /api/budget-pools/:id
    let poolMatch = pathname.match(/^\/api\/budget-pools\/([^/]+)$/);
    if (method === 'DELETE' && poolMatch) {
      const id = safeDecodeParam(poolMatch[1]);
      if (id === null) {
        return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
      }
      try {
        repo.deleteBudgetPool(id);
        return { statusCode: 200, body: { success: true } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 26. POST /api/budgets/monthly
    if (method === 'POST' && pathname === '/api/budgets/monthly') {
      try {
        const budget = repo.upsertMonthlyBudget(body as any);
        return { statusCode: 200, body: { budget } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 29. POST /api/project-tags
    if (method === 'POST' && pathname === '/api/project-tags') {
      try {
        const tag = repo.upsertProjectTag(body as any);
        return { statusCode: 200, body: { tag } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 30. DELETE /api/project-tags/:id
    let tagMatch = pathname.match(/^\/api\/project-tags\/([^/]+)$/);
    if (method === 'DELETE' && tagMatch) {
      const id = safeDecodeParam(tagMatch[1]);
      if (id === null) {
        return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
      }
      try {
        repo.deleteProjectTag(id);
        return { statusCode: 200, body: { success: true } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 31. POST /api/recurring-rules
    if (method === 'POST' && pathname === '/api/recurring-rules') {
      try {
        const rule = repo.upsertRecurringRule(body as any);
        return { statusCode: 200, body: { rule } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 34. DELETE /api/recurring-rules/:id
    let ruleMatch = pathname.match(/^\/api\/recurring-rules\/([^/]+)$/);
    if (method === 'DELETE' && ruleMatch) {
      const decodedId = safeDecodeParam(ruleMatch[1]);
      if (decodedId === null) {
        return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
      }
      const id = Number(decodedId);
      if (!Number.isInteger(id) || id <= 0) {
        return { statusCode: 400, body: { error: 'Invalid recurring rule ID' } };
      }
      try {
        repo.deleteRecurringRule(id);
        return { statusCode: 200, body: { success: true } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 35. POST /api/recurring-rules/:id/execute
    let ruleExecMatch = pathname.match(/^\/api\/recurring-rules\/([^/]+)\/execute$/);
    if (method === 'POST' && ruleExecMatch) {
      const decodedId = safeDecodeParam(ruleExecMatch[1]);
      if (decodedId === null) {
        return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
      }
      const id = Number(decodedId);
      if (!Number.isInteger(id) || id <= 0) {
        return { statusCode: 400, body: { error: 'Invalid recurring rule ID' } };
      }
      const { txDate } = (body as any) || {};
      try {
        const tx = repo.executeRecurringRule(id, txDate);
        return { statusCode: 200, body: { transaction: tx } };
      } catch (err) {
        return { statusCode: 400, body: { error: err instanceof Error ? err.message : String(err) } };
      }
    }

    // 未知 API 路由返回 404
    if (pathname.startsWith('/api')) {
      return {
        statusCode: 404,
        body: { error: `Endpoint not found: ${method} ${pathname}` },
      };
    }

    // 静态文件与 SPA History Fallback（严格限定在 clientDistDir 根目录内）
    if (serveStatic && clientDistDir) {
      let decodedPathname = pathname;
      try {
        decodedPathname = decodeURIComponent(pathname);
      } catch {
        return { statusCode: 400, body: { error: 'Invalid URL path encoding' } };
      }

      const rootDir = path.resolve(clientDistDir);
      const rootPrefix = rootDir.endsWith(path.sep)
        ? rootDir
        : rootDir + path.sep;
      const relativeTarget = decodedPathname.replace(/^[/\\]+/, '');
      let targetPath = path.resolve(rootDir, relativeTarget);

      if (targetPath !== rootDir && !targetPath.startsWith(rootPrefix)) {
        return {
          statusCode: 403,
          body: { error: 'Forbidden' },
        };
      }

      if (fs.existsSync(targetPath) && fs.statSync(targetPath).isDirectory()) {
        targetPath = path.join(targetPath, 'index.html');
      }
      if (!fs.existsSync(targetPath)) {
        targetPath = path.join(rootDir, 'index.html');
      }
      if (
        (targetPath === rootDir || targetPath.startsWith(rootPrefix)) &&
        fs.existsSync(targetPath) &&
        fs.statSync(targetPath).isFile()
      ) {
        return {
          isStatic: true,
          filePath: targetPath,
          statusCode: 200,
        };
      }
    }

    return {
      statusCode: 404,
      body: { error: 'Not Found' },
    };
  }

  return {
    get repo() {
      return repo;
    },
    get serverEpochId() {
      return serverEpochId;
    },
    get server() {
      return serverInstance;
    },

    async inject(req: InjectRequest): Promise<InjectResponse> {
      const urlObj = new URL(req.url, 'http://localhost');
      let bodyData = req.body;
      if (typeof bodyData === 'string' && bodyData.trim().startsWith('{')) {
        try {
          bodyData = JSON.parse(bodyData);
        } catch {}
      }

      const reqHeaders = req.headers ?? {};
      const clientIp =
        req.clientIp ?? resolveClientIp('127.0.0.1', reqHeaders, trustProxy);
      const result = await dispatch({
        method: req.method.toUpperCase(),
        pathname: urlObj.pathname,
        query: urlObj.searchParams,
        body: bodyData,
        headers: reqHeaders,
        clientIp,
      });

      const securityHeaders = getSecurityHeaders(urlObj.pathname);

      if (result.isStatic && result.filePath) {
        const ext = path.extname(result.filePath).toLowerCase();
        const mime = MIME_TYPES[ext] ?? 'text/plain; charset=utf-8';
        const fileContent = fs.readFileSync(result.filePath, 'utf-8');
        return {
          statusCode: result.statusCode,
          headers: {
            'content-type': mime,
            'access-control-allow-origin': '*',
            ...securityHeaders,
            ...(result.headers ?? {}),
          },
          body: fileContent,
        };
      }

      return {
        statusCode: result.statusCode,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'access-control-allow-origin': '*',
          ...securityHeaders,
          ...(result.headers ?? {}),
        },
        body: result.body,
      };
    },

    listen(port: number, host = '0.0.0.0'): Promise<http.Server> {
      if (serverInstance) {
        return Promise.resolve(serverInstance);
      }

      return new Promise((resolve, reject) => {
        const srv = http.createServer(async (req, res) => {
          const startMs = Date.now();
          const method = (req.method ?? 'GET').toUpperCase();
          let logPath = (req.url ?? '/').split('?')[0] || '/';
          let logRole: string | undefined;
          let logReason: string | undefined;
          let logEvent: ServerLogEntry['event'] = 'http_request';
          let logDetail: Record<string, unknown> | undefined;
          const clientIp = resolveClientIp(
            req.socket?.remoteAddress,
            req.headers,
            trustProxy
          );

          try {
            applyCorsHeaders(req, res);
            applySecurityHeaders('/', res);

            if (method === 'OPTIONS') {
              res.statusCode = 204;
              res.end();
              return;
            }

            const hostHeader = req.headers.host || `localhost:${port}`;
            const rawUrl = req.url ?? '/';
            let urlObj: URL;
            try {
              urlObj = new URL(rawUrl, `http://${hostHeader}`);
            } catch {
              logReason = 'invalid_url_or_host';
              logEvent = 'security_event';
              res.statusCode = 400;
              res.setHeader('Content-Type', 'application/json; charset=utf-8');
              res.end(
                JSON.stringify({ error: 'Invalid Request URL or Host header' })
              );
              return;
            }

            const pathname = urlObj.pathname;
            logPath = pathname;
            applySecurityHeaders(pathname, res);

            // Reject raw path traversal before URL normalization collapses `..`
            if (serveStatic && !pathname.startsWith('/api') && pathname !== '/mcp') {
              const pathPart = rawUrl.split('?')[0];
              const decodedRaw = safeDecodeParam(pathPart);
              if (decodedRaw === null) {
                logReason = 'invalid_path_encoding';
                logEvent = 'security_event';
                res.statusCode = 400;
                res.setHeader('Content-Type', 'application/json; charset=utf-8');
                res.end(JSON.stringify({ error: 'Invalid URL path encoding' }));
                return;
              }
              if (/(^|[/\\])\.\.([/\\]|$)/.test(decodedRaw)) {
                logReason = 'path_traversal_blocked';
                logEvent = 'security_event';
                res.statusCode = 403;
                res.setHeader('Content-Type', 'application/json; charset=utf-8');
                res.end(JSON.stringify({ error: 'Forbidden' }));
                return;
              }
            }

            // Strictly run rate-limit & auth BEFORE reading or parsing request body
            const gate = evaluateRateLimitAndAuth(
              method,
              pathname,
              req.headers,
              clientIp
            );
            if (!gate.ok) {
              logEvent = 'security_event';
              if (gate.statusCode === 429) {
                logReason =
                  typeof gate.body.error === 'string' &&
                  gate.body.error.includes('authentication')
                    ? 'auth_blocked'
                    : 'rate_limit';
              } else if (gate.statusCode === 401) {
                logReason = 'auth_failed';
              } else {
                logReason = 'forbidden';
              }
              res.statusCode = gate.statusCode;
              if (
                req.headers['transfer-encoding'] ||
                (typeof req.headers['content-length'] === 'string' &&
                  Number(req.headers['content-length'].trim()) > 0)
              ) {
                res.setHeader('Connection', 'close');
              }
              for (const [k, v] of Object.entries(gate.headers)) {
                res.setHeader(k, v);
              }
              res.setHeader('Content-Type', 'application/json; charset=utf-8');
              res.end(JSON.stringify(gate.body));
              return;
            }
            const { auth, rateHeaders } = gate;
            logRole = auth.role;
            for (const [k, v] of Object.entries(rateHeaders)) {
              res.setHeader(k, v);
            }

            // Early reject disabled reseed BEFORE reading up to 20MB body
            if (
              method === 'POST' &&
              pathname === '/api/sync/reseed' &&
              !allowReseed
            ) {
              logEvent = 'security_event';
              logReason = 'reseed_disabled';
              res.statusCode = 403;
              if (
                req.headers['transfer-encoding'] ||
                (typeof req.headers['content-length'] === 'string' &&
                  Number(req.headers['content-length'].trim()) > 0)
              ) {
                res.setHeader('Connection', 'close');
              }
              res.setHeader('Content-Type', 'application/json; charset=utf-8');
              res.end(
                JSON.stringify({
                  error:
                    'Reseed is disabled on this server (ALLOW_RESEED=false)',
                })
              );
              return;
            }

            // Read request body with Content-Length pre-check and stream-safe cap
            let bodyData: any = undefined;
            if (['POST', 'PUT', 'PATCH', 'DELETE'].includes(method)) {
              const limit =
                pathname === '/api/sync/reseed'
                  ? maxReseedBodyBytes
                  : maxBodyBytes;
              const rawContentLength = req.headers['content-length'];
              if (typeof rawContentLength === 'string') {
                const parsedLen = Number(rawContentLength.trim());
                if (Number.isFinite(parsedLen) && parsedLen > limit) {
                  logEvent = 'security_event';
                  logReason = 'payload_too_large';
                  res.statusCode = 413;
                  res.setHeader('Connection', 'close');
                  res.setHeader(
                    'Content-Type',
                    'application/json; charset=utf-8'
                  );
                  res.end(
                    JSON.stringify({
                      error: `Payload Too Large: request body exceeds ${limit} bytes`,
                    })
                  );
                  return;
                }
              }

              const bodyResult = await readRequestBody(req, limit);
              if (!bodyResult.ok) {
                if (bodyResult.reason === 'too_large') {
                  logEvent = 'security_event';
                  logReason = 'payload_too_large';
                  res.statusCode = 413;
                  res.setHeader('Connection', 'close');
                  res.setHeader(
                    'Content-Type',
                    'application/json; charset=utf-8'
                  );
                  res.end(
                    JSON.stringify({
                      error: `Payload Too Large: request body exceeds ${limit} bytes`,
                    })
                  );
                  return;
                }
                logReason = 'client_aborted';
                if (!res.writableEnded) {
                  res.destroy();
                }
                return;
              }

              if (bodyResult.raw.trim().length > 0) {
                try {
                  bodyData = JSON.parse(bodyResult.raw);
                } catch {
                  res.statusCode = 400;
                  res.setHeader(
                    'Content-Type',
                    'application/json; charset=utf-8'
                  );
                  if (pathname === '/mcp') {
                    res.end(
                      JSON.stringify({
                        jsonrpc: '2.0',
                        error: {
                          code: -32700,
                          message: 'Parse error: invalid JSON',
                        },
                        id: null,
                      })
                    );
                  } else {
                    res.end(
                      JSON.stringify({ error: 'Invalid JSON request body' })
                    );
                  }
                  return;
                }
              }
            }

            // Remote MCP endpoint (Streamable HTTP, stateless)
            if (pathname === '/mcp') {
              await handleMcpHttpRequest(req, res, bodyData, {
                getRepo: () => repo,
                readOnly: mcpReadOnly,
              });
              return;
            }

            const result = await dispatchAuthed({
              method,
              pathname,
              query: urlObj.searchParams,
              body: bodyData,
              auth,
            });

            if (result.isStatic && result.filePath) {
              try {
                const ext = path.extname(result.filePath).toLowerCase();
                const mime = MIME_TYPES[ext] ?? 'application/octet-stream';
                const content = fs.readFileSync(result.filePath);
                res.statusCode = result.statusCode;
                res.setHeader('Content-Type', mime);
                res.end(content);
                return;
              } catch {
                res.statusCode = 404;
                res.setHeader('Content-Type', 'application/json; charset=utf-8');
                res.end(JSON.stringify({ error: 'File Not Found' }));
                return;
              }
            }

            res.statusCode = result.statusCode;
            for (const [k, v] of Object.entries(result.headers ?? {})) {
              res.setHeader(k, v);
            }
            if (!res.hasHeader('Content-Type')) {
              res.setHeader('Content-Type', 'application/json; charset=utf-8');
            }

            if (
              method === 'POST' &&
              (pathname === '/api/sync/reseed' ||
                /^\/api\/snapshots\/[^/]+\/restore$/.test(pathname) ||
                pathname === '/api/sync/simulate-crash')
            ) {
              logEvent = 'audit_event';
              logReason =
                pathname === '/api/sync/reseed'
                  ? 'reseed'
                  : pathname === '/api/sync/simulate-crash'
                    ? 'simulate_crash'
                    : 'snapshot_restore';
              if (result.body && typeof result.body === 'object') {
                logDetail = {
                  restored: result.body.restored,
                  backupSnapshotId:
                    result.body.backupSnapshotId ??
                    result.body.safetyBackup?.id ??
                    null,
                };
              }
            } else if (
              res.statusCode === 401 ||
              res.statusCode === 403 ||
              res.statusCode === 429
            ) {
              logEvent = 'security_event';
            } else if (res.statusCode >= 500) {
              logEvent = 'server_error';
            }

            const payloadBuf =
              typeof result.body === 'string'
                ? Buffer.from(result.body, 'utf-8')
                : Buffer.from(JSON.stringify(result.body), 'utf-8');

            const acceptEncoding = String(req.headers['accept-encoding'] ?? '');
            if (
              pathname.startsWith('/api') &&
              acceptEncoding.includes('gzip') &&
              payloadBuf.length > 1024
            ) {
              const compressed = await gzipAsync(payloadBuf);
              res.setHeader('Content-Encoding', 'gzip');
              const prevVary = res.getHeader('Vary');
              res.setHeader(
                'Vary',
                prevVary ? `${prevVary}, Accept-Encoding` : 'Accept-Encoding'
              );
              res.end(compressed);
            } else {
              res.end(payloadBuf);
            }
          } catch (err) {
            logEvent = 'server_error';
            logReason = 'unhandled_handler_error';
            logDetail = {
              message: err instanceof Error ? err.message : String(err),
            };
            console.error('[LedgerServer] Unhandled request error:', err);
            if (!res.headersSent) {
              res.statusCode = 500;
              res.setHeader('Content-Type', 'application/json; charset=utf-8');
              res.end(JSON.stringify({ error: 'Internal Server Error' }));
            } else if (!res.writableEnded) {
              res.end();
            }
          } finally {
            const status = res.statusCode || 0;
            const level: ServerLogEntry['level'] =
              logEvent === 'server_error' || status >= 500
                ? 'error'
                : logEvent === 'security_event' ||
                    status === 401 ||
                    status === 403 ||
                    status === 429
                  ? 'warn'
                  : 'info';
            emitLog({
              ts: new Date().toISOString(),
              level,
              event: logEvent,
              ip: clientIp,
              method,
              path: logPath,
              status,
              durationMs: Date.now() - startMs,
              ...(logRole ? { role: logRole } : {}),
              ...(logReason ? { reason: logReason } : {}),
              ...(logDetail ? { detail: logDetail } : {}),
            });
          }
        });

        srv.keepAliveTimeout = keepAliveTimeoutMs;
        srv.headersTimeout = headersTimeoutMs;
        srv.requestTimeout = requestTimeoutMs;

        srv.listen(port, host, () => {
          serverInstance = srv;
          resolve(srv);
        });

        srv.on('error', (err) => {
          reject(err);
        });
      });
    },

    close(timeoutMs = 5_000): Promise<void> {
      if (closePromise) {
        return closePromise;
      }

      closePromise = (async () => {
        if (serverInstance) {
          const srv = serverInstance;
          serverInstance = null;
          let forceTimer: NodeJS.Timeout | null = null;
          try {
            const closeDone = new Promise<void>((resolve) => {
              srv.close(() => resolve());
            });
            srv.closeIdleConnections?.();
            const timeoutDone = new Promise<void>((resolve) => {
              forceTimer = setTimeout(() => {
                srv.closeAllConnections?.();
                resolve();
              }, timeoutMs);
              forceTimer.unref?.();
            });
            await Promise.race([closeDone, timeoutDone]);
          } finally {
            if (forceTimer) {
              clearTimeout(forceTimer);
            }
          }
        }

        if (autoBackupTimer) {
          clearInterval(autoBackupTimer);
          autoBackupTimer = null;
        }

        try {
          repo.close();
        } catch {}
      })();

      return closePromise;
    },
  };
}

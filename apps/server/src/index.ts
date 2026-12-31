import { createLedgerServer } from './app.js';
import type { TrustProxyOption } from './rate-limit.js';
import { fileURLToPath } from 'node:url';
import { dirname, resolve } from 'node:path';
import fs from 'node:fs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);

const HOST = process.env.HOST ?? '0.0.0.0';
const PORT = Number(process.env.PORT ?? 3456);
const DB_PATH = process.env.DB_PATH ?? './ledger-server.db';
const NODE_ID = process.env.NODE_ID ?? 'server-master';

const API_KEY = process.env.API_KEY?.trim() || undefined;
const MCP_API_KEY = process.env.MCP_API_KEY?.trim() || undefined;
const MCP_READ_ONLY = process.env.MCP_READ_ONLY === 'true';
const ALLOW_UNAUTHENTICATED = process.env.ALLOW_UNAUTHENTICATED === 'true';
const ENABLE_TEST_ENDPOINTS = process.env.ENABLE_TEST_ENDPOINTS === 'true';
const ENABLE_ADMIN_API = process.env.ENABLE_ADMIN_API !== 'false';
const ALLOW_RESEED = process.env.ALLOW_RESEED !== 'false';
const ACCESS_LOG = process.env.ACCESS_LOG !== 'false';

function parsePositiveIntEnv(name: string): number | undefined {
  const raw = process.env[name]?.trim();
  if (!raw) return undefined;
  const num = Number(raw);
  return Number.isFinite(num) && num > 0 ? Math.floor(num) : undefined;
}

const HTTP_HEADERS_TIMEOUT_MS = parsePositiveIntEnv('HTTP_HEADERS_TIMEOUT_MS');
const HTTP_REQUEST_TIMEOUT_MS = parsePositiveIntEnv('HTTP_REQUEST_TIMEOUT_MS');
const HTTP_KEEP_ALIVE_TIMEOUT_MS = parsePositiveIntEnv('HTTP_KEEP_ALIVE_TIMEOUT_MS');

const CLIENT_DIST_DIR =
  process.env.CLIENT_DIST_DIR ?? resolve(__dirname, '../../client/dist');
const SERVE_STATIC =
  process.env.SERVE_STATIC === undefined
    ? fs.existsSync(CLIENT_DIST_DIR)
    : process.env.SERVE_STATIC !== 'false';

const rawCors = process.env.CORS_ORIGINS?.trim();
const CORS_ORIGINS: string[] | '*' =
  !rawCors || rawCors === '*'
    ? '*'
    : rawCors
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean);

const BACKUP_DIR =
  process.env.BACKUP_DIR?.trim() ||
  (DB_PATH !== ':memory:'
    ? resolve(dirname(resolve(DB_PATH)), 'backups')
    : undefined);
const MAX_SNAPSHOTS = Number(process.env.MAX_SNAPSHOTS ?? 20);
const AUTO_BACKUP_INTERVAL_MINUTES = Number(
  process.env.AUTO_BACKUP_INTERVAL_MINUTES ?? 0
);
const MAX_BODY_BYTES = process.env.MAX_BODY_BYTES
  ? Number(process.env.MAX_BODY_BYTES)
  : undefined;
const MAX_RESEED_BODY_BYTES = process.env.MAX_RESEED_BODY_BYTES
  ? Number(process.env.MAX_RESEED_BODY_BYTES)
  : undefined;

const RATE_LIMIT_ENABLED = process.env.RATE_LIMIT_ENABLED !== 'false';
const rawTrustProxy = process.env.TRUST_PROXY?.trim().toLowerCase();
const TRUST_PROXY: TrustProxyOption =
  rawTrustProxy === 'cloudflare'
    ? 'cloudflare'
    : rawTrustProxy === 'true'
      ? true
      : rawTrustProxy && /^\d+$/.test(rawTrustProxy) && Number(rawTrustProxy) > 0
        ? Number(rawTrustProxy)
        : false;
const RATE_LIMIT_API_WINDOW_MS = process.env.RATE_LIMIT_API_WINDOW_MS
  ? Number(process.env.RATE_LIMIT_API_WINDOW_MS)
  : undefined;
const RATE_LIMIT_API_MAX = process.env.RATE_LIMIT_API_MAX
  ? Number(process.env.RATE_LIMIT_API_MAX)
  : undefined;
const RATE_LIMIT_HEAVY_WINDOW_MS = process.env.RATE_LIMIT_HEAVY_WINDOW_MS
  ? Number(process.env.RATE_LIMIT_HEAVY_WINDOW_MS)
  : undefined;
const RATE_LIMIT_HEAVY_MAX = process.env.RATE_LIMIT_HEAVY_MAX
  ? Number(process.env.RATE_LIMIT_HEAVY_MAX)
  : undefined;
const RATE_LIMIT_AUTH_WINDOW_MS = process.env.RATE_LIMIT_AUTH_WINDOW_MS
  ? Number(process.env.RATE_LIMIT_AUTH_WINDOW_MS)
  : undefined;
const RATE_LIMIT_AUTH_MAX_FAILURES = process.env.RATE_LIMIT_AUTH_MAX_FAILURES
  ? Number(process.env.RATE_LIMIT_AUTH_MAX_FAILURES)
  : undefined;
const RATE_LIMIT_AUTH_BLOCK_MS = process.env.RATE_LIMIT_AUTH_BLOCK_MS
  ? Number(process.env.RATE_LIMIT_AUTH_BLOCK_MS)
  : undefined;

// Fail-closed startup guard: refuse to boot unauthenticated unless explicitly opted in.
if (!API_KEY && !MCP_API_KEY && !ALLOW_UNAUTHENTICATED) {
  console.error(
    '[LedgerServer] Refusing to start without authentication configured.'
  );
  console.error(
    '[LedgerServer] Set API_KEY (and optionally MCP_API_KEY) in your environment or .env file.'
  );
  console.error(
    '[LedgerServer] Generate a key with: openssl rand -hex 32'
  );
  console.error(
    '[LedgerServer] For local dev only, set ALLOW_UNAUTHENTICATED=true to bypass.'
  );
  process.exit(1);
}

const server = createLedgerServer({
  dbPath: DB_PATH,
  nodeId: NODE_ID,
  clientDistDir: CLIENT_DIST_DIR,
  serveStatic: SERVE_STATIC,
  apiKey: API_KEY,
  mcpApiKey: MCP_API_KEY,
  requireAuth: !ALLOW_UNAUTHENTICATED,
  mcpReadOnly: MCP_READ_ONLY,
  enableTestEndpoints: ENABLE_TEST_ENDPOINTS,
  enableAdminApi: ENABLE_ADMIN_API,
  allowReseed: ALLOW_RESEED,
  enableAccessLog: ACCESS_LOG,
  headersTimeoutMs: HTTP_HEADERS_TIMEOUT_MS,
  requestTimeoutMs: HTTP_REQUEST_TIMEOUT_MS,
  keepAliveTimeoutMs: HTTP_KEEP_ALIVE_TIMEOUT_MS,
  corsOrigins: CORS_ORIGINS,
  backupDir: BACKUP_DIR,
  maxSnapshots: MAX_SNAPSHOTS,
  autoBackupIntervalMinutes: AUTO_BACKUP_INTERVAL_MINUTES,
  maxBodyBytes: MAX_BODY_BYTES,
  maxReseedBodyBytes: MAX_RESEED_BODY_BYTES,
  rateLimit: {
    enabled: RATE_LIMIT_ENABLED,
    trustProxy: TRUST_PROXY,
    apiWindowMs: RATE_LIMIT_API_WINDOW_MS,
    apiMaxRequests: RATE_LIMIT_API_MAX,
    heavyWindowMs: RATE_LIMIT_HEAVY_WINDOW_MS,
    heavyMaxRequests: RATE_LIMIT_HEAVY_MAX,
    authFailureWindowMs: RATE_LIMIT_AUTH_WINDOW_MS,
    authMaxFailures: RATE_LIMIT_AUTH_MAX_FAILURES,
    authBlockDurationMs: RATE_LIMIT_AUTH_BLOCK_MS,
  },
});

server
  .listen(PORT, HOST)
  .then(() => {
    console.log(`[LedgerServer] Running at http://${HOST}:${PORT}`);
    console.log(`[LedgerServer] DB path: ${DB_PATH}`);
    console.log(`[LedgerServer] Server Epoch ID: ${server.serverEpochId}`);
    console.log(
      `[LedgerServer] Auth: ${ALLOW_UNAUTHENTICATED ? 'DISABLED (dev)' : `enabled (apiKey=${Boolean(API_KEY)}, mcpApiKey=${Boolean(MCP_API_KEY)})`}`
    );
    console.log(
      `[LedgerServer] Rate limit: ${RATE_LIMIT_ENABLED ? `enabled (trustProxy=${TRUST_PROXY}, api=${RATE_LIMIT_API_MAX ?? 90}/${(RATE_LIMIT_API_WINDOW_MS ?? 60000) / 1000}s, heavy=${RATE_LIMIT_HEAVY_MAX ?? 5}/${(RATE_LIMIT_HEAVY_WINDOW_MS ?? 60000) / 1000}s)` : 'DISABLED'}`
    );
    console.log(
      `[LedgerServer] MCP endpoint: POST /mcp (${MCP_READ_ONLY ? 'read-only' : 'read-write'})`
    );
    console.log(
      `[LedgerServer] Routes: adminApi=${ENABLE_ADMIN_API}, allowReseed=${ALLOW_RESEED}, accessLog=${ACCESS_LOG}`
    );
    if (BACKUP_DIR) {
      console.log(`[LedgerServer] Snapshot backups: ${BACKUP_DIR}`);
    }
    if (ENABLE_TEST_ENDPOINTS) {
      console.warn('[LedgerServer] WARNING: ENABLE_TEST_ENDPOINTS=true is active!');
    }
  })
  .catch((err) => {
    console.error('[LedgerServer] Failed to start:', err);
    process.exit(1);
  });

let isShuttingDown = false;

async function shutdown(signal: string, exitCode = 0): Promise<void> {
  if (isShuttingDown) {
    return;
  }
  isShuttingDown = true;
  console.log(`[LedgerServer] Shutting down (${signal})...`);

  const forceExitTimer = setTimeout(() => {
    console.error('[LedgerServer] Shutdown timed out; forcing exit.');
    process.exit(exitCode || 1);
  }, 8_000);
  forceExitTimer.unref?.();

  try {
    await server.close();
  } catch (err) {
    console.error('[LedgerServer] Error during shutdown:', err);
  } finally {
    clearTimeout(forceExitTimer);
    process.exit(exitCode);
  }
}

process.on('SIGINT', () => {
  void shutdown('SIGINT', 0);
});

process.on('SIGTERM', () => {
  void shutdown('SIGTERM', 0);
});

process.on('unhandledRejection', (reason) => {
  console.error(
    JSON.stringify({
      ts: new Date().toISOString(),
      level: 'error',
      event: 'unhandled_rejection',
      message: reason instanceof Error ? reason.message : String(reason),
    })
  );
});

process.on('uncaughtException', (err) => {
  console.error(
    JSON.stringify({
      ts: new Date().toISOString(),
      level: 'error',
      event: 'uncaught_exception',
      message: err instanceof Error ? err.message : String(err),
    })
  );
  void shutdown('uncaughtException', 1);
});

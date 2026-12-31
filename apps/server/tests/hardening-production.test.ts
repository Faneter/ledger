import { describe, it, expect, afterEach, vi } from 'vitest';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import net from 'node:net';
import zlib from 'node:zlib';
import type { AddressInfo } from 'node:net';
import {
  createLedgerServer,
  type LedgerServerInstance,
  type ServerLogEntry,
} from '../src/app.js';
import { resolveClientIp } from '../src/rate-limit.js';
import { SnapshotManager } from '../src/snapshots.js';
import { LedgerRepository } from '@ledger/db';

const ADMIN_KEY = 'super-secret-admin-key-for-hardening-test-999';
const MCP_KEY = 'super-secret-mcp-key-for-hardening-test-888';

function httpRequest(
  port: number,
  reqPath: string,
  options: {
    method?: string;
    headers?: Record<string, string>;
    body?: string;
  } = {}
): Promise<{
  statusCode: number;
  headers: http.IncomingHttpHeaders;
  body: Buffer;
}> {
  return new Promise((resolve, reject) => {
    const req = http.request(
      {
        hostname: '127.0.0.1',
        port,
        path: reqPath,
        method: options.method ?? 'GET',
        headers: options.headers ?? {},
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on('data', (c) =>
          chunks.push(typeof c === 'string' ? Buffer.from(c) : c)
        );
        res.on('end', () => {
          resolve({
            statusCode: res.statusCode ?? 0,
            headers: res.headers,
            body: Buffer.concat(chunks),
          });
        });
      }
    );
    req.on('error', reject);
    if (options.body !== undefined) {
      req.write(options.body);
    }
    req.end();
  });
}

function sendRawTcp(port: number, payload: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const socket = net.createConnection({ host: '127.0.0.1', port });
    const chunks: Buffer[] = [];
    socket.on('connect', () => {
      socket.write(payload);
    });
    socket.on('data', (chunk) => {
      chunks.push(chunk);
    });
    socket.on('end', () => {
      resolve(Buffer.concat(chunks).toString('utf-8'));
    });
    socket.on('close', () => {
      resolve(Buffer.concat(chunks).toString('utf-8'));
    });
    socket.on('error', reject);
    socket.setTimeout(2_000, () => {
      socket.destroy();
      resolve(Buffer.concat(chunks).toString('utf-8'));
    });
  });
}

describe('Production Stability & Security Hardening', () => {
  const servers: LedgerServerInstance[] = [];
  const tempDirs: string[] = [];

  async function startTestServer(
    opts: Parameters<typeof createLedgerServer>[0] = {}
  ): Promise<{
    server: LedgerServerInstance;
    httpServer: http.Server;
    port: number;
  }> {
    const server = createLedgerServer({
      dbPath: ':memory:',
      nodeId: 'hardening-test-server',
      currentYearMonth: '2026-11',
      currentDate: '2026-11-12',
      ...opts,
    });
    servers.push(server);
    const httpServer = await server.listen(0, '127.0.0.1');
    const addr = httpServer.address() as AddressInfo;
    return { server, httpServer, port: addr.port };
  }

  afterEach(async () => {
    vi.restoreAllMocks();
    while (servers.length > 0) {
      const s = servers.pop();
      if (s) {
        await s.close();
      }
    }
    while (tempDirs.length > 0) {
      const d = tempDirs.pop();
      if (d && fs.existsSync(d)) {
        fs.rmSync(d, { recursive: true, force: true });
      }
    }
  });

  // --------------------------------------------------------------------------
  // 1. P0 Crash Resilience & Input Validation
  // --------------------------------------------------------------------------
  describe('1. Crash Resilience & Strict Input Validation', () => {
    it('handles malformed Host header, aborted mid-body uploads, and invalid URI encoding without crashing', async () => {
      const { port } = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
      });

      // Malformed Host header -> 400 (not process crash)
      const rawResp = await sendRawTcp(
        port,
        'GET /api/health HTTP/1.1\r\nHost: bad host:99999\r\nConnection: close\r\n\r\n'
      );
      expect(rawResp).toMatch(/^HTTP\/1\.1 400 /);

      // Aborted mid-body upload with valid auth
      await new Promise<void>((resolve) => {
        const socket = net.createConnection({ host: '127.0.0.1', port });
        socket.on('connect', () => {
          socket.write(
            `POST /api/sync/exchange HTTP/1.1\r\n` +
              `Host: 127.0.0.1:${port}\r\n` +
              `X-API-Key: ${ADMIN_KEY}\r\n` +
              `Content-Type: application/json\r\n` +
              `Content-Length: 10000\r\n` +
              `\r\n` +
              `{"partial":`
          );
          setTimeout(() => {
            socket.destroy();
            resolve();
          }, 30);
        });
        socket.on('error', () => resolve());
      });

      // Server must remain alive and responsive
      const health = await httpRequest(port, '/api/health');
      expect(health.statusCode).toBe(200);

      // Invalid percent-encoding on route parameters -> 400
      const badConflict = await httpRequest(
        port,
        '/api/conflicts/%E0%A4%A/resolve',
        {
          method: 'POST',
          headers: {
            'X-API-Key': ADMIN_KEY,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ resolution: 'KEEP_WINNER' }),
        }
      );
      expect(badConflict.statusCode).toBe(400);

      const badTx = await httpRequest(port, '/api/transactions/%ZZ', {
        method: 'DELETE',
        headers: { 'X-API-Key': ADMIN_KEY },
      });
      expect(badTx.statusCode).toBe(400);

      const badRuleId = await httpRequest(port, '/api/recurring-rules/abc', {
        method: 'DELETE',
        headers: { 'X-API-Key': ADMIN_KEY },
      });
      expect(badRuleId.statusCode).toBe(400);
    });

    it('validates yearMonth, currentDate, and transactions limit query params strictly', async () => {
      const { port } = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
      });
      const authHeaders = { 'X-API-Key': ADMIN_KEY };

      expect(
        (await httpRequest(port, '/api/state?yearMonth=bad', { headers: authHeaders }))
          .statusCode
      ).toBe(400);
      expect(
        (await httpRequest(port, '/api/state?yearMonth=2026-13', { headers: authHeaders }))
          .statusCode
      ).toBe(400);
      expect(
        (
          await httpRequest(port, '/api/state?currentDate=2026-02-31', {
            headers: authHeaders,
          })
        ).statusCode
      ).toBe(400);
      expect(
        (
          await httpRequest(port, '/api/transactions?limit=-1', {
            headers: authHeaders,
          })
        ).statusCode
      ).toBe(400);
      expect(
        (
          await httpRequest(port, '/api/transactions?limit=0', {
            headers: authHeaders,
          })
        ).statusCode
      ).toBe(400);
      expect(
        (
          await httpRequest(port, '/api/transactions?limit=abc', {
            headers: authHeaders,
          })
        ).statusCode
      ).toBe(400);

      // Valid large limit is accepted and clamped cleanly
      const ok = await httpRequest(port, '/api/transactions?limit=5000', {
        headers: authHeaders,
      });
      expect(ok.statusCode).toBe(200);
      expect(Array.isArray(JSON.parse(ok.body.toString('utf-8')))).toBe(true);
    });
  });

  // --------------------------------------------------------------------------
  // 2. Graceful Shutdown (Order + Keep-Alive + Idempotency)
  // --------------------------------------------------------------------------
  describe('2. Graceful Shutdown', () => {
    it('closes idle keep-alive sockets promptly and supports idempotent close()', async () => {
      const { server, port } = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
      });

      const agent = new http.Agent({ keepAlive: true, maxSockets: 2 });
      const res = await new Promise<number>((resolve, reject) => {
        const req = http.request(
          {
            hostname: '127.0.0.1',
            port,
            path: '/api/health',
            agent,
          },
          (r) => {
            r.resume();
            r.on('end', () => resolve(r.statusCode ?? 0));
          }
        );
        req.on('error', reject);
        req.end();
      });
      expect(res).toBe(200);

      const started = Date.now();
      // Calling close() twice concurrently must resolve cleanly without error
      await Promise.all([server.close(1_000), server.close(1_000)]);
      expect(Date.now() - started).toBeLessThan(1_500);
      agent.destroy();
    });
  });

  // --------------------------------------------------------------------------
  // 3. Auth/Rate-Limit Before Body Read & Content-Length Pre-Check
  // --------------------------------------------------------------------------
  describe('3. Auth-First & Content-Length Pre-Check', () => {
    it('rejects unauthenticated and auth-blocked oversized requests before body parsing, and rejects authenticated oversized Content-Length with 413', async () => {
      const { port } = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
        maxBodyBytes: 128,
        maxReseedBodyBytes: 256,
        rateLimit: {
          enabled: true,
          trustProxy: false,
          apiMaxRequests: 100,
          authMaxFailures: 2,
          authBlockDurationMs: 60_000,
        },
      });

      // Unauthenticated oversized POST /api/sync/reseed -> 401 (NOT 413)
      const unauth = await sendRawTcp(
        port,
        `POST /api/sync/reseed HTTP/1.1\r\n` +
          `Host: 127.0.0.1:${port}\r\n` +
          `Content-Type: application/json\r\n` +
          `Content-Length: 50000000\r\n` +
          `\r\n`
      );
      expect(unauth).toMatch(/^HTTP\/1\.1 401 /);
      expect(unauth.toLowerCase()).toContain('connection: close');

      // Second bad auth hits lockout threshold
      const bad2 = await sendRawTcp(
        port,
        `POST /api/sync/reseed HTTP/1.1\r\n` +
          `Host: 127.0.0.1:${port}\r\n` +
          `X-API-Key: wrong\r\n` +
          `Content-Type: application/json\r\n` +
          `Content-Length: 50000000\r\n` +
          `\r\n`
      );
      expect(bad2).toMatch(/^HTTP\/1\.1 401 /);
      expect(bad2.toLowerCase()).toContain('connection: close');

      // Auth-blocked IP with oversized body -> 429 (NOT 413)
      const blocked = await sendRawTcp(
        port,
        `POST /api/sync/reseed HTTP/1.1\r\n` +
          `Host: 127.0.0.1:${port}\r\n` +
          `X-API-Key: ${ADMIN_KEY}\r\n` +
          `Content-Type: application/json\r\n` +
          `Content-Length: 50000000\r\n` +
          `\r\n`
      );
      expect(blocked).toMatch(/^HTTP\/1\.1 429 /);
      expect(blocked.toLowerCase()).toContain('connection: close');

      // Fresh server: authenticated request with oversized Content-Length -> 413 immediately
      const fresh = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
        maxBodyBytes: 128,
        maxReseedBodyBytes: 256,
      });
      const raw413 = await sendRawTcp(
        fresh.port,
        `POST /api/sync/exchange HTTP/1.1\r\n` +
          `Host: 127.0.0.1:${fresh.port}\r\n` +
          `X-API-Key: ${ADMIN_KEY}\r\n` +
          `Content-Type: application/json\r\n` +
          `Content-Length: 999999\r\n` +
          `\r\n`
      );
      expect(raw413).toMatch(/^HTTP\/1\.1 413 /);
      expect(raw413.toLowerCase()).toContain('connection: close');
    });
  });

  // --------------------------------------------------------------------------
  // 4. TRUST_PROXY=cloudflare (CF-Connecting-IP)
  // --------------------------------------------------------------------------
  describe('4. Cloudflare Real IP Resolution', () => {
    it('prefers CF-Connecting-IP with clean fallbacks and isolates auth lockouts per CF client IP', async () => {
      expect(
        resolveClientIp(
          '127.0.0.1',
          {
            'cf-connecting-ip': '198.51.100.77',
            'x-forwarded-for': '203.0.113.1, 10.0.0.1',
          },
          'cloudflare'
        )
      ).toBe('198.51.100.77');

      expect(
        resolveClientIp(
          '127.0.0.1',
          { 'x-forwarded-for': '203.0.113.1, 198.51.100.88' },
          'cloudflare'
        )
      ).toBe('198.51.100.88');

      expect(
        resolveClientIp('127.0.0.1', { 'x-real-ip': '192.0.2.5' }, 'cloudflare')
      ).toBe('192.0.2.5');

      expect(resolveClientIp('::ffff:127.0.0.1', {}, 'cloudflare')).toBe(
        '127.0.0.1'
      );

      const { port } = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
        rateLimit: {
          enabled: true,
          trustProxy: 'cloudflare',
          apiMaxRequests: 100,
          authMaxFailures: 2,
          authBlockDurationMs: 60_000,
        },
      });

      // Offender triggers lockout from 198.51.100.10 while spoofing XFF
      for (let i = 0; i < 2; i++) {
        const res = await httpRequest(port, '/api/sync/status', {
          headers: {
            'X-API-Key': 'wrong',
            'CF-Connecting-IP': '198.51.100.10',
            'X-Forwarded-For': `203.0.113.${i + 1}`,
          },
        });
        expect(res.statusCode).toBe(401);
      }

      // Offender is locked out
      expect(
        (
          await httpRequest(port, '/api/sync/status', {
            headers: {
              'X-API-Key': ADMIN_KEY,
              'CF-Connecting-IP': '198.51.100.10',
            },
          })
        ).statusCode
      ).toBe(429);

      // Legitimate CF user is unaffected
      expect(
        (
          await httpRequest(port, '/api/sync/status', {
            headers: {
              'X-API-Key': ADMIN_KEY,
              'CF-Connecting-IP': '198.51.100.20',
            },
          })
        ).statusCode
      ).toBe(200);
    });
  });

  // --------------------------------------------------------------------------
  // 5. ENABLE_ADMIN_API & ALLOW_RESEED Switches
  // --------------------------------------------------------------------------
  describe('5. Route Surface Switches (ENABLE_ADMIN_API & ALLOW_RESEED)', () => {
    it('keeps only core client routes and /mcp when enableAdminApi=false', async () => {
      const { port } = await startTestServer({
        apiKey: ADMIN_KEY,
        mcpApiKey: MCP_KEY,
        requireAuth: true,
        enableAdminApi: false,
      });
      const admin = {
        'X-API-Key': ADMIN_KEY,
        'Content-Type': 'application/json',
      };

      // Allowed core endpoints
      expect((await httpRequest(port, '/api/health')).statusCode).toBe(200);
      expect(
        (await httpRequest(port, '/api/sync/status', { headers: admin }))
          .statusCode
      ).toBe(200);
      expect(
        (
          await httpRequest(port, '/api/sync/exchange', {
            method: 'POST',
            headers: admin,
            body: JSON.stringify({ ops: [] }),
          })
        ).statusCode
      ).toBe(200);
      expect(
        (await httpRequest(port, '/api/conflicts', { headers: admin }))
          .statusCode
      ).toBe(200);
      expect(
        (
          await httpRequest(port, '/api/conflicts/nonexistent/resolve', {
            method: 'POST',
            headers: admin,
            body: JSON.stringify({ resolution: 'KEEP_WINNER' }),
          })
        ).statusCode
      ).toBe(404); // Reaches handler (not blocked by admin gate)
      const mcpRes = await httpRequest(port, '/mcp', {
        method: 'POST',
        headers: {
          'X-API-Key': MCP_KEY,
          'Content-Type': 'application/json',
          Accept: 'application/json, text/event-stream',
        },
        body: JSON.stringify({
          jsonrpc: '2.0',
          id: 1,
          method: 'tools/list',
          params: {},
        }),
      });
      expect(mcpRes.statusCode).toBe(200);

      // Hidden admin endpoints -> 404
      expect(
        (await httpRequest(port, '/api/state', { headers: admin })).statusCode
      ).toBe(404);
      expect(
        (await httpRequest(port, '/api/transactions', { headers: admin }))
          .statusCode
      ).toBe(404);
      expect(
        (await httpRequest(port, '/api/backup/export', { headers: admin }))
          .statusCode
      ).toBe(404);
      expect(
        (await httpRequest(port, '/api/snapshots', { headers: admin }))
          .statusCode
      ).toBe(404);
      expect(
        (
          await httpRequest(port, '/api/budget-pools', {
            method: 'POST',
            headers: admin,
            body: JSON.stringify({ name: 'test' }),
          })
        ).statusCode
      ).toBe(404);
    });

    it('blocks POST /api/sync/reseed with 403 when allowReseed=false (401 when unauthenticated)', async () => {
      const { port } = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
        allowReseed: false,
      });

      const unauth = await httpRequest(port, '/api/sync/reseed', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ bundle: { oplogs: [] } }),
      });
      expect(unauth.statusCode).toBe(401);

      const authed = await httpRequest(port, '/api/sync/reseed', {
        method: 'POST',
        headers: {
          'X-API-Key': ADMIN_KEY,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ bundle: { oplogs: [] } }),
      });
      expect(authed.statusCode).toBe(403);

      // Normal sync still works
      const sync = await httpRequest(port, '/api/sync/exchange', {
        method: 'POST',
        headers: {
          'X-API-Key': ADMIN_KEY,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ ops: [] }),
      });
      expect(sync.statusCode).toBe(200);
    });
  });

  // --------------------------------------------------------------------------
  // 6. Timeouts, Security Headers, Async Gzip, Snapshot Cache & Audit Logs
  // --------------------------------------------------------------------------
  describe('6. Timeouts, Security Headers, Snapshot Cache & Logging', () => {
    it('configures HTTP timeouts, applies security headers across statuses, supports async gzip, and emits key-safe structured logs', async () => {
      const backupDir = fs.mkdtempSync(
        path.join(os.tmpdir(), 'ledger-hardening-bak-')
      );
      tempDirs.push(backupDir);
      const logs: ServerLogEntry[] = [];

      const { httpServer, port } = await startTestServer({
        apiKey: ADMIN_KEY,
        mcpApiKey: MCP_KEY,
        requireAuth: true,
        backupDir,
        headersTimeoutMs: 21_000,
        requestTimeoutMs: 61_000,
        keepAliveTimeoutMs: 16_000,
        logger: (entry) => logs.push(entry),
        rateLimit: {
          enabled: true,
          trustProxy: 'cloudflare',
          apiMaxRequests: 100,
          authMaxFailures: 2,
          authBlockDurationMs: 60_000,
        },
      });

      expect(httpServer.headersTimeout).toBe(21_000);
      expect(httpServer.requestTimeout).toBe(61_000);
      expect(httpServer.keepAliveTimeout).toBe(16_000);

      // 200 /api/state with async gzip & security headers
      const stateRes = await httpRequest(port, '/api/state', {
        headers: { 'X-API-Key': ADMIN_KEY, 'Accept-Encoding': 'gzip' },
      });
      expect(stateRes.statusCode).toBe(200);
      expect(stateRes.headers['cache-control']).toBe('private, no-store');
      expect(stateRes.headers['x-content-type-options']).toBe('nosniff');
      expect(stateRes.headers['x-frame-options']).toBe('DENY');
      expect(stateRes.headers['referrer-policy']).toBe('no-referrer');
      expect(stateRes.headers['content-encoding']).toBe('gzip');
      const parsedState = JSON.parse(
        zlib.gunzipSync(stateRes.body).toString('utf-8')
      );
      expect(parsedState.nodeId).toBe('hardening-test-server');

      // 401 & 403 also carry security headers
      const unauth = await httpRequest(port, '/api/state', {
        headers: { 'CF-Connecting-IP': '198.51.100.55' },
      });
      expect(unauth.statusCode).toBe(401);
      expect(unauth.headers['cache-control']).toBe('private, no-store');

      const forb = await httpRequest(port, '/api/state', {
        headers: { 'X-API-Key': MCP_KEY },
      });
      expect(forb.statusCode).toBe(403);
      expect(forb.headers['cache-control']).toBe('private, no-store');

      // /mcp 200 carries security headers
      const mcp = await httpRequest(port, '/mcp', {
        method: 'POST',
        headers: {
          'X-API-Key': MCP_KEY,
          'Content-Type': 'application/json',
          Accept: 'application/json, text/event-stream',
        },
        body: JSON.stringify({
          jsonrpc: '2.0',
          id: 1,
          method: 'tools/list',
          params: {},
        }),
      });
      expect(mcp.statusCode).toBe(200);
      expect(mcp.headers['cache-control']).toBe('private, no-store');

      // Trigger audit_event for reseed and snapshot restore
      const reseedRes = await httpRequest(port, '/api/sync/reseed', {
        method: 'POST',
        headers: {
          'X-API-Key': ADMIN_KEY,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ bundle: { oplogs: [], transactions: [] } }),
      });
      expect(reseedRes.statusCode).toBe(200);

      const snapCreate = await httpRequest(port, '/api/snapshots', {
        method: 'POST',
        headers: {
          'X-API-Key': ADMIN_KEY,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ reason: 'audit-check' }),
      });
      const snapId = JSON.parse(snapCreate.body.toString('utf-8')).snapshot.id;
      const snapRestore = await httpRequest(
        port,
        `/api/snapshots/${snapId}/restore`,
        {
          method: 'POST',
          headers: { 'X-API-Key': ADMIN_KEY },
        }
      );
      expect(snapRestore.statusCode).toBe(200);

      // Verify structured logs cover request, security, and audit events without leaking keys
      expect(logs.some((l) => l.event === 'http_request' && l.status === 200)).toBe(true);
      expect(logs.some((l) => l.event === 'security_event' && l.status === 401)).toBe(true);
      expect(logs.some((l) => l.event === 'security_event' && l.status === 403)).toBe(true);
      expect(logs.some((l) => l.event === 'audit_event' && l.reason === 'reseed')).toBe(true);
      expect(
        logs.some((l) => l.event === 'audit_event' && l.reason === 'snapshot_restore')
      ).toBe(true);

      const serializedLogs = JSON.stringify(logs);
      expect(serializedLogs).not.toContain(ADMIN_KEY);
      expect(serializedLogs).not.toContain(MCP_KEY);
    });

    it('caches snapshot summaries in memory and snapshots-index.json without re-parsing snapshot payloads', () => {
      const backupDir = fs.mkdtempSync(
        path.join(os.tmpdir(), 'ledger-snap-cache-')
      );
      tempDirs.push(backupDir);

      const repo = new LedgerRepository(':memory:', 'snap-node');
      repo.recordFromDsl('食堂 25 #饮食', '2026-11-05');

      const mgr1 = new SnapshotManager(backupDir, 2);
      const s1 = mgr1.createSnapshot(repo, 'first');
      const s2 = mgr1.createSnapshot(repo, 'second');

      // Warm listSnapshots() must NOT read any snapshot_*.json files
      const readSpy1 = vi.spyOn(fs, 'readFileSync');
      const list1 = mgr1.listSnapshots();
      expect(list1.map((x) => x.id)).toContain(s1.id);
      expect(list1.map((x) => x.id)).toContain(s2.id);
      const snapshotReads1 = readSpy1.mock.calls.filter((args) =>
        String(args[0]).includes('snapshot_')
      );
      expect(snapshotReads1).toHaveLength(0);
      readSpy1.mockRestore();

      // Fresh manager instance loads snapshots-index.json and avoids re-reading snapshot_*.json
      const mgr2 = new SnapshotManager(backupDir, 2);
      const readSpy2 = vi.spyOn(fs, 'readFileSync');
      const list2 = mgr2.listSnapshots();
      expect(list2).toHaveLength(2);
      const snapshotReads2 = readSpy2.mock.calls.filter((args) =>
        String(args[0]).includes('snapshot_')
      );
      expect(snapshotReads2).toHaveLength(0);
      readSpy2.mockRestore();

      // Index file must not be treated as a snapshot bundle
      expect(mgr2.getSnapshotBundle('snapshots-index.json')).toBeNull();

      // Pruning removes stale entry from disk and index
      mgr2.createSnapshot(repo, 'third');
      const afterPrune = mgr2.listSnapshots();
      expect(afterPrune).toHaveLength(2);
      const indexJson = JSON.parse(
        fs.readFileSync(path.join(backupDir, 'snapshots-index.json'), 'utf-8')
      );
      expect(Object.keys(indexJson.entries)).toHaveLength(2);

      // Legacy unindexed snapshot is lazily parsed once and persisted to index
      fs.unlinkSync(path.join(backupDir, 'snapshots-index.json'));
      const mgr3 = new SnapshotManager(backupDir, 2);
      const readSpy3 = vi.spyOn(fs, 'readFileSync');
      expect(mgr3.listSnapshots()).toHaveLength(2);
      expect(
        readSpy3.mock.calls.filter((args) =>
          String(args[0]).includes('snapshot_')
        )
      ).toHaveLength(2);
      readSpy3.mockClear();
      expect(mgr3.listSnapshots()).toHaveLength(2);
      expect(
        readSpy3.mock.calls.filter((args) =>
          String(args[0]).includes('snapshot_')
        )
      ).toHaveLength(0);

      repo.close();
    });
  });
});

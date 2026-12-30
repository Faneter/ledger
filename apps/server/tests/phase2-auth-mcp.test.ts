import { describe, it, expect, afterEach } from 'vitest';
import { createLedgerServer, type LedgerServerInstance } from '../src/app.js';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import zlib from 'node:zlib';
import type { AddressInfo } from 'node:net';

const ADMIN_KEY = 'admin-secret-key-for-testing-12345';
const MCP_KEY = 'mcp-scoped-key-for-testing-67890';

function httpRequest(
  baseUrl: string,
  reqPath: string,
  options: {
    method?: string;
    headers?: Record<string, string>;
    body?: string;
  } = {}
): Promise<{ statusCode: number; headers: http.IncomingHttpHeaders; body: Buffer }> {
  return new Promise((resolve, reject) => {
    const url = new URL(baseUrl);
    const req = http.request(
      {
        hostname: url.hostname,
        port: url.port,
        path: reqPath,
        method: options.method ?? 'GET',
        headers: options.headers ?? {},
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on('data', (c) => chunks.push(typeof c === 'string' ? Buffer.from(c) : c));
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

async function mcpPost(
  baseUrl: string,
  apiKey: string,
  payload: Record<string, unknown>,
  useBearer = false
): Promise<{ statusCode: number; json: any }> {
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    Accept: 'application/json, text/event-stream',
  };
  if (apiKey) {
    if (useBearer) {
      headers.Authorization = `Bearer ${apiKey}`;
    } else {
      headers['X-API-Key'] = apiKey;
    }
  }
  const res = await httpRequest(baseUrl, '/mcp', {
    method: 'POST',
    headers,
    body: JSON.stringify(payload),
  });
  return {
    statusCode: res.statusCode,
    json: JSON.parse(res.body.toString('utf-8')),
  };
}

describe('Phase 2: Auth (X-API-Key / Bearer), Hardening, Snapshots & Remote MCP Server', () => {
  const servers: LedgerServerInstance[] = [];
  const tempDirs: string[] = [];

  async function startTestServer(
    opts: Parameters<typeof createLedgerServer>[0] = {}
  ): Promise<{ server: LedgerServerInstance; baseUrl: string }> {
    const server = createLedgerServer({
      dbPath: ':memory:',
      nodeId: 'phase2-test-server',
      currentYearMonth: '2026-11',
      currentDate: '2026-11-12',
      ...opts,
    });
    servers.push(server);
    const httpServer = await server.listen(0, '127.0.0.1');
    const addr = httpServer.address() as AddressInfo;
    return { server, baseUrl: `http://127.0.0.1:${addr.port}` };
  }

  afterEach(async () => {
    while (servers.length > 0) {
      const s = servers.pop()!;
      await s.close();
    }
    while (tempDirs.length > 0) {
      const dir = tempDirs.pop()!;
      try {
        fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 });
      } catch {
        // ignore Windows temp cleanup flake
      }
    }
  });

  // --------------------------------------------------------------------------
  // 1. Auth & Dual-Key Role Scoping
  // --------------------------------------------------------------------------
  describe('1. Authentication & Dual-Key Role Scoping', () => {
    it('enforces X-API-Key / Bearer auth and scopes MCP_API_KEY strictly to /mcp', async () => {
      const { baseUrl } = await startTestServer({
        apiKey: ADMIN_KEY,
        mcpApiKey: MCP_KEY,
        requireAuth: true,
      });

      // Anonymous /api/health returns minimal liveness payload only
      const anonHealth = await httpRequest(baseUrl, '/api/health');
      expect(anonHealth.statusCode).toBe(200);
      expect(JSON.parse(anonHealth.body.toString('utf-8'))).toEqual({ status: 'ok' });

      // Anonymous protected routes -> 401
      expect((await httpRequest(baseUrl, '/api/state')).statusCode).toBe(401);
      expect(
        (
          await httpRequest(baseUrl, '/api/sync/exchange', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ ops: [] }),
          })
        ).statusCode
      ).toBe(401);
      expect(
        (
          await mcpPost(baseUrl, '', {
            jsonrpc: '2.0',
            id: 1,
            method: 'initialize',
            params: {
              protocolVersion: '2025-03-26',
              capabilities: {},
              clientInfo: { name: 'test', version: '1.0.0' },
            },
          })
        ).statusCode
      ).toBe(401);

      // Invalid key -> 401
      expect(
        (
          await httpRequest(baseUrl, '/api/state', {
            headers: { 'X-API-Key': 'wrong-key' },
          })
        ).statusCode
      ).toBe(401);

      // Query param api_key is NOT accepted -> 401
      expect(
        (await httpRequest(baseUrl, `/api/state?api_key=${ADMIN_KEY}`)).statusCode
      ).toBe(401);

      // Admin via X-API-Key -> full telemetry on /api/health + 200 on /api/state
      const adminHealth = await httpRequest(baseUrl, '/api/health', {
        headers: { 'X-API-Key': ADMIN_KEY },
      });
      expect(adminHealth.statusCode).toBe(200);
      const adminHealthBody = JSON.parse(adminHealth.body.toString('utf-8'));
      expect(adminHealthBody.nodeId).toBe('phase2-test-server');
      expect(typeof adminHealthBody.serverEpochId).toBe('string');
      expect(
        (
          await httpRequest(baseUrl, '/api/state', {
            headers: { 'X-API-Key': ADMIN_KEY },
          })
        ).statusCode
      ).toBe(200);

      // Admin via Authorization: Bearer -> 200
      expect(
        (
          await httpRequest(baseUrl, '/api/state', {
            headers: { Authorization: `Bearer ${ADMIN_KEY}` },
          })
        ).statusCode
      ).toBe(200);

      // MCP key -> 403 on /api/state, /api/sync/reseed, /api/snapshots
      expect(
        (
          await httpRequest(baseUrl, '/api/state', {
            headers: { 'X-API-Key': MCP_KEY },
          })
        ).statusCode
      ).toBe(403);
      expect(
        (
          await httpRequest(baseUrl, '/api/sync/reseed', {
            method: 'POST',
            headers: { 'X-API-Key': MCP_KEY, 'Content-Type': 'application/json' },
            body: JSON.stringify({ bundle: { oplogs: [] } }),
          })
        ).statusCode
      ).toBe(403);
      expect(
        (
          await httpRequest(baseUrl, '/api/snapshots', {
            headers: { Authorization: `Bearer ${MCP_KEY}` },
          })
        ).statusCode
      ).toBe(403);

      // MCP key -> 200 on /mcp
      const mcpInit = await mcpPost(baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 1,
        method: 'initialize',
        params: {
          protocolVersion: '2025-03-26',
          capabilities: {},
          clientInfo: { name: 'vitest', version: '1.0.0' },
        },
      });
      expect(mcpInit.statusCode).toBe(200);
      expect(mcpInit.json.result.serverInfo.name).toBe('geek-ledger');
    });
  });

  // --------------------------------------------------------------------------
  // 2. Security Hardening
  // --------------------------------------------------------------------------
  describe('2. Security Hardening', () => {
    it('disables simulate-crash by default, caps request body size, blocks path traversal, respects serveStatic=false, and supports gzip', async () => {
      const staticDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ledger-p2-static-'));
      tempDirs.push(staticDir);
      fs.writeFileSync(path.join(staticDir, 'index.html'), '<html>ok</html>', 'utf-8');

      const { baseUrl } = await startTestServer({
        clientDistDir: staticDir,
        serveStatic: true,
        maxBodyBytes: 256,
      });

      // simulate-crash disabled by default
      const crashRes = await httpRequest(baseUrl, '/api/sync/simulate-crash', {
        method: 'POST',
      });
      expect(crashRes.statusCode).toBe(404);

      // oversized request body -> 413
      const bigBody = JSON.stringify({ rawText: 'x'.repeat(512) });
      const bigRes = await httpRequest(baseUrl, '/api/dsl/preview', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: bigBody,
      });
      expect(bigRes.statusCode).toBe(413);

      // raw path traversal blocked -> 403
      const travRes = await httpRequest(baseUrl, '/../../package.json');
      expect(travRes.statusCode).toBe(403);
      const encTravRes = await httpRequest(baseUrl, '/%2e%2e/%2e%2e/package.json');
      expect(encTravRes.statusCode).toBe(403);

      // valid static file served
      const okStatic = await httpRequest(baseUrl, '/');
      expect(okStatic.statusCode).toBe(200);
      expect(okStatic.body.toString('utf-8')).toBe('<html>ok</html>');

      // gzip compression on /api/state when Accept-Encoding: gzip is sent
      const gzRes = await httpRequest(baseUrl, '/api/state?yearMonth=2026-11&currentDate=2026-11-12', {
        headers: { 'Accept-Encoding': 'gzip' },
      });
      expect(gzRes.statusCode).toBe(200);
      expect(gzRes.headers['content-encoding']).toBe('gzip');
      const unzipped = JSON.parse(zlib.gunzipSync(gzRes.body).toString('utf-8'));
      expect(unzipped.yearMonth).toBe('2026-11');

      // serveStatic=false disables SPA fallback
      const apiOnly = await startTestServer({
        clientDistDir: staticDir,
        serveStatic: false,
      });
      expect((await httpRequest(apiOnly.baseUrl, '/')).statusCode).toBe(404);
    });
  });

  // --------------------------------------------------------------------------
  // 3. Incremental Sync & Snapshot Backups
  // --------------------------------------------------------------------------
  describe('3. Incremental Sync & Snapshot Backups', () => {
    it('supports includeFullBundle=false and automatic pre-reseed + restore snapshots with pruning', async () => {
      const backupDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ledger-p2-backups-'));
      tempDirs.push(backupDir);

      const { server } = await startTestServer({
        backupDir,
        maxSnapshots: 3,
      });

      server.repo.recordFromDsl('华莱士 30 #饮食', '2026-11-05');

      // Incremental exchange omitting fullBundle
      const incRes = await server.inject({
        method: 'POST',
        url: '/api/sync/exchange',
        body: { ops: [], includeFullBundle: false },
      });
      expect(incRes.statusCode).toBe(200);
      expect('fullBundle' in incRes.body).toBe(false);
      expect(incRes.body.serverOps).toHaveLength(1);
      expect(typeof incRes.body.latestHlc).toBe('string');

      // Reseed triggers automatic pre-reseed snapshot
      const reseedRes = await server.inject({
        method: 'POST',
        url: '/api/sync/reseed',
        body: {
          bundle: {
            nodeId: 'mobile-flutter',
            exportedAt: '2026-11-12T00:00:00.000Z',
            oplogs: [],
            transactions: [],
            monthlyBudgets: [],
          },
        },
      });
      expect(reseedRes.statusCode).toBe(200);
      expect(typeof reseedRes.body.backupSnapshotId).toBe('string');
      expect(server.repo.getAllTransactions(false)).toHaveLength(0);

      // List snapshots and restore the pre-reseed backup
      const listRes = await server.inject({ method: 'GET', url: '/api/snapshots' });
      expect(listRes.statusCode).toBe(200);
      expect(listRes.body.snapshots).toHaveLength(1);
      const snapId = listRes.body.snapshots[0].id;
      expect(snapId).toBe(reseedRes.body.backupSnapshotId);
      expect(listRes.body.snapshots[0].reason).toBe('pre-reseed');

      const restoreRes = await server.inject({
        method: 'POST',
        url: `/api/snapshots/${snapId}/restore`,
      });
      expect(restoreRes.statusCode).toBe(200);
      expect(restoreRes.body.restored).toBe(true);
      expect(restoreRes.body.transactionsCount).toBe(1);
      expect(server.repo.getAllTransactions(false)[0].header.total_net).toBe('30.00');

      // Manual snapshots trigger pruning at maxSnapshots=3
      await server.inject({ method: 'POST', url: '/api/snapshots', body: { reason: 'm1' } });
      await server.inject({ method: 'POST', url: '/api/snapshots', body: { reason: 'm2' } });
      await server.inject({ method: 'POST', url: '/api/snapshots', body: { reason: 'm3' } });
      await server.inject({ method: 'POST', url: '/api/snapshots', body: { reason: 'm4' } });

      const afterPrune = await server.inject({ method: 'GET', url: '/api/snapshots' });
      expect(afterPrune.body.snapshots.length).toBeLessThanOrEqual(3);
    });
  });

  // --------------------------------------------------------------------------
  // 4. Remote MCP Server End-to-End (Streamable HTTP)
  // --------------------------------------------------------------------------
  describe('4. Remote MCP Server End-to-End', () => {
    it('supports tools/list, preview_dsl, record_transaction_dsl -> oplog sync, delete_transaction, read-only mode, and 405 on GET', async () => {
      const { baseUrl } = await startTestServer({
        apiKey: ADMIN_KEY,
        mcpApiKey: MCP_KEY,
        requireAuth: true,
        mcpReadOnly: false,
      });

      // GET /mcp -> 405 in stateless mode
      const getRes = await httpRequest(baseUrl, '/mcp', {
        method: 'GET',
        headers: { 'X-API-Key': MCP_KEY },
      });
      expect(getRes.statusCode).toBe(405);

      // tools/list returns all 9 v2 tools (4 read-only + 5 write)
      const listRes = await mcpPost(baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/list',
        params: {},
      });
      expect(listRes.statusCode).toBe(200);
      const toolNames: string[] = listRes.json.result.tools.map((t: any) => t.name);
      expect(toolNames).toHaveLength(9);
      expect(toolNames).toContain('record_transaction_dsl');
      expect(toolNames).toContain('record_transactions_batch');
      expect(toolNames).toContain('get_budget_status');
      expect(toolNames).toContain('delete_transaction');
      expect(toolNames).not.toContain('list_pending_fx');
      expect(toolNames).not.toContain('settle_fx_transaction');

      // preview_dsl does not write to DB
      const prevRes = await mcpPost(baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 2,
        method: 'tools/call',
        params: {
          name: 'preview_dsl',
          arguments: { rawText: '食堂午餐 25 #饮食', txDate: '2026-11-12' },
        },
      });
      expect(prevRes.statusCode).toBe(200);
      expect(prevRes.json.result.isError).toBeFalsy();
      const previewData = JSON.parse(prevRes.json.result.content[0].text);
      expect(previewData.parsed.total_net).toBe('25.00');

      const listBefore = await mcpPost(baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 3,
        method: 'tools/call',
        params: { name: 'list_transactions', arguments: {} },
      });
      expect(JSON.parse(listBefore.json.result.content[0].text).count).toBe(0);

      // record_transaction_dsl writes DB and emits HLC oplog for Flutter sync
      const recRes = await mcpPost(
        baseUrl,
        MCP_KEY,
        {
          jsonrpc: '2.0',
          id: 4,
          method: 'tools/call',
          params: {
            name: 'record_transaction_dsl',
            arguments: { rawText: '华莱士 35-5 #饮食', txDate: '2026-11-12' },
          },
        },
        true // test Bearer token auth path
      );
      expect(recRes.statusCode).toBe(200);
      expect(recRes.json.result.isError).toBeFalsy();
      const recordedTx = JSON.parse(recRes.json.result.content[0].text).transaction;
      expect(recordedTx.header.total_net).toBe('30.00');

      // Verify budget status reflects MCP write
      const budgetRes = await mcpPost(baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 5,
        method: 'tools/call',
        params: {
          name: 'get_budget_status',
          arguments: { yearMonth: '2026-11', currentDate: '2026-11-12' },
        },
      });
      const budgetData = JSON.parse(budgetRes.json.result.content[0].text);
      expect(budgetData.totalMonthlySpent).toBe('30.00');

      // Verify Flutter sync (/api/sync/exchange) receives the MCP-written oplog
      const syncRes = await httpRequest(baseUrl, '/api/sync/exchange', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-API-Key': ADMIN_KEY,
        },
        body: JSON.stringify({ ops: [], includeFullBundle: false }),
      });
      expect(syncRes.statusCode).toBe(200);
      const syncBody = JSON.parse(syncRes.body.toString('utf-8'));
      expect(
        syncBody.serverOps.some(
          (op: any) =>
            op.entity_type === 'TRANSACTION' && op.entity_id === recordedTx.header.id
        )
      ).toBe(true);

      // Soft-delete via MCP
      const delRes = await mcpPost(baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 6,
        method: 'tools/call',
        params: {
          name: 'delete_transaction',
          arguments: { txId: recordedTx.header.id },
        },
      });
      expect(delRes.statusCode).toBe(200);
      expect(JSON.parse(delRes.json.result.content[0].text).deleted).toBe(true);

      // Read-only MCP mode exposes only the 4 query tools
      const roServer = await startTestServer({
        apiKey: ADMIN_KEY,
        mcpApiKey: MCP_KEY,
        requireAuth: true,
        mcpReadOnly: true,
      });
      const roList = await mcpPost(roServer.baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/list',
        params: {},
      });
      expect(roList.statusCode).toBe(200);
      const roNames: string[] = roList.json.result.tools.map((t: any) => t.name);
      expect(roNames.sort()).toEqual([
        'get_budget_status',
        'get_metadata',
        'list_transactions',
        'preview_dsl',
      ]);
    });
  });

  // --------------------------------------------------------------------------
  // 5. Atomic Batch Transactions (REST + MCP)
  // --------------------------------------------------------------------------
  describe('5. Atomic Batch Transactions (REST & MCP)', () => {
    it('supports REST POST /api/transactions/batch with rollback, max size cap, and role scoping', async () => {
      const { server } = await startTestServer({
        apiKey: ADMIN_KEY,
        mcpApiKey: MCP_KEY,
        requireAuth: true,
      });

      // MCP key is forbidden on REST batch endpoint
      const forbiddenRes = await server.inject({
        method: 'POST',
        url: '/api/transactions/batch',
        headers: { 'X-API-Key': MCP_KEY },
        body: { entries: ['咖啡 18 #饮食'] },
      });
      expect(forbiddenRes.statusCode).toBe(403);

      // Mid-batch invalid entry rolls back all earlier entries
      const failRes = await server.inject({
        method: 'POST',
        url: '/api/transactions/batch',
        headers: { 'X-API-Key': ADMIN_KEY },
        body: {
          entries: [
            { mode: 'dsl', rawText: '食堂午餐 22 #饮食', txDate: '2026-11-12' },
            { mode: 'invalid' },
          ],
        },
      });
      expect(failRes.statusCode).toBe(400);
      expect(server.repo.getAllTransactions(true)).toHaveLength(0);
      expect(server.repo.getOpLogs()).toHaveLength(0);

      // > 100 entries rejected
      const tooManyRes = await server.inject({
        method: 'POST',
        url: '/api/transactions/batch',
        headers: { 'X-API-Key': ADMIN_KEY },
        body: {
          entries: Array.from({ length: 101 }, (_, i) => `饮料${i} 3 #饮食`),
        },
      });
      expect(tooManyRes.statusCode).toBe(400);

      // Mixed shorthand DSL + object DSL + manual entry succeeds atomically
      const okRes = await server.inject({
        method: 'POST',
        url: '/api/transactions/batch',
        headers: { 'X-API-Key': ADMIN_KEY },
        body: {
          entries: [
            '早餐豆浆 6 #饮食',
            { mode: 'dsl', rawText: '华莱士 30-5 #饮食', txDate: '2026-11-12' },
            {
              mode: 'manual',
              tx_type: 'EXPENSE',
              tx_date: '2026-11-12',
              amount: '19.00',
              merchant_or_note: '纸巾',
              budget_pool_id: 'POOL_DAILY',
            },
          ],
        },
      });
      expect(okRes.statusCode).toBe(200);
      expect(okRes.body.count).toBe(3);
      expect(server.repo.getAllTransactions(false)).toHaveLength(3);
      expect(server.repo.getOpLogs()).toHaveLength(3);
      // Shorthand string DSL uses local today date; the two dated entries total 25.00 + 19.00 = 44.00 in 2026-11
      expect(server.repo.getMonthlyBudgetStatus('2026-11').totalMonthlySpent).toBe('44.00');
      expect(
        okRes.body.transactions.some(
          (t: any) =>
            t.header.merchant_or_note?.includes('早餐豆浆') &&
            t.header.total_net === '6.00'
        )
      ).toBe(true);
    });

    it('supports MCP record_transactions_batch with HLC oplog emission and atomic rollback', async () => {
      const { baseUrl } = await startTestServer({
        apiKey: ADMIN_KEY,
        mcpApiKey: MCP_KEY,
        requireAuth: true,
      });

      // Invalid mid-batch entry rolls back cleanly
      const badCall = await mcpPost(baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/call',
        params: {
          name: 'record_transactions_batch',
          arguments: {
            entries: [
              { mode: 'dsl', rawText: '测试咖啡 15 #饮食', txDate: '2026-11-12' },
              { mode: 'dsl', rawText: '   ', txDate: '2026-11-12' },
            ],
          },
        },
      });
      expect(badCall.statusCode).toBe(200);
      expect(badCall.json.result.isError).toBe(true);

      // Valid batch writes all items in 1 MCP call
      const goodCall = await mcpPost(baseUrl, MCP_KEY, {
        jsonrpc: '2.0',
        id: 2,
        method: 'tools/call',
        params: {
          name: 'record_transactions_batch',
          arguments: {
            entries: [
              { mode: 'dsl', rawText: '食堂午餐 24 #饮食', txDate: '2026-11-12' },
              {
                mode: 'manual',
                tx_type: 'EXPENSE',
                tx_date: '2026-11-12',
                amount: '16.00',
                merchant_or_note: '洗衣液',
                budget_pool_id: 'POOL_DAILY',
              },
            ],
          },
        },
      });
      expect(goodCall.statusCode).toBe(200);
      expect(goodCall.json.result.isError).toBeFalsy();
      const payload = JSON.parse(goodCall.json.result.content[0].text);
      expect(payload.count).toBe(2);

      // Verify both oplogs are exposed to Flutter sync
      const syncRes = await httpRequest(baseUrl, '/api/sync/exchange', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-API-Key': ADMIN_KEY,
        },
        body: JSON.stringify({ ops: [], includeFullBundle: false }),
      });
      const syncBody = JSON.parse(syncRes.body.toString('utf-8'));
      expect(syncBody.serverOps).toHaveLength(2);
    });
  });

  // --------------------------------------------------------------------------
  // 6. Tiered Rate Limiting, Auth Brute-Force Lockout & TRUST_PROXY
  // --------------------------------------------------------------------------
  describe('6. Tiered Rate Limiting & Auth Brute-Force Lockout', () => {
    it('enforces per-IP api/heavy/health buckets with Retry-After and X-RateLimit-* headers', async () => {
      const { server } = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
        rateLimit: {
          enabled: true,
          trustProxy: false,
          apiWindowMs: 60_000,
          apiMaxRequests: 2,
          heavyWindowMs: 60_000,
          heavyMaxRequests: 1,
          healthMaxRequests: 10,
        },
      });

      const r1 = await server.inject({
        method: 'GET',
        url: '/api/state',
        headers: { 'X-API-Key': ADMIN_KEY },
        clientIp: '10.0.0.1',
      });
      expect(r1.statusCode).toBe(200);
      expect(r1.headers['X-RateLimit-Limit']).toBe('2');
      expect(r1.headers['X-RateLimit-Remaining']).toBe('1');

      const r2 = await server.inject({
        method: 'GET',
        url: '/api/state',
        headers: { 'X-API-Key': ADMIN_KEY },
        clientIp: '10.0.0.1',
      });
      expect(r2.statusCode).toBe(200);
      expect(r2.headers['X-RateLimit-Remaining']).toBe('0');

      const r3 = await server.inject({
        method: 'GET',
        url: '/api/state',
        headers: { 'X-API-Key': ADMIN_KEY },
        clientIp: '10.0.0.1',
      });
      expect(r3.statusCode).toBe(429);
      expect(Number(r3.headers['Retry-After'])).toBeGreaterThanOrEqual(1);

      // Different IP is unaffected
      const otherIp = await server.inject({
        method: 'GET',
        url: '/api/state',
        headers: { 'X-API-Key': ADMIN_KEY },
        clientIp: '10.0.0.2',
      });
      expect(otherIp.statusCode).toBe(200);

      // Heavy endpoint has its own lower quota
      const h1 = await server.inject({
        method: 'POST',
        url: '/api/sync/reseed',
        headers: { 'X-API-Key': ADMIN_KEY },
        clientIp: '10.0.0.2',
        body: { bundle: { oplogs: [], transactions: [], monthlyBudgets: [] } },
      });
      expect(h1.statusCode).toBe(200);

      const h2 = await server.inject({
        method: 'POST',
        url: '/api/sync/reseed',
        headers: { 'X-API-Key': ADMIN_KEY },
        clientIp: '10.0.0.2',
        body: { bundle: { oplogs: [], transactions: [], monthlyBudgets: [] } },
      });
      expect(h2.statusCode).toBe(429);
      expect(h2.headers['X-RateLimit-Limit']).toBe('1');

      // Health bucket stays accessible
      const health = await server.inject({
        method: 'GET',
        url: '/api/health',
        clientIp: '10.0.0.1',
      });
      expect(health.statusCode).toBe(200);
    });

    it('locks out IPs after repeated 401 failures and respects trustProxy setting', async () => {
      // trustProxy: false ignores spoofed X-Forwarded-For
      const noProxy = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
        rateLimit: {
          enabled: true,
          trustProxy: false,
          apiMaxRequests: 100,
          authMaxFailures: 3,
          authBlockDurationMs: 60_000,
        },
      });

      for (let i = 0; i < 3; i++) {
        const bad = await httpRequest(noProxy.baseUrl, '/api/state', {
          headers: {
            'X-API-Key': 'wrong',
            'X-Forwarded-For': `203.0.113.${i + 1}`,
          },
        });
        expect(bad.statusCode).toBe(401);
      }

      // Even with a valid key and another spoofed XFF, real loopback IP is locked out -> 429
      const blocked = await httpRequest(noProxy.baseUrl, '/api/state', {
        headers: {
          'X-API-Key': ADMIN_KEY,
          'X-Forwarded-For': '198.51.100.99',
        },
      });
      expect(blocked.statusCode).toBe(429);
      expect(Number(blocked.headers['retry-after'])).toBeGreaterThanOrEqual(1);

      // trustProxy: true reads the proxy-appended rightmost X-Forwarded-For IP
      const withProxy = await startTestServer({
        apiKey: ADMIN_KEY,
        requireAuth: true,
        rateLimit: {
          enabled: true,
          trustProxy: true,
          apiMaxRequests: 100,
          authMaxFailures: 2,
          authBlockDurationMs: 60_000,
        },
      });

      // Two failures from 198.51.100.10 (client spoof prefix ignored)
      expect(
        (
          await httpRequest(withProxy.baseUrl, '/api/state', {
            headers: {
              'X-API-Key': 'bad',
              'X-Forwarded-For': '1.1.1.1, 198.51.100.10',
            },
          })
        ).statusCode
      ).toBe(401);
      expect(
        (
          await httpRequest(withProxy.baseUrl, '/api/state', {
            headers: {
              'X-API-Key': 'bad',
              'X-Forwarded-For': '2.2.2.2, 198.51.100.10',
            },
          })
        ).statusCode
      ).toBe(401);

      // 198.51.100.10 is blocked, while 198.51.100.20 succeeds
      expect(
        (
          await httpRequest(withProxy.baseUrl, '/api/state', {
            headers: {
              'X-API-Key': ADMIN_KEY,
              'X-Forwarded-For': '198.51.100.10',
            },
          })
        ).statusCode
      ).toBe(429);
      expect(
        (
          await httpRequest(withProxy.baseUrl, '/api/state', {
            headers: {
              'X-API-Key': ADMIN_KEY,
              'X-Forwarded-For': '198.51.100.20',
            },
          })
        ).statusCode
      ).toBe(200);
    });
  });
});

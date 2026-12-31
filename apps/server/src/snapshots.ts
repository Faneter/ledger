import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import type { FullSyncBundle } from '@ledger/core';
import type { LedgerRepository } from '@ledger/db';

export interface SnapshotSummary {
  id: string;
  filename: string;
  reason: string;
  createdAt: string;
  sizeBytes: number;
  transactionsCount: number;
  oplogCount: number;
}

interface SnapshotFilePayload {
  snapshotVersion: number;
  id: string;
  reason: string;
  createdAt: string;
  bundle: FullSyncBundle;
}

interface SnapshotIndexEntry {
  sizeBytes: number;
  mtimeMs: number;
  summary: SnapshotSummary;
}

interface SnapshotIndexFile {
  version: number;
  entries: Record<string, SnapshotIndexEntry>;
}

const VALID_ID_RE = /^[a-zA-Z0-9._-]+$/;
const SNAPSHOT_INDEX_FILENAME = 'snapshots-index.json';

function formatTimestampForFilename(date: Date): string {
  const y = date.getUTCFullYear();
  const m = String(date.getUTCMonth() + 1).padStart(2, '0');
  const d = String(date.getUTCDate()).padStart(2, '0');
  const hh = String(date.getUTCHours()).padStart(2, '0');
  const mm = String(date.getUTCMinutes()).padStart(2, '0');
  const ss = String(date.getUTCSeconds()).padStart(2, '0');
  const ms = String(date.getUTCMilliseconds()).padStart(3, '0');
  const rand = crypto.randomBytes(2).toString('hex');
  return `${y}${m}${d}-${hh}${mm}${ss}-${ms}-${rand}`;
}

function sanitizeReason(reason: string): string {
  const cleaned = reason.replace(/[^a-zA-Z0-9_-]/g, '-').replace(/-+/g, '-');
  const trimmed = cleaned.replace(/^-+|-+$/g, '').slice(0, 32);
  return trimmed || 'manual';
}

export class SnapshotManager {
  public readonly backupDir: string;
  public readonly maxSnapshots: number;
  private readonly indexPath: string;
  private readonly indexCache = new Map<string, SnapshotIndexEntry>();
  private indexLoaded = false;

  constructor(backupDir: string, maxSnapshots = 20) {
    this.backupDir = path.resolve(backupDir);
    this.maxSnapshots = Math.max(1, Math.trunc(maxSnapshots || 20));
    this.indexPath = path.join(this.backupDir, SNAPSHOT_INDEX_FILENAME);
  }

  private loadIndexOnce(): void {
    if (this.indexLoaded) {
      return;
    }
    this.indexLoaded = true;
    if (!fs.existsSync(this.indexPath)) {
      return;
    }
    try {
      const parsed = JSON.parse(
        fs.readFileSync(this.indexPath, 'utf-8')
      ) as Partial<SnapshotIndexFile>;
      if (parsed && parsed.entries && typeof parsed.entries === 'object') {
        for (const [filename, entry] of Object.entries(parsed.entries)) {
          if (
            filename.startsWith('snapshot_') &&
            filename.endsWith('.json') &&
            entry &&
            typeof entry.sizeBytes === 'number' &&
            typeof entry.mtimeMs === 'number' &&
            entry.summary &&
            typeof entry.summary === 'object' &&
            typeof entry.summary.id === 'string'
          ) {
            this.indexCache.set(filename, entry);
          }
        }
      }
    } catch {
      // Tolerate missing or corrupt index files silently and rebuild lazily
    }
  }

  private persistIndex(): void {
    try {
      fs.mkdirSync(this.backupDir, { recursive: true });
      const entries: Record<string, SnapshotIndexEntry> = {};
      for (const [filename, entry] of this.indexCache.entries()) {
        entries[filename] = entry;
      }
      const payload: SnapshotIndexFile = {
        version: 1,
        entries,
      };
      const tmpPath = `${this.indexPath}.tmp`;
      fs.writeFileSync(tmpPath, JSON.stringify(payload), 'utf-8');
      fs.renameSync(tmpPath, this.indexPath);
    } catch {
      // Non-fatal: cache still works in-memory and can be rebuilt from snapshots
    }
  }

  private resolveSnapshotPath(id: string): string | null {
    if (!id || !VALID_ID_RE.test(id)) {
      return null;
    }
    const filename = id.endsWith('.json') ? id : `${id}.json`;
    if (!filename.startsWith('snapshot_')) {
      return null;
    }
    const fullPath = path.resolve(this.backupDir, filename);
    const rootPrefix = this.backupDir.endsWith(path.sep)
      ? this.backupDir
      : this.backupDir + path.sep;
    if (!fullPath.startsWith(rootPrefix)) {
      return null;
    }
    return fullPath;
  }

  public createSnapshot(
    repo: LedgerRepository,
    reason = 'manual'
  ): SnapshotSummary {
    this.loadIndexOnce();
    fs.mkdirSync(this.backupDir, { recursive: true });

    const now = new Date();
    const safeReason = sanitizeReason(reason);
    const ts = formatTimestampForFilename(now);
    const id = `snapshot_${ts}_${safeReason}`;
    const filename = `${id}.json`;
    const filePath = path.join(this.backupDir, filename);
    const tmpPath = `${filePath}.tmp`;

    const bundle = repo.exportFullSyncBundle();
    const payload: SnapshotFilePayload = {
      snapshotVersion: 1,
      id,
      reason: safeReason,
      createdAt: now.toISOString(),
      bundle,
    };

    const json = JSON.stringify(payload);
    fs.writeFileSync(tmpPath, json, 'utf-8');
    fs.renameSync(tmpPath, filePath);

    const stat = fs.statSync(filePath);
    const summary: SnapshotSummary = {
      id,
      filename,
      reason: safeReason,
      createdAt: payload.createdAt,
      sizeBytes: stat.size,
      transactionsCount: Array.isArray(bundle.transactions)
        ? bundle.transactions.filter((t) => !t.header?.is_deleted).length
        : 0,
      oplogCount: Array.isArray(bundle.oplogs) ? bundle.oplogs.length : 0,
    };

    this.indexCache.set(filename, {
      sizeBytes: stat.size,
      mtimeMs: stat.mtimeMs,
      summary,
    });
    this.persistIndex();
    this.pruneOldSnapshots();

    return summary;
  }

  public listSnapshots(): SnapshotSummary[] {
    if (!fs.existsSync(this.backupDir)) {
      return [];
    }
    this.loadIndexOnce();

    const entries = fs
      .readdirSync(this.backupDir)
      .filter((f) => f.startsWith('snapshot_') && f.endsWith('.json'))
      .sort((a, b) => (a < b ? 1 : a > b ? -1 : 0));

    const entrySet = new Set(entries);
    let dirty = false;

    for (const cachedName of Array.from(this.indexCache.keys())) {
      if (!entrySet.has(cachedName)) {
        this.indexCache.delete(cachedName);
        dirty = true;
      }
    }

    const summaries: SnapshotSummary[] = [];
    for (const filename of entries) {
      const fullPath = path.join(this.backupDir, filename);
      try {
        const stat = fs.statSync(fullPath);
        if (!stat.isFile()) continue;

        const cached = this.indexCache.get(filename);
        if (
          cached &&
          cached.sizeBytes === stat.size &&
          cached.mtimeMs === stat.mtimeMs
        ) {
          summaries.push(cached.summary);
          continue;
        }

        const parsed = JSON.parse(
          fs.readFileSync(fullPath, 'utf-8')
        ) as Partial<SnapshotFilePayload>;
        const bundle = parsed.bundle;
        if (!bundle || typeof bundle !== 'object') continue;
        const id = parsed.id || filename.replace(/\.json$/, '');
        const summary: SnapshotSummary = {
          id,
          filename,
          reason: parsed.reason || 'unknown',
          createdAt: parsed.createdAt || stat.mtime.toISOString(),
          sizeBytes: stat.size,
          transactionsCount: Array.isArray(bundle.transactions)
            ? bundle.transactions.filter((t) => !t.header?.is_deleted).length
            : 0,
          oplogCount: Array.isArray(bundle.oplogs) ? bundle.oplogs.length : 0,
        };
        this.indexCache.set(filename, {
          sizeBytes: stat.size,
          mtimeMs: stat.mtimeMs,
          summary,
        });
        dirty = true;
        summaries.push(summary);
      } catch {
        // Skip corrupt or partially written snapshot files safely
      }
    }

    if (dirty) {
      this.persistIndex();
    }

    return summaries;
  }

  public getSnapshotBundle(
    id: string
  ): { meta: SnapshotSummary; bundle: FullSyncBundle } | null {
    const filePath = this.resolveSnapshotPath(id);
    if (!filePath || !fs.existsSync(filePath)) {
      return null;
    }

    try {
      const stat = fs.statSync(filePath);
      if (!stat.isFile()) return null;
      const parsed = JSON.parse(
        fs.readFileSync(filePath, 'utf-8')
      ) as Partial<SnapshotFilePayload>;
      if (!parsed.bundle || typeof parsed.bundle !== 'object') {
        return null;
      }
      const filename = path.basename(filePath);
      const bundle = parsed.bundle;
      return {
        meta: {
          id: parsed.id || filename.replace(/\.json$/, ''),
          filename,
          reason: parsed.reason || 'unknown',
          createdAt: parsed.createdAt || stat.mtime.toISOString(),
          sizeBytes: stat.size,
          transactionsCount: Array.isArray(bundle.transactions)
            ? bundle.transactions.filter((t) => !t.header?.is_deleted).length
            : 0,
          oplogCount: Array.isArray(bundle.oplogs) ? bundle.oplogs.length : 0,
        },
        bundle,
      };
    } catch {
      return null;
    }
  }

  public restoreSnapshot(
    repo: LedgerRepository,
    id: string
  ): { restored: SnapshotSummary; safetyBackup: SnapshotSummary | null } | null {
    const found = this.getSnapshotBundle(id);
    if (!found) {
      return null;
    }

    let safetyBackup: SnapshotSummary | null = null;
    const hasExistingData =
      repo.getAllTransactions(true).length > 0 || repo.getOpLogs().length > 0;
    if (hasExistingData) {
      safetyBackup = this.createSnapshot(repo, 'pre-restore');
    }

    repo.reseedFromBundle(found.bundle);
    return { restored: found.meta, safetyBackup };
  }

  private pruneOldSnapshots(): void {
    if (!fs.existsSync(this.backupDir)) {
      return;
    }

    const files = fs
      .readdirSync(this.backupDir)
      .filter((f) => f.startsWith('snapshot_') && f.endsWith('.json'))
      .sort((a, b) => (a < b ? 1 : a > b ? -1 : 0));

    let dirty = false;
    for (const stale of files.slice(this.maxSnapshots)) {
      try {
        fs.unlinkSync(path.join(this.backupDir, stale));
      } catch {
        // Ignore cleanup failure
      }
      if (this.indexCache.delete(stale)) {
        dirty = true;
      }
    }
    if (dirty) {
      this.persistIndex();
    }
  }
}

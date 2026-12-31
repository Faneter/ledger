export type RateLimitTier = 'api' | 'heavy' | 'health';

export type TrustProxyOption = boolean | number | 'cloudflare';

export interface RateLimitConfig {
  enabled?: boolean;
  /**
   * false (default): ignore proxy IP headers completely.
   * true: trust 1 reverse-proxy hop (rightmost entry of X-Forwarded-For).
   * positive integer N: trust N proxy hops from the right of X-Forwarded-For.
   * 'cloudflare': prefer CF-Connecting-IP, falling back to rightmost X-Forwarded-For / X-Real-IP / remoteAddress.
   */
  trustProxy?: TrustProxyOption;
  apiWindowMs?: number;
  apiMaxRequests?: number;
  heavyWindowMs?: number;
  heavyMaxRequests?: number;
  healthWindowMs?: number;
  healthMaxRequests?: number;
  authFailureWindowMs?: number;
  authMaxFailures?: number;
  authBlockDurationMs?: number;
  maxTrackedIps?: number;
  now?: () => number;
}

export interface RateLimitDecision {
  allowed: boolean;
  limit: number;
  remaining: number;
  resetEpochSeconds: number;
  retryAfterSeconds?: number;
  reason?: 'rate_limit' | 'auth_blocked';
}

interface WindowBucket {
  count: number;
  resetAt: number;
}

interface AuthFailureEntry {
  failures: number;
  windowResetAt: number;
  blockedUntil: number;
}

function getHeaderValue(
  headers: Record<string, string | string[] | undefined>,
  name: string
): string | undefined {
  const lower = name.toLowerCase();
  for (const [k, v] of Object.entries(headers)) {
    if (k.toLowerCase() === lower) {
      if (Array.isArray(v)) {
        return v.join(', ');
      }
      return v;
    }
  }
  return undefined;
}

function normalizeIp(raw: string | undefined): string {
  if (!raw) return 'unknown';
  const trimmed = raw.trim();
  if (!trimmed) return 'unknown';
  if (trimmed.startsWith('::ffff:')) {
    return trimmed.slice(7);
  }
  return trimmed;
}

export function resolveClientIp(
  remoteAddress: string | undefined,
  headers: Record<string, string | string[] | undefined>,
  trustProxy: TrustProxyOption = false
): string {
  if (trustProxy === 'cloudflare') {
    const cfIp = getHeaderValue(headers, 'cf-connecting-ip');
    if (cfIp && cfIp.trim().length > 0) {
      const first = cfIp
        .split(',')
        .map((s) => s.trim())
        .find(Boolean);
      if (first) {
        return normalizeIp(first);
      }
    }
    const xff = getHeaderValue(headers, 'x-forwarded-for');
    if (xff) {
      const list = xff
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean);
      if (list.length > 0) {
        return normalizeIp(list[list.length - 1]);
      }
    }
    const realIp = getHeaderValue(headers, 'x-real-ip');
    if (realIp && realIp.trim().length > 0) {
      return normalizeIp(realIp);
    }
    return normalizeIp(remoteAddress);
  }

  const hops =
    trustProxy === true
      ? 1
      : typeof trustProxy === 'number' &&
          Number.isFinite(trustProxy) &&
          trustProxy > 0
        ? Math.floor(trustProxy)
        : 0;

  if (hops > 0) {
    const xff = getHeaderValue(headers, 'x-forwarded-for');
    if (xff) {
      const list = xff
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean);
      if (list.length > 0) {
        const idx = Math.max(0, list.length - hops);
        return normalizeIp(list[idx]);
      }
    }
    const realIp = getHeaderValue(headers, 'x-real-ip');
    if (realIp && realIp.trim().length > 0) {
      return normalizeIp(realIp);
    }
  }

  return normalizeIp(remoteAddress);
}

export function classifyRateLimitTier(
  method: string,
  pathname: string
): RateLimitTier | null {
  if (pathname === '/api/health') {
    return 'health';
  }
  const upperMethod = method.toUpperCase();
  if (
    (upperMethod === 'POST' && pathname === '/api/sync/reseed') ||
    (upperMethod === 'POST' &&
      /^\/api\/snapshots\/[^/]+\/restore$/.test(pathname))
  ) {
    return 'heavy';
  }
  if (pathname === '/mcp' || pathname.startsWith('/api')) {
    return 'api';
  }
  return null;
}

export class RateLimiter {
  private readonly apiWindowMs: number;
  private readonly apiMaxRequests: number;
  private readonly heavyWindowMs: number;
  private readonly heavyMaxRequests: number;
  private readonly healthWindowMs: number;
  private readonly healthMaxRequests: number;
  private readonly authFailureWindowMs: number;
  private readonly authMaxFailures: number;
  private readonly authBlockDurationMs: number;
  private readonly maxTrackedIps: number;
  private readonly nowFn: () => number;

  private readonly buckets = new Map<string, WindowBucket>();
  private readonly authFailures = new Map<string, AuthFailureEntry>();

  constructor(config: RateLimitConfig = {}) {
    this.apiWindowMs = Math.max(1_000, config.apiWindowMs ?? 60_000);
    this.apiMaxRequests = Math.max(1, config.apiMaxRequests ?? 90);
    this.heavyWindowMs = Math.max(1_000, config.heavyWindowMs ?? 60_000);
    this.heavyMaxRequests = Math.max(1, config.heavyMaxRequests ?? 5);
    this.healthWindowMs = Math.max(1_000, config.healthWindowMs ?? 60_000);
    this.healthMaxRequests = Math.max(1, config.healthMaxRequests ?? 300);
    this.authFailureWindowMs = Math.max(
      1_000,
      config.authFailureWindowMs ?? 15 * 60_000
    );
    this.authMaxFailures = Math.max(1, config.authMaxFailures ?? 15);
    this.authBlockDurationMs = Math.max(
      1_000,
      config.authBlockDurationMs ?? 15 * 60_000
    );
    this.maxTrackedIps = Math.max(100, config.maxTrackedIps ?? 10_000);
    this.nowFn = config.now ?? (() => Date.now());
  }

  private getTierParams(tier: RateLimitTier): {
    windowMs: number;
    maxRequests: number;
  } {
    if (tier === 'heavy') {
      return {
        windowMs: this.heavyWindowMs,
        maxRequests: this.heavyMaxRequests,
      };
    }
    if (tier === 'health') {
      return {
        windowMs: this.healthWindowMs,
        maxRequests: this.healthMaxRequests,
      };
    }
    return {
      windowMs: this.apiWindowMs,
      maxRequests: this.apiMaxRequests,
    };
  }

  private pruneMap<T>(
    map: Map<string, T>,
    isExpired: (value: T, now: number) => boolean,
    now: number
  ): void {
    if (map.size < this.maxTrackedIps) {
      return;
    }
    for (const [k, v] of map.entries()) {
      if (isExpired(v, now)) {
        map.delete(k);
      }
    }
    while (map.size >= this.maxTrackedIps) {
      const oldestKey = map.keys().next().value;
      if (oldestKey === undefined) break;
      map.delete(oldestKey);
    }
  }

  public checkAuthBlock(ip: string): RateLimitDecision {
    const now = this.nowFn();
    const entry = this.authFailures.get(ip);
    if (entry && entry.blockedUntil > now) {
      return {
        allowed: false,
        limit: this.authMaxFailures,
        remaining: 0,
        resetEpochSeconds: Math.ceil(entry.blockedUntil / 1000),
        retryAfterSeconds: Math.max(
          1,
          Math.ceil((entry.blockedUntil - now) / 1000)
        ),
        reason: 'auth_blocked',
      };
    }
    if (entry && entry.windowResetAt <= now && entry.blockedUntil <= now) {
      this.authFailures.delete(ip);
    }
    return {
      allowed: true,
      limit: this.authMaxFailures,
      remaining: Math.max(0, this.authMaxFailures - (entry?.failures ?? 0)),
      resetEpochSeconds: Math.ceil(
        (entry?.windowResetAt ?? now + this.authFailureWindowMs) / 1000
      ),
    };
  }

  public recordAuthFailure(ip: string): RateLimitDecision {
    const now = this.nowFn();
    let entry = this.authFailures.get(ip);
    if (!entry || (entry.windowResetAt <= now && entry.blockedUntil <= now)) {
      this.pruneMap(
        this.authFailures,
        (e, t) => e.windowResetAt <= t && e.blockedUntil <= t,
        now
      );
      entry = {
        failures: 0,
        windowResetAt: now + this.authFailureWindowMs,
        blockedUntil: 0,
      };
    }

    entry.failures += 1;
    if (entry.failures >= this.authMaxFailures) {
      entry.blockedUntil = now + this.authBlockDurationMs;
      this.authFailures.set(ip, entry);
      return {
        allowed: false,
        limit: this.authMaxFailures,
        remaining: 0,
        resetEpochSeconds: Math.ceil(entry.blockedUntil / 1000),
        retryAfterSeconds: Math.max(
          1,
          Math.ceil((entry.blockedUntil - now) / 1000)
        ),
        reason: 'auth_blocked',
      };
    }

    this.authFailures.set(ip, entry);
    return {
      allowed: true,
      limit: this.authMaxFailures,
      remaining: Math.max(0, this.authMaxFailures - entry.failures),
      resetEpochSeconds: Math.ceil(entry.windowResetAt / 1000),
    };
  }

  public resetAuthFailures(ip: string): void {
    this.authFailures.delete(ip);
  }

  public consume(tier: RateLimitTier, ip: string): RateLimitDecision {
    const now = this.nowFn();
    const { windowMs, maxRequests } = this.getTierParams(tier);
    const key = `${tier}:${ip}`;

    let bucket = this.buckets.get(key);
    if (!bucket || bucket.resetAt <= now) {
      this.pruneMap(this.buckets, (b, t) => b.resetAt <= t, now);
      bucket = { count: 0, resetAt: now + windowMs };
    }

    bucket.count += 1;
    this.buckets.set(key, bucket);

    const resetEpochSeconds = Math.ceil(bucket.resetAt / 1000);
    if (bucket.count > maxRequests) {
      return {
        allowed: false,
        limit: maxRequests,
        remaining: 0,
        resetEpochSeconds,
        retryAfterSeconds: Math.max(1, Math.ceil((bucket.resetAt - now) / 1000)),
        reason: 'rate_limit',
      };
    }

    return {
      allowed: true,
      limit: maxRequests,
      remaining: Math.max(0, maxRequests - bucket.count),
      resetEpochSeconds,
    };
  }

  public buildHeaders(decision: RateLimitDecision): Record<string, string> {
    const headers: Record<string, string> = {
      'X-RateLimit-Limit': String(decision.limit),
      'X-RateLimit-Remaining': String(decision.remaining),
      'X-RateLimit-Reset': String(decision.resetEpochSeconds),
    };
    if (!decision.allowed && decision.retryAfterSeconds !== undefined) {
      headers['Retry-After'] = String(decision.retryAfterSeconds);
    }
    return headers;
  }
}

import crypto from 'node:crypto';

export type AuthRole = 'admin' | 'mcp' | 'anonymous';

export interface AuthConfig {
  apiKey?: string;
  mcpApiKey?: string;
  requireAuth?: boolean;
}

export interface AuthResult {
  authenticated: boolean;
  role: AuthRole;
  authEnabled: boolean;
}

function getHeaderValue(
  headers: Record<string, string | string[] | undefined>,
  name: string
): string | undefined {
  const lower = name.toLowerCase();
  for (const [k, v] of Object.entries(headers)) {
    if (k.toLowerCase() === lower) {
      if (Array.isArray(v)) {
        return v[0];
      }
      return v;
    }
  }
  return undefined;
}

/**
 * Extracts API key strictly from request headers (never URL query strings):
 * 1. `X-API-Key` header (primary)
 * 2. `Authorization: Bearer <token>` header (compatibility fallback)
 */
export function extractApiKey(
  headers: Record<string, string | string[] | undefined>
): string | null {
  const rawApiKey = getHeaderValue(headers, 'x-api-key');
  if (typeof rawApiKey === 'string' && rawApiKey.trim().length > 0) {
    return rawApiKey.trim();
  }

  const rawAuth = getHeaderValue(headers, 'authorization');
  if (typeof rawAuth === 'string') {
    const match = rawAuth.match(/^Bearer\s+(.+)$/i);
    if (match && match[1].trim().length > 0) {
      return match[1].trim();
    }
  }

  return null;
}

/**
 * Constant-time API key comparison using SHA-256 digests so neither length
 * nor prefix timing information is leaked.
 */
export function timingSafeKeyEqual(provided: string, expected: string): boolean {
  const a = crypto.createHash('sha256').update(provided, 'utf8').digest();
  const b = crypto.createHash('sha256').update(expected, 'utf8').digest();
  return crypto.timingSafeEqual(a, b);
}

export function authenticateRequest(
  headers: Record<string, string | string[] | undefined>,
  config: AuthConfig
): AuthResult {
  const authEnabled = Boolean(
    config.requireAuth || config.apiKey || config.mcpApiKey
  );
  if (!authEnabled) {
    return { authenticated: true, role: 'admin', authEnabled: false };
  }

  const provided = extractApiKey(headers);
  if (!provided) {
    return { authenticated: false, role: 'anonymous', authEnabled: true };
  }

  if (config.apiKey && timingSafeKeyEqual(provided, config.apiKey)) {
    return { authenticated: true, role: 'admin', authEnabled: true };
  }
  if (config.mcpApiKey && timingSafeKeyEqual(provided, config.mcpApiKey)) {
    return { authenticated: true, role: 'mcp', authEnabled: true };
  }

  return { authenticated: false, role: 'anonymous', authEnabled: true };
}

export function isAuthorizedForPath(
  pathname: string,
  auth: AuthResult
): { ok: boolean; statusCode?: 401 | 403; error?: string } {
  if (pathname === '/api/health') {
    return { ok: true };
  }

  if (!auth.authEnabled) {
    return { ok: true };
  }

  const isProtected = pathname === '/mcp' || pathname.startsWith('/api');
  if (!isProtected) {
    return { ok: true };
  }

  if (!auth.authenticated) {
    return {
      ok: false,
      statusCode: 401,
      error: 'Unauthorized: missing or invalid API key',
    };
  }

  if (pathname === '/mcp') {
    if (auth.role === 'admin' || auth.role === 'mcp') {
      return { ok: true };
    }
    return {
      ok: false,
      statusCode: 403,
      error: 'Forbidden',
    };
  }

  // /api/* routes require admin role (API_KEY)
  if (auth.role === 'mcp') {
    return {
      ok: false,
      statusCode: 403,
      error: 'Forbidden: MCP API key is scoped to /mcp only',
    };
  }

  return { ok: true };
}

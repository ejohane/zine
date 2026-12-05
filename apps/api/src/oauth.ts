import { createRemoteJWKSet, decodeProtectedHeader, jwtVerify } from 'jose';
import { z } from 'zod4';
import { ApiError, digest } from './lib';
import type { TokenScope } from './permissions';
import type { Env, Principal } from './types';

/**
 * OAuth sign-in for MCP clients such as Claude: they discover Clerk from this API's protected
 * resource metadata, register (DCR), sign the person in with PKCE and present a Clerk OAuth
 * access token. Clerk issues either opaque `oat_` tokens (checked with Clerk's verification API,
 * which needs CLERK_SECRET_KEY) or RFC 9068 JWTs (checked against the instance JWKS). Either way
 * the token must be bound to this exact resource. OAuth is off unless MCP_RESOURCE is set.
 */

/** The scopes Clerk advertises for Zine, and the REST capabilities each one grants. */
export const oauthScopes = {
  'bookmarks:read': ['library:read', 'subscriptions:read'],
  'bookmarks:write': ['library:write', 'subscriptions:write'],
} as const satisfies Record<string, readonly TokenScope[]>;

export const CLERK_VERIFY_URL = 'https://api.clerk.com/v1/oauth_applications/access_tokens/verify';

export function mcpResource(env: Env): string | null {
  return env.MCP_RESOURCE || null;
}

export function protectedResourceMetadata(env: Env) {
  const resource = mcpResource(env);
  if (!resource || !env.AUTH_ISSUER) return null;
  return {
    resource,
    authorization_servers: [env.AUTH_ISSUER.replace(/\/$/, '')],
    scopes_supported: Object.keys(oauthScopes),
    bearer_methods_supported: ['header'],
    resource_name: 'Zine',
  };
}

/** The 401 challenge that sends an MCP client to the metadata above (RFC 9728). */
export function oauthChallenge(env: Env): string | null {
  const resource = mcpResource(env);
  if (!resource) return null;
  const metadata = new URL('/.well-known/oauth-protected-resource/mcp', resource).href;
  return `Bearer resource_metadata="${metadata}", scope="${Object.keys(oauthScopes).join(' ')}"`;
}

export function isOAuthAccessToken(token: string): boolean {
  if (token.startsWith('oat_')) return true;
  try {
    return decodeProtectedHeader(token).typ?.toLowerCase() === 'at+jwt';
  } catch {
    return false;
  }
}

function grant(scopes: readonly string[]): TokenScope[] {
  const granted = new Set<TokenScope>();
  for (const scope of scopes)
    if (scope in oauthScopes)
      for (const capability of oauthScopes[scope as keyof typeof oauthScopes])
        granted.add(capability);
  return [...granted].sort();
}

const invalid = () =>
  new ApiError(401, 'invalid_token', 'A valid, unexpired token for this API is required');

const clientId = z.string().regex(/^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/);
const verified = z.object({
  object: z.literal('clerk_idp_oauth_access_token'),
  subject: z.string().regex(/^user_[A-Za-z0-9]+$/),
  client_id: clientId,
  scopes: z.array(z.string().min(1).max(200)).max(100),
  aud: z.array(z.string()).min(1).max(10).optional(),
  revoked: z.literal(false),
  expired: z.literal(false),
  expiration: z.number().int().positive(),
});

// One MCP tool call re-authenticates for each internal REST request; a short per-isolate cache
// keeps that to one Clerk verification. Revocation takes effect within CACHE_SECONDS.
const CACHE_SECONDS = 60;
const cache = new Map<string, { principal: Principal; until: number }>();

async function verifyOpaque(token: string, env: Env, resource: string): Promise<Principal> {
  if (!/^oat_[A-Za-z0-9_-]{16,2048}$/.test(token)) throw invalid();
  const key = await digest(token);
  const hit = cache.get(key);
  if (hit && hit.until > Date.now() / 1000) return hit.principal;
  cache.delete(key);
  if (!env.CLERK_SECRET_KEY)
    throw new ApiError(503, 'auth_not_configured', 'OAuth token verification is not configured');
  let response: Response;
  try {
    response = await fetch(CLERK_VERIFY_URL, {
      method: 'POST',
      redirect: 'manual',
      signal: AbortSignal.timeout(5000),
      headers: {
        authorization: `Bearer ${env.CLERK_SECRET_KEY}`,
        'content-type': 'application/json',
      },
      body: JSON.stringify({ access_token: token }),
    });
  } catch {
    throw new ApiError(503, 'auth_unavailable', 'Sign-in verification is unavailable; retry');
  }
  if (response.status === 429 || response.status >= 500) {
    await response.body?.cancel();
    throw new ApiError(503, 'auth_unavailable', 'Sign-in verification is unavailable; retry');
  }
  if (!response.ok) {
    await response.body?.cancel();
    throw invalid();
  }
  const parsed = verified.safeParse(await response.json().catch(() => null));
  if (!parsed.success) throw invalid();
  const record = parsed.data;
  const now = Math.floor(Date.now() / 1000);
  if (!record.aud?.includes(resource) || record.expiration <= now) throw invalid();
  const principal: Principal = {
    userId: record.subject,
    contributor: `oauth:${record.client_id}`,
    scopes: grant(record.scopes),
  };
  if (cache.size > 1000) cache.clear();
  cache.set(key, { principal, until: Math.min(record.expiration, now + CACHE_SECONDS) });
  return principal;
}

const keysets = new Map<string, ReturnType<typeof createRemoteJWKSet>>();
async function verifyJwt(token: string, env: Env, resource: string): Promise<Principal> {
  const issuer = env.AUTH_ISSUER;
  const jwksUrl = env.AUTH_JWKS_URL ?? `${issuer.replace(/\/$/, '')}/.well-known/jwks.json`;
  let keys = keysets.get(jwksUrl);
  if (!keys) {
    keys = createRemoteJWKSet(new URL(jwksUrl));
    keysets.set(jwksUrl, keys);
  }
  let payload;
  try {
    ({ payload } = await jwtVerify(token, keys, {
      issuer,
      audience: resource,
      typ: 'at+jwt',
      algorithms: ['RS256', 'ES256'],
      requiredClaims: ['sub', 'exp', 'iat'],
    }));
  } catch {
    throw invalid();
  }
  if (
    typeof payload.sub !== 'string' ||
    !/^user_[A-Za-z0-9]+$/.test(payload.sub) ||
    !clientId.safeParse(payload.client_id).success ||
    payload.iat! > Date.now() / 1000 + 30
  )
    throw invalid();
  const scp = payload.scp;
  const scopes = Array.isArray(scp)
    ? scp.filter((s): s is string => typeof s === 'string')
    : typeof payload.scope === 'string'
      ? payload.scope.split(' ').filter(Boolean)
      : null;
  if (!scopes) throw invalid();
  return { userId: payload.sub, contributor: `oauth:${payload.client_id}`, scopes: grant(scopes) };
}

export async function verifyOAuthAccessToken(token: string, env: Env): Promise<Principal> {
  const resource = mcpResource(env);
  if (!resource || !env.AUTH_ISSUER) throw invalid();
  return token.startsWith('oat_')
    ? verifyOpaque(token, env, resource)
    : verifyJwt(token, env, resource);
}

/** Test seam: forget cached opaque verifications. */
export function clearOAuthCache() {
  cache.clear();
}

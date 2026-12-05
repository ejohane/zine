import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { Hono } from 'hono';
import { exportJWK, generateKeyPair, SignJWT, type JWTPayload } from 'jose';
import { authenticate } from '../src/auth';
import { app as api } from '../src/index';
import { ApiError } from '../src/lib';
import { CLERK_VERIFY_URL, clearOAuthCache } from '../src/oauth';
import type { AppEnv, Env } from '../src/types';

// Clerk OAuth access tokens as an MCP client (Claude) presents them after DCR + PKCE sign-in.
// JWTs are signed by an isolated local issuer; opaque tokens go to a stubbed Clerk verify API.
// This proves the resource-server rules, not a live Clerk grant.
const resource = 'https://api-next.myzine.app/mcp';

let keys: Awaited<ReturnType<typeof generateKeyPair>>;
let server: ReturnType<typeof createServer>;
let issuer: string;
beforeAll(async () => {
  keys = await generateKeyPair('RS256', { extractable: true });
  const jwk = { ...(await exportJWK(keys.publicKey)), kid: 'oauth-test', alg: 'RS256' };
  server = createServer((_req, res) => {
    res.setHeader('content-type', 'application/json');
    res.end(JSON.stringify({ keys: [jwk] }));
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  issuer = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
afterAll(() => new Promise<void>((resolve) => server.close(() => resolve())));
afterEach(() => {
  vi.unstubAllGlobals();
  clearOAuthCache();
});

const db = {
  prepare: () => ({ bind: () => ({ first: async () => null }) }),
} as unknown as D1Database;
function env(extra: Partial<Env> = {}): Env {
  return {
    DB: db,
    AUTH_ISSUER: issuer,
    AUTH_JWKS_URL: `${issuer}/jwks`,
    AUTH_AUDIENCE: '',
    AUTH_AUTHORIZED_PARTIES: 'https://api-next.myzine.app',
    MCP_RESOURCE: resource,
    CLERK_SECRET_KEY: 'sk_test_placeholder',
    ...extra,
  } as unknown as Env;
}

const app = new Hono<AppEnv>();
app.use('*', authenticate);
app.get('/whoami', (c) => c.json(c.get('principal')));
app.onError((error, c) =>
  error instanceof ApiError
    ? c.json({ code: error.code }, error.status as 401)
    : c.json({ code: String(error) }, 500)
);
async function call(token: string, environment = env()) {
  const response = await app.request(
    '/whoami',
    { headers: { authorization: `Bearer ${token}` } },
    environment
  );
  return { status: response.status, body: (await response.json()) as Record<string, unknown> };
}

async function jwt(claims: JWTPayload, options: { aud?: string; typ?: string } = {}) {
  return new SignJWT({ client_id: 'claudeClient123', scp: ['bookmarks:read'], ...claims })
    .setProtectedHeader({ alg: 'RS256', kid: 'oauth-test', typ: options.typ ?? 'at+jwt' })
    .setSubject(claims.sub ?? 'user_oauth')
    .setIssuer(issuer)
    .setAudience(options.aud ?? resource)
    .setIssuedAt()
    .setExpirationTime('5m')
    .sign(keys.privateKey);
}

describe('Clerk OAuth JWT access tokens', () => {
  it('maps bookmark scopes to REST capabilities and records the client', async () => {
    const { status, body } = await call(await jwt({}));
    expect(status).toBe(200);
    expect(body).toEqual({
      userId: 'user_oauth',
      contributor: 'oauth:claudeClient123',
      scopes: ['library:read', 'subscriptions:read'],
    });
    const write = await call(await jwt({ scp: ['bookmarks:read', 'bookmarks:write', 'email'] }));
    expect(write.body.scopes).toEqual([
      'library:read',
      'library:write',
      'subscriptions:read',
      'subscriptions:write',
    ]);
    const spaced = await call(await jwt({ scp: undefined, scope: 'bookmarks:write' }));
    expect(spaced.body.scopes).toEqual(['library:write', 'subscriptions:write']);
  });

  it('refuses another resource, a missing client, no scopes or OAuth turned off', async () => {
    expect((await call(await jwt({}, { aud: 'https://other.example/mcp' }))).status).toBe(401);
    expect((await call(await jwt({ client_id: undefined }))).status).toBe(401);
    expect((await call(await jwt({ scp: undefined }))).status).toBe(401);
    expect((await call(await jwt({ sub: 'someone' }))).status).toBe(401);
    expect((await call(await jwt({}), env({ MCP_RESOURCE: undefined }))).status).toBe(401);
  });

  it('never treats an OAuth token as a session or a session token as OAuth', async () => {
    // A session-shaped token typed at+jwt still needs the resource audience and a client.
    expect((await call(await jwt({ sid: 'sess_1', client_id: undefined }))).status).toBe(401);
    // An ordinary JWT with an OAuth audience is checked as a session token and refused.
    expect((await call(await jwt({}, { typ: 'JWT' }))).status).toBe(401);
  });
});

describe('Clerk opaque OAuth access tokens', () => {
  const token = 'oat_' + 'a'.repeat(32);
  const record = (extra: Record<string, unknown> = {}) => ({
    object: 'clerk_idp_oauth_access_token',
    subject: 'user_opaque',
    client_id: 'claudeClient123',
    scopes: ['bookmarks:read', 'bookmarks:write', 'offline_access'],
    aud: [resource],
    revoked: false,
    expired: false,
    expiration: Math.floor(Date.now() / 1000) + 600,
    ...extra,
  });
  function clerk(response: () => Response) {
    const fetch = vi.fn(async (url: string, init: RequestInit) => {
      expect(url).toBe(CLERK_VERIFY_URL);
      expect(new Headers(init.headers).get('authorization')).toBe('Bearer sk_test_placeholder');
      expect(JSON.parse(String(init.body))).toEqual({ access_token: token });
      return response();
    });
    vi.stubGlobal('fetch', fetch);
    return fetch;
  }

  it('accepts a verified token bound to this resource, verifying once per minute', async () => {
    const fetch = clerk(() => Response.json(record()));
    const first = await call(token);
    expect(first.status).toBe(200);
    expect(first.body).toMatchObject({
      userId: 'user_opaque',
      contributor: 'oauth:claudeClient123',
    });
    expect((await call(token)).status).toBe(200);
    expect(fetch).toHaveBeenCalledTimes(1);
  });

  it('refuses revoked, expired, other-resource and unrecognized tokens', async () => {
    for (const bad of [
      record({ revoked: true }),
      record({ expired: true }),
      record({ aud: ['https://other.example/mcp'] }),
      record({ aud: undefined }),
      record({ subject: 'org_1' }),
    ]) {
      clearOAuthCache();
      clerk(() => Response.json(bad));
      expect((await call(token)).status).toBe(401);
    }
    clerk(() => new Response('{}', { status: 404 }));
    expect((await call(token)).status).toBe(401);
  });

  it('fails closed with 503 when Clerk or the key is unavailable', async () => {
    clerk(() => new Response('', { status: 502 }));
    expect((await call(token)).status).toBe(503);
    expect((await call(token, env({ CLERK_SECRET_KEY: undefined }))).status).toBe(503);
  });
});

describe('MCP discovery', () => {
  it('publishes protected resource metadata naming Clerk', async () => {
    for (const path of [
      '/.well-known/oauth-protected-resource',
      '/.well-known/oauth-protected-resource/mcp',
    ]) {
      const response = await api.request(path, {}, env());
      expect(response.status).toBe(200);
      expect(await response.json()).toEqual({
        resource,
        authorization_servers: [issuer],
        scopes_supported: ['bookmarks:read', 'bookmarks:write'],
        bearer_methods_supported: ['header'],
        resource_name: 'Zine',
      });
    }
    const off = await api.request(
      '/.well-known/oauth-protected-resource/mcp',
      {},
      env({ MCP_RESOURCE: undefined })
    );
    expect(off.status).toBe(404);
  });

  it('answers an unauthenticated MCP request with a challenge that points at it', async () => {
    const response = await api.request('/mcp', { method: 'POST', body: '{}' }, env());
    expect(response.status).toBe(401);
    expect(response.headers.get('www-authenticate')).toBe(
      'Bearer resource_metadata="https://api-next.myzine.app/.well-known/oauth-protected-resource/mcp", scope="bookmarks:read bookmarks:write"'
    );
    const off = await api.request(
      '/mcp',
      { method: 'POST', body: '{}' },
      env({ MCP_RESOURCE: undefined })
    );
    expect(off.status).toBe(401);
    expect(off.headers.get('www-authenticate')).toBeNull();
  });
});

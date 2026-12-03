import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { Hono } from 'hono';
import { exportJWK, generateKeyPair, SignJWT, type JWTPayload } from 'jose';
import { authenticate, nativeAppContributor, sessionContributor } from '../src/auth';
import { ApiError } from '../src/lib';
import type { AppEnv, Env } from '../src/types';

// Clerk session tokens, as production verifies them (no audience configured). The browser's
// tokens name their origin in `azp`; the native iOS app's carry none. Signed by an isolated local
// issuer and checked against its JWKS over HTTP: this proves the rules, not Clerk login.
const web = 'https://api-next.myzine.app';

describe('sessionContributor', () => {
  const session = { sid: 'sess_1' };
  it('keeps browser tokens exactly as before: an allowed azp is the contributor', () => {
    expect(sessionContributor({ ...session, azp: web }, [web], false)).toBe(web);
    expect(sessionContributor({ ...session, azp: web }, [web], true)).toBe(web);
  });
  it('refuses a party that is not allowed, even with native sessions on', () => {
    for (const azp of ['https://evil.example', '', 42, null])
      for (const allowNative of [false, true])
        expect(() => sessionContributor({ ...session, azp }, [web], allowNative)).toThrow();
  });
  it('accepts a token with no azp only when native sessions are allowed', () => {
    expect(() => sessionContributor(session, [web], false)).toThrow();
    expect(sessionContributor(session, [web], true)).toBe(nativeAppContributor);
  });
  it('requires a session and no audience from every session token', () => {
    for (const allowNative of [false, true]) {
      expect(() => sessionContributor({}, [web], allowNative)).toThrow();
      expect(() => sessionContributor({ sid: '' }, [web], allowNative)).toThrow();
      expect(() => sessionContributor({ ...session, aud: 'x' }, [web], allowNative)).toThrow();
      expect(() =>
        sessionContributor({ ...session, azp: web, aud: ['x'] }, [web], allowNative)
      ).toThrow();
    }
  });
});

describe('Clerk session tokens through the auth middleware', () => {
  let keys: Awaited<ReturnType<typeof generateKeyPair>>;
  let server: ReturnType<typeof createServer>;
  let issuer: string;

  beforeAll(async () => {
    keys = await generateKeyPair('RS256', { extractable: true });
    const jwk = { ...(await exportJWK(keys.publicKey)), kid: 'session-test', alg: 'RS256' };
    server = createServer((_req, res) => {
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify({ keys: [jwk] }));
    });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    issuer = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  });
  afterAll(() => new Promise<void>((resolve) => server.close(() => resolve())));

  const app = new Hono<AppEnv>();
  app.use('*', authenticate);
  app.get('/whoami', (c) => c.json(c.get('principal')));
  app.onError((error, c) =>
    error instanceof ApiError
      ? c.json({ code: error.code }, error.status as 401)
      : c.json({ code: 'error' }, 500)
  );

  // No owner has a generation row; the middleware only reads it.
  const db = {
    prepare: () => ({ bind: () => ({ first: async () => null }) }),
  } as unknown as D1Database;

  function env(allowNative?: string): Env {
    return {
      DB: db,
      AUTH_ISSUER: issuer,
      AUTH_JWKS_URL: `${issuer}/jwks`,
      AUTH_AUDIENCE: '',
      AUTH_AUTHORIZED_PARTIES: web,
      ...(allowNative === undefined ? {} : { AUTH_ALLOW_NATIVE_SESSIONS: allowNative }),
    } as unknown as Env;
  }

  async function sign(claims: JWTPayload, audience?: string, key = keys.privateKey) {
    let jwt = new SignJWT(claims)
      .setProtectedHeader({ alg: 'RS256', kid: 'session-test' })
      .setSubject('user_session_test')
      .setIssuer(issuer)
      .setIssuedAt()
      .setExpirationTime('5m');
    if (audience) jwt = jwt.setAudience(audience);
    return jwt.sign(key);
  }

  async function call(token: string, environment: Env) {
    const response = await app.request(
      '/whoami',
      { headers: { authorization: `Bearer ${token}` } },
      environment
    );
    return { status: response.status, body: (await response.json()) as Record<string, unknown> };
  }

  it('accepts the web app as before, with or without native sessions', async () => {
    const token = await sign({ azp: web, sid: 'sess_web' });
    for (const flag of [undefined, 'false', 'true']) {
      const { status, body } = await call(token, env(flag));
      expect(status).toBe(200);
      expect(body).toMatchObject({ userId: 'user_session_test', contributor: web });
    }
  });

  it('accepts a native app token only when native sessions are on', async () => {
    const token = await sign({ sid: 'sess_native' });
    for (const flag of [undefined, 'false', 'TRUE', '1'])
      expect((await call(token, env(flag))).status).toBe(401);
    const { status, body } = await call(token, env('true'));
    expect(status).toBe(200);
    expect(body).toMatchObject({ userId: 'user_session_test', contributor: nativeAppContributor });
  });

  it('still refuses other parties, audiences, missing sessions and foreign signatures', async () => {
    const on = env('true');
    const refused = async (token: string) => (await call(token, on)).status;
    expect(await refused(await sign({ azp: 'https://evil.example', sid: 's' }))).toBe(401);
    expect(await refused(await sign({ sid: 's' }, 'another-service'))).toBe(401);
    expect(await refused(await sign({}))).toBe(401);
    const stranger = await generateKeyPair('RS256');
    expect(await refused(await sign({ sid: 's' }, undefined, stranger.privateKey))).toBe(401);
  });
});

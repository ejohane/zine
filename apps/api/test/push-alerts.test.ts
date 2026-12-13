import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { exportPKCS8, generateKeyPair, decodeProtectedHeader, decodeJwt } from 'jose';
import { responseContract } from '../src/openapi';
import { runtimeHarness } from '../scripts/runtime-harness';

const TOKEN_A = 'a'.repeat(64);
const TOKEN_GONE = 'b'.repeat(64);
const OWNER = 'alerts-owner';

describe('push notifications for alerts', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  const pushes: {
    url: string;
    headers: Record<string, string>;
    body: { aps: { alert: { title: string; body: string } }; link?: string };
  }[] = [];
  let request: (
    path: string,
    method?: string,
    body?: unknown,
    owner?: string,
    headers?: Record<string, string>
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
  ) => Promise<any>;

  beforeAll(async () => {
    const { privateKey } = await generateKeyPair('ES256', { extractable: true });
    runtime = await runtimeHarness({
      bindings: {
        APNS_KEY: await exportPKCS8(privateKey),
        APNS_KEY_ID: 'KEY1234567',
        APNS_TEAM_ID: 'TEAM123456',
        APNS_TOPIC: 'app.zine.native',
        CLOUDFLARE_ALERT_SECRET: 'cf-secret',
        OPS_ALERT_OWNER: OWNER,
      },
      outbound: async (req) => {
        const url = new URL(req.url);
        if (url.hostname.endsWith('push.apple.com')) {
          pushes.push({
            url: req.url,
            headers: Object.fromEntries(req.headers),
            body: await req.json(),
          });
          return url.pathname.endsWith(TOKEN_GONE)
            ? Response.json({ reason: 'Unregistered' }, { status: 410 })
            : new Response(null, { status: 200 });
        }
        return new Response('not found', { status: 404 });
      },
    });
    const tokens = new Map<string, string>();
    request = async (path, method = 'GET', body, owner = OWNER, headers = {}) => {
      if (!tokens.has(owner)) tokens.set(owner, await runtime.token(owner));
      const response = await runtime.mf.dispatchFetch(`http://localhost${path}`, {
        method,
        headers: {
          ...(path.startsWith('/hooks/') ? {} : { authorization: `Bearer ${tokens.get(owner)}` }),
          ...(body === undefined ? {} : { 'content-type': 'application/json' }),
          ...headers,
        },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      const text = await response.text();
      return { status: response.status, body: text ? JSON.parse(text) : null };
    };
  });
  afterAll(async () => runtime?.close());

  it('registers devices, moves a token between accounts and validates tokens', async () => {
    const first = await request('/v1/devices', 'POST', {
      token: TOKEN_A.toUpperCase(),
      environment: 'production',
      appVersion: '2026.12.13',
    });
    expect(first.status).toBe(200);
    expect(responseContract('POST', '/v1/devices', 200)!.safeParse(first.body).success).toBe(true);
    const again = await request('/v1/devices', 'POST', { token: TOKEN_A, environment: 'sandbox' });
    expect(again.body.id).toBe(first.body.id);
    expect(again.body.environment).toBe('sandbox');
    expect(
      (await request('/v1/devices', 'POST', { token: 'not-hex', environment: 'sandbox' })).status
    ).toBe(422);
    // Another account cannot delete it, and a token signed in elsewhere moves.
    expect(
      (await request(`/v1/devices/${first.body.id}`, 'DELETE', undefined, 'someone-else')).status
    ).toBe(404);
    await request(
      '/v1/devices',
      'POST',
      { token: TOKEN_A, environment: 'production' },
      'someone-else'
    );
    const row = await runtime.db
      .prepare('SELECT owner_id FROM devices WHERE token=?')
      .bind(TOKEN_A)
      .first<string>('owner_id');
    expect(row).toBe('someone-else');
    await request('/v1/devices', 'POST', { token: TOKEN_A, environment: 'production' });
    await request('/v1/devices', 'POST', { token: TOKEN_GONE, environment: 'sandbox' });
  });

  it('sends a signed test push and drops a token Apple says is gone', async () => {
    pushes.length = 0;
    const result = await request('/v1/devices/test', 'POST');
    expect(result.status).toBe(200);
    expect(result.body).toEqual({ sent: 1, failed: 0, removed: 1, configured: true });
    const sent = pushes.find((p) => p.url.endsWith(TOKEN_A))!;
    expect(sent.url).toBe(`https://api.push.apple.com/3/device/${TOKEN_A}`);
    expect(pushes.find((p) => p.url.endsWith(TOKEN_GONE))!.url).toContain(
      'api.sandbox.push.apple.com'
    );
    expect(sent.headers['apns-topic']).toBe('app.zine.native');
    expect(sent.headers['apns-push-type']).toBe('alert');
    const jwt = sent.headers.authorization.replace(/^bearer /, '');
    expect(decodeProtectedHeader(jwt)).toMatchObject({ alg: 'ES256', kid: 'KEY1234567' });
    expect(decodeJwt(jwt)).toMatchObject({ iss: 'TEAM123456' });
    expect(sent.body.link).toBe('zine://status');
    expect(
      await runtime.db
        .prepare('SELECT COUNT(*) AS n FROM devices WHERE token=?')
        .bind(TOKEN_GONE)
        .first<number>('n')
    ).toBe(0);
  });

  it('pushes once when an alert opens, not again while it stays open', async () => {
    // A Home edition from two days ago: the daily run stopped publishing.
    await runtime.db
      .prepare('INSERT INTO home_editions(owner_id,id,generated_at,sections_json) VALUES(?,?,?,?)')
      .bind(OWNER, 'hed_old', new Date(Date.now() - 48 * 36e5).toISOString(), '{"collections":[]}')
      .run();
    pushes.length = 0;
    const check = await request('/v1/ops/check', 'POST');
    expect(check.status).toBe(200);
    const opened = check.body.alerts
      .filter((a: { status: string }) => a.status === 'open')
      .map((a: { code: string }) => a.code);
    expect(opened).toContain('home_edition_stale');
    const titles = pushes.map((p) => p.body.aps.alert.title);
    expect(titles).toContain('No new Home edition');
    expect(
      pushes.find((p) => p.body.aps.alert.title === 'No new Home edition')!.headers[
        'apns-collapse-id'
      ]
    ).toBe('home_edition_stale');
    pushes.length = 0;
    await request('/v1/ops/check', 'POST');
    expect(pushes).toEqual([]);
  });

  it('turns a Cloudflare monitor webhook into an alert and a push, with the shared secret only', async () => {
    const body = {
      name: 'Zine API 5xx rate',
      text: '5xx above 2% for 15 minutes',
      alert_type: 'workers_observability_alert',
    };
    expect((await request('/hooks/cloudflare-alerts', 'POST', body)).status).toBe(401);
    expect(
      (
        await request('/hooks/cloudflare-alerts', 'POST', body, OWNER, {
          'cf-webhook-auth': 'wrong',
        })
      ).status
    ).toBe(401);
    pushes.length = 0;
    const ok = await request('/hooks/cloudflare-alerts', 'POST', body, OWNER, {
      'cf-webhook-auth': 'cf-secret',
    });
    expect(ok.status).toBe(200);
    expect(ok.body).toEqual({ received: true, pushed: 1 });
    expect(pushes[0].body.aps.alert).toEqual({
      title: 'Zine API 5xx rate',
      body: '5xx above 2% for 15 minutes',
    });
    let alerts = (await request('/v1/ops/check', 'POST')).body.alerts;
    expect(alerts.find((a: { code: string }) => a.code === 'cloudflare_monitor').status).toBe(
      'open'
    );
    // An hour after the last webhook the alert closes by itself.
    await runtime.db
      .prepare("UPDATE operational_alerts SET last_seen_at=? WHERE code='cloudflare_monitor'")
      .bind(new Date(Date.now() - 61 * 60000).toISOString())
      .run();
    alerts = (await request('/v1/ops/check', 'POST')).body.alerts;
    expect(alerts.find((a: { code: string }) => a.code === 'cloudflare_monitor').status).toBe(
      'resolved'
    );
  });
});

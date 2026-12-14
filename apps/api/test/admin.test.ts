import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { responseContract } from '../src/openapi';
import { requiredScope } from '../src/permissions';
import { runtimeHarness } from '../scripts/runtime-harness';

const ADMIN = 'admin-owner';
const FRIEND = 'friend-owner';

describe('admin usage across accounts', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  const clerkCalls: string[] = [];
  let request: (
    path: string,
    owner?: string,
    method?: string,
    body?: unknown
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
  ) => Promise<{ status: number; body: any; text: string; headers: Headers }>;

  beforeAll(async () => {
    runtime = await runtimeHarness({
      bindings: { ADMIN_OWNERS: ` ${ADMIN} , someone-else`, CLERK_SECRET_KEY: 'sk_test_admin' },
      outbound: async (req) => {
        const url = new URL(req.url);
        if (url.hostname === 'api.clerk.com' && url.pathname === '/v1/users') {
          clerkCalls.push(req.headers.get('authorization') ?? '');
          const ids = url.searchParams.getAll('user_id');
          return Response.json(
            ids
              .filter((id) => id === FRIEND)
              .map((id) => ({
                id,
                first_name: '<b>Ada</b>',
                last_name: 'Friend',
                primary_email_address_id: 'em_2',
                email_addresses: [
                  { id: 'em_1', email_address: 'old@example.com' },
                  { id: 'em_2', email_address: 'ada@example.com' },
                ],
                created_at: Date.parse('2026-12-10T12:00:00Z'),
                last_sign_in_at: Date.parse('2026-12-14T08:00:00Z'),
              }))
          );
        }
        return new Response('not found', { status: 404 });
      },
    });
    const tokens = new Map<string, string>();
    request = async (path, owner = ADMIN, method = 'GET', body) => {
      if (!tokens.has(owner)) tokens.set(owner, await runtime.token(owner));
      const response = await runtime.mf.dispatchFetch(`http://localhost${path}`, {
        method,
        headers: {
          ...(path.startsWith('/v1/') ? { authorization: `Bearer ${tokens.get(owner)}` } : {}),
          ...(body === undefined ? {} : { 'content-type': 'application/json' }),
        },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      const text = await response.text();
      let parsed = null;
      try {
        parsed = text ? JSON.parse(text) : null;
      } catch {
        parsed = null;
      }
      return { status: response.status, body: parsed, text, headers: response.headers as Headers };
    };
  });
  afterAll(async () => runtime?.close());

  it('tells the client whether the account is an admin', async () => {
    const admin = await request('/v1/me');
    expect(admin.body.admin).toBe(true);
    expect(responseContract('GET', '/v1/me', 200)!.safeParse(admin.body).success).toBe(true);
    expect((await request('/v1/me', FRIEND)).body.admin).toBe(false);
  });

  it('summarizes every account for an admin and hides it from everyone else', async () => {
    const save = async (owner: string, url: string) =>
      (await request('/v1/saves', owner, 'POST', { url })).body.item.id as string;
    const item = await save(FRIEND, 'https://example.com/admin-friend-a');
    await save(FRIEND, 'https://example.com/admin-friend-b');
    await request(`/v1/items/${item}/opened`, FRIEND, 'POST', { surface: 'home' });
    await request(`/v1/items/${item}/progress`, FRIEND, 'PATCH', { completed: true });
    await save(ADMIN, 'https://example.com/admin-own');

    const usage = await request('/v1/admin/usage?days=30');
    expect(usage.status).toBe(200);
    expect(responseContract('GET', '/v1/admin/usage', 200)!.safeParse(usage.body).success).toBe(
      true
    );
    expect(usage.body.profiles).toBe('clerk');
    expect(clerkCalls).toEqual(['Bearer sk_test_admin']);
    expect(usage.body.totals).toMatchObject({ users: 2, activeUsers: 2, opened: 1, finished: 1 });
    expect(usage.body.daily).toHaveLength(1);
    expect(usage.body.daily[0].activeUsers).toBe(2);
    const friend = usage.body.users.find((user: { id: string }) => user.id === FRIEND);
    expect(friend).toMatchObject({
      admin: false,
      name: '<b>Ada</b> Friend',
      email: 'ada@example.com',
      signedUpAt: '2026-12-10T12:00:00.000Z',
      period: { daysActive: 1, opened: 1, finished: 1, saved: 2 },
      library: { saved: 2, inbox: 0, subscriptions: 0 },
    });
    expect(friend.period.bySource.web).toBeGreaterThan(0);
    const own = usage.body.users.find((user: { id: string }) => user.id === ADMIN);
    expect(own).toMatchObject({ admin: true, name: null, email: null });

    const stats = await request(`/v1/admin/users/${FRIEND}/stats?days=7`);
    expect(stats.status).toBe(200);
    expect(responseContract('GET', '/v1/stats', 200)!.safeParse(stats.body).success).toBe(true);
    expect(stats.body.activity).toMatchObject({ opened: 1, finished: 1, saved: 2 });
    const status = await request(`/v1/admin/users/${FRIEND}/status`);
    expect(status.status).toBe(200);
    expect(responseContract('GET', '/v1/status', 200)!.safeParse(status.body).success).toBe(true);

    for (const path of [
      '/v1/admin/usage',
      `/v1/admin/users/${ADMIN}/stats`,
      `/v1/admin/users/${ADMIN}/status`,
      '/v1/stats',
      '/v1/status',
    ]) {
      const refused = await request(path, FRIEND);
      expect(refused.status, path).toBe(404);
      expect(refused.body.error.code).toBe('not_found');
    }
    expect((await request('/v1/stats')).status).toBe(200);
  });

  it('serves the admin page as a data-free shell', async () => {
    const page = await request('/admin');
    expect(page.status).toBe(200);
    expect(page.headers.get('cache-control')).toBe('no-store');
    expect(page.text).toContain('Zine admin');
    expect(page.text).toContain('/v1/admin/usage');
    expect(page.text).not.toContain('ada@example.com');
    expect(page.text).not.toContain(FRIEND);
  });

  it('lets tokens read admin routes only with read access', () => {
    expect(requiredScope('GET', '/v1/admin/usage')).toBe('library:read');
    expect(requiredScope('POST', '/v1/admin/usage')).toBe('unsupported');
  });
});

describe('admin usage without Clerk profiles', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  beforeAll(async () => {
    runtime = await runtimeHarness({ bindings: { ADMIN_OWNERS: ADMIN } });
  });
  afterAll(async () => runtime?.close());

  it('falls back to ids', async () => {
    const token = await runtime.token(ADMIN);
    const response = await runtime.mf.dispatchFetch('http://localhost/v1/admin/usage', {
      headers: { authorization: `Bearer ${token}` },
    });
    const body = (await response.json()) as { profiles: string; totals: { users: number } };
    expect(response.status).toBe(200);
    expect(body.profiles).toBe('unavailable');
    expect(body.totals.users).toBe(0);
  });
});

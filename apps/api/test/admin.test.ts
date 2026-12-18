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
      `/v1/admin/users/${ADMIN}/timeline`,
      '/v1/stats',
      '/v1/status',
    ]) {
      const refused = await request(path, FRIEND);
      expect(refused.status, path).toBe(404);
      expect(refused.body.error.code).toBe('not_found');
    }
    expect((await request('/v1/stats')).status).toBe(200);
  });

  it("shows an admin one account's sessions, first run, sources and problems", async () => {
    const item = (
      await request('/v1/saves', FRIEND, 'POST', { url: 'https://example.com/timeline-item' })
    ).body.item.id as string;
    const at = (minutesAgo: number) => new Date(Date.now() - minutesAgo * 60_000).toISOString();
    const sent = await request('/v1/activity', FRIEND, 'POST', {
      events: [
        {
          id: 'timeline-1',
          type: 'session_started',
          at: at(120),
          surface: 'home',
          props: { appVersion: '1.4', build: '2026121801', os: 'iOS 26.2', device: 'iPhone' },
        },
        {
          id: 'timeline-2',
          type: 'onboarding_step',
          at: at(119),
          props: { step: 'zine', action: 'viewed' },
        },
        {
          id: 'timeline-3',
          type: 'onboarding_step',
          at: at(118),
          props: { step: 'follow', action: 'viewed' },
        },
        {
          id: 'timeline-4',
          type: 'onboarding_step',
          at: at(117),
          props: { step: 'follow', action: 'skipped', podcasts: 0, channels: 2 },
        },
        { id: 'timeline-5', type: 'screen_viewed', at: at(116), props: { screen: 'home' } },
        { id: 'timeline-6', type: 'screen_viewed', at: at(115), props: { screen: 'inbox' } },
        {
          id: 'timeline-7',
          type: 'app_error',
          at: at(114),
          props: { kind: 'service', route: 'GET /v1/inbox', status: 500, code: 'internal' },
        },
        {
          id: 'timeline-8',
          type: 'app_backgrounded',
          at: at(110),
          props: { foregroundSeconds: 600 },
        },
        {
          id: 'timeline-9',
          type: 'app_diagnostic',
          at: at(2000),
          props: { kind: 'crash', build: '2026121801', detail: 'signal 11' },
        },
        { id: 'timeline-10', type: 'session_started', at: at(30), surface: 'inbox' },
        { id: 'timeline-11', type: 'screen_viewed', at: at(29), props: { screen: 'inbox' } },
        {
          id: 'timeline-12',
          type: 'item_shown',
          at: at(28),
          itemId: item,
          surface: 'inbox',
          props: { position: 0 },
        },
      ],
    });
    expect(sent.status).toBe(200);
    expect(sent.body.accepted).toBe(12);

    const timeline = await request(`/v1/admin/users/${FRIEND}/timeline?days=7`);
    expect(timeline.status).toBe(200);
    expect(
      responseContract('GET', '/v1/admin/users/{owner}/timeline', 200)!.safeParse(timeline.body)
        .success
    ).toBe(true);
    const body = timeline.body;
    expect(body.app).toMatchObject({ version: '1.4', os: 'iOS 26.2', device: 'iPhone' });
    expect(body.onboarding.steps.map((step: { step: string }) => step.step)).toEqual([
      'zine',
      'follow',
    ]);
    expect(body.onboarding.ended).toMatchObject({ action: 'skipped', step: 'follow' });
    expect(body.problems).toMatchObject({ crashes: 1, hangs: 0, errors: 1 });
    expect(body.problems.recent[0].type).toBe('app_error');
    // The latest app session first; saves and opens from the web earlier are sessions of their own.
    const appSessions = body.sessions.filter(
      (session: { events: { type: string }[] }) => session.events[0]?.type === 'session_started'
    );
    expect(appSessions).toHaveLength(2);
    expect(appSessions[0]).toMatchObject({ screens: ['inbox'], counts: { shown: 1 } });
    expect(appSessions[0].events.at(-1).item).toMatchObject({ type: expect.any(String) });
    expect(appSessions[1]).toMatchObject({
      appVersion: '1.4',
      screens: ['home', 'inbox'],
      seconds: 600,
      counts: { errors: 1 },
    });
    expect(
      body.sessions.flatMap((session: { events: { type: string }[] }) =>
        session.events.map((event) => event.type)
      )
    ).not.toContain('app_diagnostic');

    const usage = await request('/v1/admin/usage?days=7');
    const friend = usage.body.users.find((user: { id: string }) => user.id === FRIEND);
    expect(friend.period).toMatchObject({ errors: 1, crashes: 1, hangs: 0 });
    expect(friend.app).toMatchObject({ version: '1.4', device: 'iPhone' });
    expect(responseContract('GET', '/v1/admin/usage', 200)!.safeParse(usage.body).success).toBe(
      true
    );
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

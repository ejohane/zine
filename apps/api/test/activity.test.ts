import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { responseContract } from '../src/openapi';
import { activitySource } from '../src/activity';
import { runtimeHarness } from '../scripts/runtime-harness';

type Row = {
  id: string;
  type: string;
  item_id: string | null;
  surface: string | null;
  source: string;
  props_json: string;
  occurred_at: string;
};

describe('usage history (activity)', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  let request: (path: string, method?: string, body?: unknown, owner?: string) => Promise<any>;
  const rows = async (owner: string, type?: string) =>
    (
      await runtime.db
        .prepare(
          `SELECT * FROM activity WHERE owner_id=? ${type ? 'AND type=?' : ''} ORDER BY occurred_at,id`
        )
        .bind(...(type ? [owner, type] : [owner]))
        .all<Row>()
    ).results;
  const save = async (url: string, owner = 'activity-owner') =>
    (await request('/v1/saves', 'POST', { url }, owner)).body.item.id as string;

  beforeAll(async () => {
    runtime = await runtimeHarness({ bindings: { ADMIN_OWNERS: 'activity-stats' } });
    const tokens = new Map<string, string>();
    request = async (path, method = 'GET', body, owner = 'activity-owner') => {
      if (!tokens.has(owner)) tokens.set(owner, await runtime.token(owner));
      const response = await runtime.mf.dispatchFetch(`http://localhost${path}`, {
        method,
        headers: {
          authorization: `Bearer ${tokens.get(owner)}`,
          ...(body === undefined ? {} : { 'content-type': 'application/json' }),
        },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      const text = await response.text();
      return { status: response.status, body: text ? JSON.parse(text) : null };
    };
  });
  afterAll(async () => runtime?.close());

  it('names the source by credential', () => {
    expect(activitySource('native-app')).toBe('app');
    expect(activitySource('oauth:claude')).toBe('mcp');
    expect(activitySource('api-token:tok_1')).toBe('token');
    expect(activitySource('library-verification')).toBe('web');
  });

  it('records app events once, ignores foreign items and refuses malformed batches', async () => {
    const owner = 'activity-batch';
    const mine = await save('https://example.com/activity-mine', owner);
    const theirs = await save('https://example.com/activity-theirs', 'activity-other');
    const batch = {
      events: [
        {
          id: 'evt-session-0001',
          type: 'session_started',
          at: '2026-12-13T10:00:00Z',
          surface: 'home',
        },
        {
          id: 'evt-shown-00001',
          type: 'item_shown',
          at: '2026-12-13T10:00:01Z',
          itemId: mine,
          surface: 'home',
          props: { section: 'Just saved', position: 2 },
        },
        { id: 'evt-shown-00002', type: 'item_shown', at: '2026-12-13T10:00:02Z', itemId: theirs },
        {
          id: 'evt-search-0001',
          type: 'search_run',
          at: '2026-12-13T10:01:00Z',
          props: { mode: 'hybrid', results: 4 },
        },
      ],
    };
    const first = await request('/v1/activity', 'POST', batch, owner);
    expect(first.status).toBe(200);
    expect(first.body).toEqual({ accepted: 3, ignored: 1 });
    expect(responseContract('POST', '/v1/activity', 200)!.safeParse(first.body).success).toBe(true);
    // A retry of the same batch changes nothing.
    expect((await request('/v1/activity', 'POST', batch, owner)).body).toEqual({
      accepted: 0,
      ignored: 4,
    });
    const recorded = await rows(owner);
    expect(recorded.map((row) => row.type).filter((type) => type !== 'item_saved')).toEqual([
      'session_started',
      'item_shown',
      'search_run',
    ]);
    const shown = recorded.find((row) => row.type === 'item_shown')!;
    expect(shown).toMatchObject({ item_id: mine, surface: 'home', source: 'web' });
    expect(JSON.parse(shown.props_json)).toEqual({ section: 'Just saved', position: 2 });
    expect(await rows('activity-other', 'item_shown')).toEqual([]);

    for (const events of [
      [{ id: 'evt-noitem-001', type: 'item_shown', at: '2026-12-13T10:00:00Z' }],
      [{ id: 'evt-badtype-01', type: 'item_opened', at: '2026-12-13T10:00:00Z' }],
      [{ id: 'short', type: 'session_started', at: '2026-12-13T10:00:00Z' }],
      [
        {
          id: 'evt-longprop-1',
          type: 'session_started',
          at: '2026-12-13T10:00:00Z',
          props: { note: 'x'.repeat(81) },
        },
      ],
    ])
      expect((await request('/v1/activity', 'POST', { events }, owner)).status).toBe(422);
  });

  it('counts an open sent late once, at the time it happened', async () => {
    const owner = 'activity-late-open';
    const saved = await request('/v1/saves', 'POST', { url: 'https://example.com/late' }, owner);
    const item = saved.body.item.id;
    const body = {
      surface: 'widget',
      destination: 'platform',
      openedAt: '2026-12-13T10:00:00+01:00',
      openId: 'late-open-0001',
    };
    for (let sent = 0; sent < 2; sent++) {
      const opened = await request(`/v1/items/${item}/opened`, 'POST', body, owner);
      expect(opened.status).toBe(200);
      expect(opened.body.openedAt).toBe('2026-12-13T09:00:00.000Z');
    }
    const recorded = await rows(owner, 'item_opened');
    expect(recorded).toHaveLength(1);
    expect(recorded[0]).toMatchObject({
      surface: 'widget',
      occurred_at: '2026-12-13T09:00:00.000Z',
    });
    expect(JSON.parse(recorded[0].props_json)).toEqual({ destination: 'platform' });

    // A later open stays the latest when an older one arrives after it.
    const latest = await request(`/v1/items/${item}/opened`, 'POST', undefined, owner);
    const late = await request(
      `/v1/items/${item}/opened`,
      'POST',
      { ...body, openId: 'late-open-0002' },
      owner
    );
    expect(late.body.openedAt).toBe(latest.body.openedAt);
    expect(
      (await request(`/v1/items/${item}/opened`, 'POST', { openedAt: 'yesterday' }, owner)).status
    ).toBe(422);
  });

  it('does not believe a clock far in the future', async () => {
    const owner = 'activity-clock';
    await request(
      '/v1/activity',
      'POST',
      { events: [{ id: 'evt-future-001', type: 'session_started', at: '2099-01-01T00:00:00Z' }] },
      owner
    );
    const [row] = await rows(owner);
    expect(Date.parse(row.occurred_at)).toBeLessThan(Date.now() + 60_000);
  });

  it('records saves, opens with their context, triage, archives and finishes', async () => {
    const owner = 'activity-flow';
    const item = await save('https://example.com/activity-flow', owner);
    expect(
      (
        await request(
          `/v1/items/${item}/opened`,
          'POST',
          { surface: 'home', section: 'Recently opened', position: 0, destination: 'reader' },
          owner
        )
      ).status
    ).toBe(200);
    // Older apps send no body.
    expect((await request(`/v1/items/${item}/opened`, 'POST', undefined, owner)).status).toBe(200);
    await request(`/v1/items/${item}`, 'PATCH', { archived: true }, owner);
    await request(`/v1/items/${item}`, 'PATCH', { archived: false }, owner);
    await request(
      `/v1/items/${item}/progress`,
      'PATCH',
      { position: 0.5, unit: 'fraction' },
      owner
    );
    await request(`/v1/items/${item}/progress`, 'PATCH', { completed: true }, owner);
    // Marking it finished again is not a second finish.
    await request(`/v1/items/${item}/progress`, 'PATCH', { completed: true }, owner);

    const recorded = await rows(owner);
    expect(recorded.map((row) => row.type)).toEqual([
      'item_saved',
      'item_opened',
      'item_opened',
      'item_archived',
      'item_unarchived',
      'item_finished',
    ]);
    expect(JSON.parse(recorded[0].props_json)).toEqual({ outcome: 'created', fromInbox: false });
    expect(recorded[1]).toMatchObject({ surface: 'home', item_id: item });
    expect(JSON.parse(recorded[1].props_json)).toEqual({
      section: 'Recently opened',
      position: 0,
      destination: 'reader',
    });
    expect(JSON.parse(recorded[2].props_json)).toEqual({});
    expect(JSON.parse(recorded[5].props_json)).toEqual({ daysFromSave: 0 });
    expect(new Set(recorded.map((row) => row.source))).toEqual(new Set(['web']));

    // The export carries the history; deleting the item deletes it.
    const exported = await request('/v1/export/activity?limit=10', 'GET', undefined, owner);
    expect(exported.status).toBe(200);
    expect(exported.body.records).toHaveLength(6);
    expect(exported.body.records[0]).not.toHaveProperty('owner_id');
    expect((await request(`/v1/items/${item}`, 'DELETE', undefined, owner)).status).toBe(204);
    expect(await rows(owner)).toEqual([]);
  });

  it('records an Inbox decision with how long the item waited', async () => {
    const owner = 'activity-inbox';
    const item = await save('https://example.com/activity-inbox', owner);
    // Put it back in the Inbox, as a subscription delivery would have left it.
    await runtime.db
      .prepare("UPDATE personal_items SET status='received',saved_at=NULL,created_at=? WHERE id=?")
      .bind(new Date(Date.now() - 5 * 36e5).toISOString(), item)
      .run();
    await request(`/v1/items/${item}`, 'PATCH', { status: 'dismissed' }, owner);
    const [triaged] = await rows(owner, 'inbox_triaged');
    expect(JSON.parse(triaged.props_json)).toEqual({ action: 'dismissed', hoursInInbox: 5 });
  });
  it('summarizes usage and status for the owner only', async () => {
    const owner = 'activity-stats';
    const a = await save('https://example.com/stats-a', owner);
    const b = await save('https://example.com/stats-b', owner);
    await request(
      `/v1/items/${a}/opened`,
      'POST',
      { surface: 'home', section: 'Just saved' },
      owner
    );
    await request(
      `/v1/items/${b}/opened`,
      'POST',
      { surface: 'home', section: 'Just saved' },
      owner
    );
    await request(`/v1/items/${a}/progress`, 'PATCH', { completed: true }, owner);
    await request(
      '/v1/activity',
      'POST',
      {
        events: [
          { id: 'stats-session-1', type: 'session_started', at: new Date().toISOString() },
          {
            id: 'stats-search-01',
            type: 'search_run',
            at: new Date().toISOString(),
            props: { mode: 'keyword', results: 2 },
          },
        ],
      },
      owner
    );
    // Someone else's activity never counts.
    await save('https://example.com/stats-other', 'activity-stats-other');

    const stats = await request('/v1/stats?days=7', 'GET', undefined, owner);
    expect(stats.status).toBe(200);
    expect(responseContract('GET', '/v1/stats', 200)!.safeParse(stats.body).success).toBe(true);
    expect(stats.body.activity).toMatchObject({
      daysActive: 1,
      sessions: 1,
      opened: 2,
      openedItems: 2,
      finished: 1,
      saved: 2,
      searches: 1,
    });
    expect(stats.body.backlog).toMatchObject({ open: 1, saved: 2, finished: 1, change: 1 });
    expect(stats.body.home.opensBySection).toEqual([
      { surface: 'home', section: 'Just saved', opened: 2 },
    ]);
    expect(stats.body.daily).toHaveLength(1);
    expect((await request('/v1/stats?days=0', 'GET', undefined, owner)).status).toBe(422);

    const status = await request('/v1/status', 'GET', undefined, owner);
    expect(status.status).toBe(200);
    expect(responseContract('GET', '/v1/status', 200)!.safeParse(status.body).success).toBe(true);
    expect(status.body.push).toEqual({ devices: 0, configured: false });

    // Stats and status are admin-only: everyone else gets not found.
    expect((await request('/v1/stats', 'GET', undefined, 'activity-stats-other')).status).toBe(404);
    expect((await request('/v1/status', 'GET', undefined, 'activity-stats-other')).status).toBe(
      404
    );
  });
});

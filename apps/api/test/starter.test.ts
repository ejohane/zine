import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { starterEntries, syncSubscription, type SubscriptionRow } from '../src/subscriptions';
import { getItem } from '../src/items';
import type { homeCandidates } from '../src/home';
import { getHome } from '../src/home';
import { listItems, filterSchema } from '../src/query';
import { saveOpenedStarter } from '../src/opens';
import {
  fallbackStarterDraft,
  localTime,
  namesLine,
  runStarterEditions,
  runStarterPushes,
  starterPushMessage,
} from '../src/starter';
import type { Editor } from '../src/home-daily';
import { id, now, stmt } from '../src/lib';
import type { FeedEntry } from '../src/providers/feed';
import type { Env } from '../src/types';

const DAY = 86_400_000;
const ago = (ms: number) => new Date(Date.now() - ms).toISOString();
const entry = (publishedAt: string, extra: Partial<FeedEntry> = {}): FeedEntry => ({
  id: crypto.randomUUID(),
  url: `https://example.com/${crypto.randomUUID()}`,
  title: 'Episode',
  kind: 'podcast_episode',
  publishedAt,
  enclosures: [],
  transcripts: [],
  ...extra,
});

describe('starter edition for new readers', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;

  beforeAll(async () => {
    runtime = await runtimeHarness();
    env = {
      DB: runtime.db as unknown as D1Database,
      ARTIFACTS: (await runtime.mf.getR2Bucket('ARTIFACTS')) as unknown as R2Bucket,
      JOBS: { send: async () => undefined } as unknown as Queue,
      ENVIRONMENT: 'test',
      AUTH_ISSUER: 'test',
      AUTH_AUDIENCE: 'test',
      ALLOWED_ORIGINS: '',
      EMBEDDING_MODEL: '',
    } as Env;
  });
  afterAll(async () => runtime?.close());

  async function subscription(owner: string) {
    const subscriptionId = id('sub');
    const sourceId = id('src');
    const routeId = id('route');
    const timestamp = now();
    await env.DB.batch([
      stmt(
        env.DB,
        'INSERT INTO sources(id,owner_id,identity_key,platform,url,created_at) VALUES(?,?,?,?,?,?)',
        sourceId,
        owner,
        sourceId,
        'rss',
        'https://example.com/feed',
        timestamp
      ),
      stmt(
        env.DB,
        'INSERT INTO source_routes(id,source_id,url,kind) VALUES(?,?,?,?)',
        routeId,
        sourceId,
        'https://example.com/feed',
        'feed'
      ),
      stmt(
        env.DB,
        "INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) VALUES(?,?,?,?,0,'{}','active',?,?,?)",
        subscriptionId,
        owner,
        sourceId,
        routeId,
        timestamp,
        timestamp,
        timestamp
      ),
    ]);
    return (await stmt(
      env.DB,
      'SELECT * FROM subscriptions WHERE id=?',
      subscriptionId
    ).first<SubscriptionRow>())!;
  }

  /** A back catalog: eight recent episodes, one too old, one clip and one short. */
  function backCatalog() {
    const recent = Array.from({ length: 8 }, (_, index) => entry(ago((index + 1) * DAY)));
    return {
      recent,
      all: [
        ...recent,
        entry(ago(90 * DAY)),
        entry(ago(0.5 * DAY), { durationSeconds: 45 }),
        entry(ago(0.6 * DAY), { kind: 'short_video' }),
      ],
    };
  }

  async function follow(owner: string) {
    const sub = await subscription(owner);
    const catalog = backCatalog();
    const load: Parameters<typeof syncSubscription>[3] = async () => ({
      title: 'source',
      url: 'https://example.com/feed',
      entries: catalog.all,
      newestFirst: true,
    });
    const result = await syncSubscription(env, sub.id, owner, load);
    return { sub, catalog, result };
  }

  async function items(owner: string) {
    const rows = await env.DB.prepare(
      'SELECT p.id,p.status,p.starter,c.canonical_url AS url FROM personal_items p JOIN content_items c ON c.id=p.content_id WHERE p.owner_id=?'
    )
      .bind(owner)
      .all<{ id: string; status: string; starter: number; url: string }>();
    return rows.results;
  }

  async function saveMany(owner: string, count: number) {
    const token = await runtime.token(owner);
    for (let index = 0; index < count; index++) {
      const response = await runtime.mf.dispatchFetch('http://localhost/v1/saves', {
        method: 'POST',
        headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        body: JSON.stringify({ url: `https://example.com/${owner}-${index}` }),
      });
      expect(response.status).toBe(201);
    }
  }

  it('picks recent, full-length entries, newest first, one spare for the Inbox arrival', () => {
    const { recent, all } = backCatalog();
    const picked = starterEntries(all, now());
    expect(picked.map((item) => item.id)).toEqual(recent.slice(0, 6).map((item) => item.id));
  });

  it('takes five back-catalog items on a new reader’s first sync and keeps them out of Inbox', async () => {
    const owner = 'starter-reader';
    const { catalog, result } = await follow(owner);
    // Only the Inbox arrival counts as received.
    expect(result).toMatchObject({ received: 1, status: 'active' });
    const rows = await items(owner);
    const inbox = rows.filter((row) => !row.starter);
    const starters = rows.filter((row) => row.starter);
    // The first arrival is the newest entry the subscription takes (here the clip); starter
    // items skip clips, shorts and anything older than 60 days.
    expect(inbox.map((row) => row.url)).toEqual([catalog.all[9].url]);
    expect(starters.map((row) => row.url).sort()).toEqual(
      catalog.recent
        .slice(0, 5)
        .map((item) => item.url)
        .sort()
    );
    expect(starters.every((row) => row.status === 'received')).toBe(true);
    const listed = await listItems(env, owner, filterSchema.parse({ status: 'received' }));
    expect(listed.items.map((item) => item.id)).toEqual([inbox[0].id]);
    const checked = await env.DB.prepare(
      'SELECT starter_checked_at FROM subscriptions WHERE owner_id=?'
    )
      .bind(owner)
      .first<{ starter_checked_at: string | null }>();
    expect(checked?.starter_checked_at).toBeTruthy();
  });

  it('gives a reader with 8 open saves no starter items', async () => {
    const owner = 'starter-established';
    await saveMany(owner, 8);
    await follow(owner);
    const rows = await items(owner);
    expect(rows.filter((row) => row.starter)).toHaveLength(0);
    expect(rows.filter((row) => row.status === 'received')).toHaveLength(1);
  });

  it('builds a starter edition from waiting items, then waits for something new', async () => {
    const owner = 'starter-reader';
    let seen = 0;
    const editor: Editor = async (candidates) => {
      seen = candidates.items.length;
      expect(candidates.items.every((item) => item.waiting)).toBe(true);
      return {
        model: 'test-model',
        answer: {
          publish: true,
          leadBeforeRecent: false,
          collections: [
            { title: 'Start here', itemIds: candidates.items.slice(0, 4).map((i) => i.id) },
            {
              title: 'More episodes from the feed',
              itemIds: candidates.items.slice(4).map((i) => i.id),
            },
          ],
        },
      };
    };
    const run = await runStarterEditions(env, editor, new Date());
    expect(run.outcomes).toMatchObject({ published: 1 });
    expect(seen).toBe(6);
    const home = await getHome(env, owner);
    const collections = home.sections.filter((section) => section.kind === 'collection');
    expect(collections.map((section) => section.title)).toEqual([
      'Start here',
      'More episodes from the feed',
    ]);
    expect(collections[0].cards.every((card) => card.status === 'received')).toBe(true);
    // Inbox still counts only the arrival.
    expect(home.counts.inbox).toBe(1);
    const again = await runStarterEditions(env, editor, new Date(Date.now() + 20 * 60_000));
    expect(again.built).toBe(0);
  });

  it('falls back to one collection per creator without an editor', () => {
    const candidates = {
      items: [
        { id: 'itm_1', creator: 'A', platform: 'rss', hasImage: true },
        { id: 'itm_2', creator: 'B', platform: 'rss', hasImage: false },
        { id: 'itm_3', creator: 'A', platform: 'rss', hasImage: true },
        { id: 'itm_4', creator: 'A', platform: 'rss', hasImage: false },
        { id: 'itm_5', creator: 'B', platform: 'rss', hasImage: true },
      ],
    } as unknown as Awaited<ReturnType<typeof homeCandidates>>;
    expect(fallbackStarterDraft(candidates)?.collections).toEqual([
      { title: 'Start here', itemIds: ['itm_1', 'itm_5', 'itm_2', 'itm_3'] },
    ]);
  });

  it('builds with the fallback when the editor fails', async () => {
    const owner = 'starter-fallback';
    await follow(owner);
    const failing: Editor = async () => {
      throw new Error('overloaded');
    };
    await runStarterEditions(env, failing, new Date());
    const home = await getHome(env, owner);
    expect(home.sections.find((section) => section.kind === 'collection')?.title).toBe(
      'Start here'
    );
  });

  it('saves a starter item the reader opens, and leaves Inbox items alone', async () => {
    const owner = 'starter-reader';
    const rows = await items(owner);
    const starter = rows.find((row) => row.starter)!;
    const inbox = rows.find((row) => !row.starter)!;
    await saveOpenedStarter(env, owner, starter.id, 'app');
    await saveOpenedStarter(env, owner, inbox.id, 'app');
    expect((await getItem(env, owner, starter.id)).status).toBe('saved');
    expect((await getItem(env, owner, inbox.id)).status).toBe('received');
  });

  it('reads local time in the device time zone', () => {
    const at = new Date('2026-12-19T14:30:00Z');
    expect(localTime(at, 'America/Chicago')).toEqual({
      date: '2026-12-19',
      hour: 8,
      weekday: 'Saturday',
    });
    expect(localTime(at, 'Not/AZone')).toBeNull();
    expect(namesLine(['A'])).toBe('A');
    expect(namesLine(['A', 'B'])).toBe('A and B');
    expect(namesLine(['A', 'B', 'C', 'D'])).toBe('A, B and 2 more');
  });

  it('words the morning push from what is new', () => {
    const candidates = {
      items: [
        {
          id: 'itm_1',
          creator: 'The Pragmatic Engineer',
          title: 'Railway',
          publishedAt: '2026-12-19T03:00:00Z',
        },
        { id: 'itm_2', creator: 'Boundary', title: 'Evals', publishedAt: '2026-12-18T23:00:00Z' },
        { id: 'itm_3', creator: 'Mastra', title: 'Memory', publishedAt: '2026-12-10T00:00:00Z' },
      ],
      edition: { collections: [{ itemIds: ['itm_3'] }] },
    } as unknown as Awaited<ReturnType<typeof homeCandidates>>;
    expect(starterPushMessage(candidates, 'Saturday', '2026-12-18T15:00:00Z', false)).toEqual({
      title: 'Your Saturday edition',
      body: 'New from The Pragmatic Engineer and Boundary, plus 3 picks from the 3 sources you follow.',
      link: 'zine://home',
      collapseId: 'starter-edition',
    });
    expect(starterPushMessage(candidates, 'Tuesday', '2026-12-22T15:00:00Z', true).body).toBe(
      'Memory, from Mastra. Plus 2 more picks on Home.'
    );
  });

  it('pushes once on the first local morning, then on day 5 only if nothing was opened', async () => {
    const owner = 'starter-fallback';
    await env.DB.batch([
      stmt(
        env.DB,
        "INSERT INTO devices(id,owner_id,token,environment,created_at,updated_at,time_zone) VALUES(?,?,?,'production',?,?,?)",
        id('dev'),
        owner,
        'ab'.repeat(32),
        now(),
        now(),
        'America/Chicago'
      ),
      // Built the evening before, Chicago time.
      stmt(
        env.DB,
        'UPDATE starter_editions SET first_built_at=? WHERE owner_id=?',
        '2026-12-19T01:00:00.000Z',
        owner
      ),
    ]);
    const pushes = async () =>
      (await env.DB.prepare('SELECT pushes FROM starter_editions WHERE owner_id=?')
        .bind(owner)
        .first<{ pushes: number }>())!.pushes;
    // 7 AM in Chicago: too early.
    await runStarterPushes(env, null, new Date('2026-12-19T13:10:00Z'));
    expect(await pushes()).toBe(0);
    await runStarterPushes(env, null, new Date('2026-12-19T14:10:00Z'));
    expect(await pushes()).toBe(1);
    // Same morning again: nothing.
    await runStarterPushes(env, null, new Date('2026-12-19T14:40:00Z'));
    expect(await pushes()).toBe(1);
    // Day 3: not yet the last one.
    await runStarterPushes(env, null, new Date('2026-12-21T14:10:00Z'));
    expect(await pushes()).toBe(1);
    // Day 5 at 8: the last one, since nothing was opened.
    await runStarterPushes(env, null, new Date('2026-12-23T14:10:00Z'));
    expect(await pushes()).toBe(2);
    await runStarterPushes(env, null, new Date('2026-12-24T14:10:00Z'));
    expect(await pushes()).toBe(2);
    const sent = await env.DB.prepare(
      "SELECT COUNT(*) AS n FROM activity WHERE owner_id=? AND type='push_sent'"
    )
      .bind(owner)
      .first<{ n: number }>();
    expect(sent?.n).toBe(2);
  });
});

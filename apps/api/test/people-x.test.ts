import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { save, saveSchema } from '../src/items';
import { responseContract } from '../src/openapi';
import type { Person } from '../src/people-derive';
import { fetchPeoplePosts, personPosts, postedLately } from '../src/people-posts';
import { archivedPosts, syncXArchive, xPostsFor, type ArchiveFetcher } from '../src/people-x';
import type { Env } from '../src/types';

const LONG =
  'The thing I keep coming back to: great founders read biographies because history is the cheapest teacher there is.';
const DAY = 86_400_000;

function archived(
  id: string,
  fields: { at: number; seen: number; kind?: string; handle?: string; text?: string } & Record<
    string,
    unknown
  >
) {
  const { at, seen, kind = 'POST', handle = 'DavidSenra', text = LONG, ...rest } = fields;
  return {
    tweetId: id,
    url: `https://x.com/${handle}/status/${id}`,
    text,
    publishedAt: new Date(at).toISOString(),
    kind,
    author: { username: handle, name: 'David Senra' },
    media: [],
    links: [],
    lastSeenAt: new Date(seen).toISOString(),
    ...rest,
  };
}

describe('X posts from the archive: reading', () => {
  it('keeps own posts and quotes worth showing, never replies, with their shared link', () => {
    const at = Date.UTC(2026, 11, 19, 12);
    const posts = archivedPosts({
      posts: [
        archived('1', { at, seen: at }),
        archived('2', { at, seen: at, kind: 'REPLY' }),
        archived('3', { at, seen: at, text: 'lol' }),
        archived('4', {
          at,
          seen: at,
          text: 'Worth your time',
          links: [
            { url: 'https://t.co/abc', source: 'TEXT' },
            {
              url: 'https://www.founderspodcast.com/episodes/400',
              source: 'CARD',
              card: { title: 'Episode 400', domain: 'founderspodcast.com' },
            },
          ],
        }),
        archived('5', { at, seen: at, kind: 'QUOTE', text: 'This.' }),
        archived('6', { at, seen: at, text: 'Look', media: [{ type: 'photo' }] }),
        archived('bad', { at, seen: at }),
      ],
    });
    expect(posts.map((post) => post.postId)).toEqual(['1', '4', '5', '6']);
    expect(posts[0]).toMatchObject({
      handle: 'davidsenra',
      url: 'https://x.com/DavidSenra/status/1',
      kind: 'post',
      link: null,
    });
    expect(posts[1].link).toEqual({
      url: 'https://www.founderspodcast.com/episodes/400',
      title: 'Episode 400',
      image: null,
      domain: 'founderspodcast.com',
    });
  });

  it('shows them only to the owners listed', () => {
    const env = { X_POSTS_OWNERS: 'user_a, user_b' } as unknown as Env;
    expect(xPostsFor(env, 'user_b')).toBe(true);
    expect(xPostsFor(env, 'user_c')).toBe(false);
    expect(xPostsFor({} as Env, 'user_a')).toBe(false);
  });
});

describe('X posts from the archive: stored and served', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;
  const OWNER = { userId: 'x-owner', contributor: 'fixture' };
  let sequence = 0;

  async function sql(query: string, ...params: unknown[]) {
    await runtime.db
      .prepare(query)
      .bind(...params)
      .run();
  }
  async function item(url: string, fields: Record<string, unknown>) {
    const saved = await save(env, OWNER, saveSchema.parse({ url }));
    for (const [field, value] of Object.entries(fields)) {
      const at = new Date(Date.UTC(2026, 0, 1, 0, 0, ++sequence)).toISOString();
      await sql(
        'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,?,?,NULL,?,?,?,0,?,?)',
        `enr_xps${String(sequence).padStart(4, '0')}`,
        saved.body.item.contentId,
        field,
        JSON.stringify(value),
        JSON.stringify({ method: 'fixture' }),
        'fixture',
        'source',
        at,
        at
      );
    }
  }
  const senraProfile = JSON.stringify({
    socials: [
      {
        platform: 'x',
        handle: 'davidsenra',
        url: 'https://x.com/davidsenra',
        evidence: 'https://e.example',
      },
    ],
  });
  const senra: Person = {
    key: 'c:David Senra',
    parts: ['c:David Senra'],
    name: 'David Senra',
    image: null,
    makes: [],
    links: [
      { platform: 'x', handle: 'davidsenra', url: 'https://x.com/davidsenra', source: 'web' },
    ],
    following: true,
    total: 2,
    latestAt: null,
    mentionedIn: [],
    mentioned: 0,
  };

  beforeAll(async () => {
    runtime = await runtimeHarness({
      outbound: async () => new Response('offline', { status: 503 }),
      bindings: { X_POSTS_OWNERS: OWNER.userId },
    });
    env = { DB: runtime.db } as unknown as Env;
    token = await runtime.token(OWNER.userId);
    const notes = 'Notes https://x.com/davidsenra https://www.threads.com/@davidsenra';
    for (const n of [1, 2])
      await item(`https://example.com/senra-x-${n}`, {
        creator: 'David Senra',
        description: notes,
      });
  });
  afterAll(async () => runtime?.close());

  it('copies new archive posts of known X accounts, half-hourly, up to what it saw last time', async () => {
    const now = Date.now();
    await sql(
      'INSERT INTO people_profiles(key,name,context_json,profile_json,seen_at,created_at,looked_up_at) VALUES(?,?,?,?,?,?,?)',
      'davidsenra',
      'David Senra',
      '{}',
      senraProfile,
      new Date(now).toISOString(),
      new Date(now).toISOString(),
      new Date(now).toISOString()
    );
    const asked: Record<string, string>[] = [];
    const pages: Record<string, { posts: unknown[]; nextCursor: string | null }> = {
      first: {
        posts: [
          archived('101', { at: now - 3_600_000, seen: now - 60_000 }),
          // Someone with no known account: skipped.
          archived('102', { at: now - 3_600_000, seen: now - 60_000, handle: 'stranger' }),
          archived('103', { at: now - 40 * DAY, seen: now - 120_000 }),
        ],
        nextCursor: 'two',
      },
      two: {
        posts: [archived('104', { at: now - 2 * DAY, seen: now - 2 * DAY })],
        nextCursor: null,
      },
    };
    const fetcher: ArchiveFetcher = async (_path, params) => {
      asked.push(params);
      return pages[params.cursor ?? 'first'];
    };
    expect(await syncXArchive(env, { fetcher, at: now })).toEqual({ read: 4, kept: 2 });
    expect(asked.map((params) => params.cursor ?? null)).toEqual([null, 'two']);
    const rows = await runtime.db
      .prepare("SELECT post_id,handle,kind FROM person_posts WHERE platform='x' ORDER BY post_id")
      .all<{ post_id: string; handle: string; kind: string }>();
    expect(rows.results).toEqual([
      { post_id: '101', handle: 'davidsenra', kind: 'post' },
      { post_id: '104', handle: 'davidsenra', kind: 'post' },
    ]);
    // Not again within half an hour.
    expect(await syncXArchive(env, { fetcher, at: now + 60_000 })).toBeNull();
    // Later, it stops at the first page older than what it last saw.
    asked.length = 0;
    pages.first.posts = [archived('105', { at: now, seen: now - 7 * 3_600_000 })];
    expect(await syncXArchive(env, { fetcher, at: now + 31 * 60_000 })).toEqual({
      read: 1,
      kept: 1,
    });
    expect(asked).toHaveLength(1);
    // Reading their other platforms never removes X posts.
    await fetchPeoplePosts(env, {
      fetcher: async () => ({ url: '', text: '', contentType: null }),
    });
    expect(
      (
        await runtime.db
          .prepare("SELECT COUNT(*) AS n FROM person_posts WHERE platform='x'")
          .first<{ n: number }>()
      )?.n
    ).toBe(3);
  });

  it('serves them on the person page and in Lately only to owners allowed X posts', async () => {
    const now = Date.now();
    const shown = await personPosts(env, senra, new Map(), { limit: 20 }, now, { x: true });
    expect(shown.sources).toEqual([
      { platform: 'x', handle: 'davidsenra', url: 'https://x.com/davidsenra' },
    ]);
    expect(shown.unsupported).toEqual([]);
    expect(shown.posts.map((post) => post.platform)).toEqual(['x', 'x', 'x']);
    const hidden = await personPosts(env, senra, new Map(), { limit: 20 }, now);
    expect(hidden).toMatchObject({ posts: [], sources: [], unsupported: ['x'] });
    // Lately takes only posts that share a link; give one a link.
    await sql(
      "UPDATE person_posts SET link_json=? WHERE platform='x' AND post_id='101'",
      JSON.stringify({ url: 'https://l.example/a', title: 'A', image: null, domain: 'l.example' })
    );
    const lately = await postedLately(env, [senra], new Map(), { at: now, x: true });
    expect(lately).toHaveLength(1);
    expect(lately[0]).toMatchObject({ kind: 'posted', item: { platform: 'x', creator: 'X' } });
    expect(await postedLately(env, [senra], new Map(), { at: now })).toEqual([]);
  });

  it('lists the X accounts of people you follow, and serves X posts through the API', async () => {
    const call = async (path: string) => {
      const response = await runtime.mf.dispatchFetch(`https://api.test/v1${path}`, {
        headers: { authorization: `Bearer ${token}` },
      });
      return { status: response.status, body: (await response.json()) as Record<string, any> }; // eslint-disable-line @typescript-eslint/no-explicit-any
    };
    const list = await call('/people/x-list');
    expect(list.status).toBe(200);
    expect(
      responseContract('GET', '/v1/people/x-list', 200)!.safeParse(list.body).error?.issues ?? []
    ).toEqual([]);
    const network = await call('/people?section=network');
    const person = network.body.people.find(
      (candidate: { name: string }) => candidate.name === 'David Senra'
    );
    // Not followed (only named in show notes), so not in the X List.
    expect(list.body.people).toEqual([]);
    const followed = await runtime.mf.dispatchFetch(
      `https://api.test/v1/people/${person.id}/follow`,
      { method: 'PUT', headers: { authorization: `Bearer ${token}` } }
    );
    expect(followed.status).toBe(200);
    expect((await call('/people/x-list')).body.people).toEqual([
      { personId: person.id, name: 'David Senra', handle: 'davidsenra' },
    ]);
    const posts = await call(`/people/${person.id}/posts`);
    expect(posts.status).toBe(200);
    expect(
      responseContract('GET', '/v1/people/{personId}/posts', 200)!.safeParse(posts.body).error
        ?.issues ?? []
    ).toEqual([]);
    expect(posts.body.unsupported).toEqual(['threads']);
    expect(posts.body.posts.map((post: { platform: string }) => post.platform)).toContain('x');
  });
});

import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { save, saveSchema } from '../src/items';
import { itemImageUrl } from '../src/image-proxy';
import { siteToFollow } from '../src/library';
import { requiredScope } from '../src/permissions';
import { responseContract } from '../src/openapi';
import type { Env } from '../src/types';

const ORIGIN = 'https://api.test';
const A = { userId: 'creators-owner-a', contributor: 'fixture' };
const B = { userId: 'creators-owner-b', contributor: 'fixture' };
const CHANNEL = 'UCcreatorscreatorscreat1';
const CHANNEL_URL = `https://www.youtube.com/channel/${CHANNEL}`;
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

describe('creators and library counts', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;
  let otherToken: string;
  const ids: Record<string, string> = {};
  const contentOf: Record<string, string> = {};
  let sequence = 0;

  async function contribution(
    itemKey: string,
    field: string,
    value: unknown,
    options: { owner?: string; category?: 'source' | 'correction' } = {}
  ) {
    const at = new Date(Date.UTC(2026, 0, 1, 0, 0, ++sequence)).toISOString();
    await runtime.db
      .prepare(
        'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,?,?,?,NULL,?,?,?,0,?,?)'
      )
      .bind(
        `enr_crt${String(sequence).padStart(4, '0')}`,
        contentOf[itemKey],
        options.owner ?? null,
        field,
        JSON.stringify(value),
        JSON.stringify({ method: 'fixture', observedAt: at }),
        'fixture',
        options.category ?? 'source',
        at,
        at
      )
      .run();
  }
  async function saveAs(principal: typeof A, key: string, url: string, day: number) {
    const saved = await save(env, principal, saveSchema.parse({ url }));
    ids[key] = saved.body.item.id;
    contentOf[key] = saved.body.item.contentId;
    await runtime.db
      .prepare('UPDATE personal_items SET saved_at=? WHERE id=?')
      .bind(new Date(Date.UTC(2026, 1, day)).toISOString(), ids[key])
      .run();
  }
  async function sql(query: string, ...params: unknown[]) {
    await runtime.db
      .prepare(query)
      .bind(...params)
      .run();
  }
  async function get(path: string, bearer = token, origin = ORIGIN) {
    const response = await runtime.mf.dispatchFetch(`${origin}/v1${path}`, {
      headers: { authorization: `Bearer ${bearer}` },
    });
    return { status: response.status, body: (await response.json()) as Json };
  }
  async function creators(query = '', bearer = token) {
    const response = await get(`/creators${query}`, bearer);
    expect(response.status).toBe(200);
    expect(responseContract('GET', '/v1/creators', 200)!.safeParse(response.body).success).toBe(
      true
    );
    return response.body as { creators: Json[]; nextCursor: string | null };
  }
  const byName = (list: Json[]) =>
    Object.fromEntries(list.map((creator) => [creator.name, creator]));

  beforeAll(async () => {
    runtime = await runtimeHarness();
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    token = await runtime.token(A.userId);
    otherToken = await runtime.token(B.userId);
    const now = new Date().toISOString();
    await sql(
      `INSERT INTO creators(key,platform,external_id,name,url,image_url,image_method,image_observed_at,refresh_after,created_at,updated_at)
      VALUES(?,'youtube',?,'Channel',?,'https://img.example/channel.jpg','youtube-data-api',?,?,?,?)`,
      `youtube:channel:${CHANNEL}`,
      CHANNEL,
      CHANNEL_URL,
      now,
      now,
      now,
      now
    );

    // Channel: an open save in progress, a finished archived one and one in the inbox that an
    // active subscription delivered.
    await saveAs(A, 'started', 'https://www.youtube.com/watch?v=crtvideo001', 1);
    await saveAs(A, 'finished', 'https://www.youtube.com/watch?v=crtvideo002', 2);
    await saveAs(A, 'inbox', 'https://www.youtube.com/watch?v=crtvideo003', 3);
    for (const key of ['started', 'finished', 'inbox']) {
      await contribution(key, 'creator', 'Channel');
      await contribution(key, 'source', {
        id: CHANNEL,
        kind: 'channel',
        name: 'Channel',
        url: CHANNEL_URL,
      });
    }
    await sql(
      "INSERT INTO progress(item_id,position,unit,completed_at,contributor,updated_at) VALUES(?,30,'seconds',NULL,'fixture',?),(?,1,'fraction',?,'fixture',?)",
      ids.started,
      now,
      ids.finished,
      now,
      now
    );
    await sql('UPDATE personal_items SET archived=1 WHERE id=?', ids.finished);
    await sql(
      "UPDATE personal_items SET status='received',saved_at=NULL,ingested_at=? WHERE id=?",
      '2026-02-20T00:00:00.000Z',
      ids.inbox
    );
    await sql(
      "INSERT INTO sources(id,owner_id,identity_key,platform,url,name,created_at) VALUES('src_crt_yt',?,'youtube:channel:x','youtube',?,'Channel','2026-01-05T00:00:00.000Z'),('src_crt_feed',?,'url:feed','web','https://writer.example/feed','Writer','2026-01-06T00:00:00.000Z')",
      A.userId,
      CHANNEL_URL,
      A.userId
    );
    await sql(
      "INSERT INTO source_routes(id,source_id,url,kind) VALUES('route_crt_yt','src_crt_yt',?,'youtube_feed'),('route_crt_feed','src_crt_feed','https://writer.example/feed','feed')",
      `https://www.youtube.com/feeds/videos.xml?channel_id=${CHANNEL}`
    );
    await sql(
      `INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) VALUES
      ('sub_crt_yt',?,'src_crt_yt','route_crt_yt',0,'{}','active',?,'2026-01-05T00:00:00.000Z',?),
      ('sub_crt_feed',?,'src_crt_feed','route_crt_feed',0,'{}','unsubscribed',?,'2026-01-06T00:00:00.000Z',?)`,
      A.userId,
      now,
      now,
      A.userId,
      now,
      now
    );
    await sql(
      "INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at) VALUES('occ_crt_1',?,?,'zine:subscription','subscription','sub_crt_yt',?)",
      A.userId,
      ids.inbox,
      now
    );

    // Two articles by Writer; owner A corrected the second one's creator name. The second
    // arrived from a feed subscription (since ended), which makes its creator followable.
    await saveAs(A, 'article', 'https://writer.example/one', 4);
    await contribution('article', 'creator', { name: 'Writer', url: 'https://writer.example' });
    await saveAs(A, 'corrected', 'https://writer.example/two', 5);
    await contribution('corrected', 'creator', 'Writer');
    await contribution('corrected', 'creator', 'Corrected Writer', {
      owner: A.userId,
      category: 'correction',
    });
    await sql(
      "INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at) VALUES('occ_crt_2',?,?,'zine:subscription','subscription','sub_crt_feed',?)",
      A.userId,
      ids.corrected,
      now
    );
    await sql(
      "INSERT INTO item_tags(item_id,tag) VALUES(?,'essays'),(?,'essays'),(?,'video')",
      ids.article,
      ids.corrected,
      ids.started
    );
    await sql(
      "INSERT INTO collections(id,owner_id,name,created_at,updated_at) VALUES('col_crt_a',?,'Reading',?,?),('col_crt_b',?,'Empty',?,?)",
      A.userId,
      now,
      now,
      A.userId,
      now,
      now
    );
    await sql(
      "INSERT INTO collection_members(collection_id,item_id,position) VALUES('col_crt_a',?,1)",
      ids.article
    );

    // An X post with its own avatar, a dismissed item and an item without a creator.
    await saveAs(A, 'post', 'https://x.com/poster/status/123456789', 6);
    await contribution('post', 'creator', {
      name: 'Poster',
      url: 'https://x.com/poster',
      id: '1',
    });
    await contribution('post', 'creatorImageUrl', 'https://pbs.twimg.com/profile_images/1/a.jpg');
    await saveAs(A, 'dismissed', 'https://ghost.example/post', 7);
    await contribution('dismissed', 'creator', 'Ghost');
    await sql(
      "UPDATE personal_items SET status='dismissed',saved_at=NULL WHERE id=?",
      ids.dismissed
    );
    await saveAs(A, 'anonymous', 'https://anonymous.example/page', 8);

    // Owner B saves the corrected article and one of their own.
    await saveAs(B, 'otherCorrected', 'https://writer.example/two', 9);
    await saveAs(B, 'otherOnly', 'https://other.example/post', 10);
    await contribution('otherOnly', 'creator', 'Other');
  }, 60_000);
  afterAll(async () => runtime?.close());

  it('groups by the creator name the owner is shown, with counts, kind, url and subscription', async () => {
    const { creators: list, nextCursor } = await creators();
    expect(nextCursor).toBeNull();
    // Newest saved or arrived first; dismissed and nameless items have no creator.
    expect(list.map((creator) => creator.name)).toEqual([
      'Channel',
      'Poster',
      'Corrected Writer',
      'Writer',
    ]);
    const shown = byName(list);
    expect(shown.Channel).toEqual({
      name: 'Channel',
      platform: 'youtube',
      kind: 'channel',
      url: CHANNEL_URL,
      imageUrl: await itemImageUrl(ORIGIN, ids.inbox, 'creator', 'https://img.example/channel.jpg'),
      types: { video: 3 },
      counts: { total: 3, saved: 1, inProgress: 1, finished: 1, inbox: 1, archived: 1 },
      latestAt: '2026-02-20T00:00:00.000Z',
      followable: true,
      followUrl: CHANNEL_URL,
      subscription: {
        id: 'sub_crt_yt',
        sourceId: 'src_crt_yt',
        createdAt: '2026-01-05T00:00:00.000Z',
      },
    });
    expect(shown.Writer).toMatchObject({
      platform: 'web',
      kind: 'publication',
      url: 'https://writer.example',
      imageUrl: null,
      types: { article: 1 },
      counts: { total: 1, saved: 1, inProgress: 0, finished: 0, inbox: 0, archived: 0 },
      // A blog can be followed whether or not it ever was.
      followUrl: 'https://writer.example',
      followable: true,
      subscription: null,
    });
    // Delivered by a feed route, now unsubscribed: followable, but not followed.
    expect(shown['Corrected Writer']).toMatchObject({
      kind: 'publication',
      followable: true,
      subscription: null,
    });
    expect(shown.Poster).toMatchObject({
      platform: 'x',
      kind: 'account',
      url: 'https://x.com/poster',
      imageUrl: await itemImageUrl(
        ORIGIN,
        ids.post,
        'creator',
        'https://pbs.twimg.com/profile_images/1/a.jpg'
      ),
      followable: false,
    });
  });

  it('lists exactly the items GET /v1/items?creator= lists for each creator', async () => {
    for (const creator of (await creators()).creators) {
      const name = encodeURIComponent(creator.name);
      const saved = await get(`/items?creator=${name}&limit=100`);
      const inbox = await get(`/items?creator=${name}&status=received&limit=100`);
      expect(saved.body.items.length + inbox.body.items.length).toBe(creator.counts.total);
      expect(inbox.body.items.length).toBe(creator.counts.inbox);
    }
  });

  it('keeps owners apart', async () => {
    const other = byName((await creators('', otherToken)).creators);
    // Owner A's correction is A's alone; B sees the shared name.
    expect(Object.keys(other).sort()).toEqual(['Other', 'Writer']);
    expect(other.Writer.counts.total).toBe(1);
    // Never followed, and saved without an address of its own: followed from its newest post.
    expect(other.Other).toMatchObject({
      followable: true,
      url: null,
      followUrl: 'https://other.example/post',
      subscription: null,
    });
    const library = await get('/library', otherToken);
    expect(library.body.counts).toMatchObject({ saved: 2, creators: 2, tags: 0, collections: 0 });
  });

  it('finds one creator by exact name', async () => {
    expect((await creators('?name=Channel')).creators.map((c) => c.name)).toEqual(['Channel']);
    expect((await creators('?name=channel')).creators).toEqual([]);
    expect((await creators('?name=Ghost')).creators).toEqual([]);
  });

  it('finds creators by the start of a word in their name', async () => {
    expect((await creators('?q=chan')).creators.map((c) => c.name)).toContain('Channel');
    expect((await creators('?q=hannel')).creators).toEqual([]);
    // The channel's finished save is archived and another waits in the inbox.
    const saved = byName((await creators('?saved=true')).creators);
    expect(saved.Channel.counts).toMatchObject({ total: 1, saved: 1, inbox: 0, archived: 0 });
    const archived = (await creators('?saved=archived')).creators;
    expect(archived.map((c) => c.name)).toEqual(['Channel']);
    expect(archived[0].counts).toMatchObject({ total: 1, saved: 0, inbox: 0, archived: 1 });
    expect((await creators('?q=chan', otherToken)).creators).toEqual([]);
  });

  it('pages every sort with stable cursors', async () => {
    for (const sort of ['recent', 'count', 'name']) {
      const whole = (await creators(`?sort=${sort}`)).creators.map((c) => c.name);
      const paged: string[] = [];
      let cursor: string | null = null;
      do {
        const page: { creators: Json[]; nextCursor: string | null } = await creators(
          `?sort=${sort}&limit=1${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`
        );
        paged.push(...page.creators.map((c) => c.name));
        cursor = page.nextCursor;
      } while (cursor);
      expect(paged).toEqual(whole);
      if (sort === 'count') expect(whole[0]).toBe('Channel');
      if (sort === 'name')
        expect(whole).toEqual(['Channel', 'Corrected Writer', 'Poster', 'Writer']);
    }
    const first = await creators('?sort=name&limit=1');
    const mismatched = await get(
      `/creators?sort=count&cursor=${encodeURIComponent(first.nextCursor!)}`
    );
    expect(mismatched.status).toBe(422);
    expect((await get('/creators?sort=popular')).status).toBe(422);
  });

  it('narrows by content type', async () => {
    const articles = await creators('?type=article');
    expect(articles.creators.map((c) => c.name)).toEqual(['Corrected Writer', 'Writer']);
    const both = await creators('?type=article,post');
    expect(both.creators.map((c) => c.name)).toEqual(['Poster', 'Corrected Writer', 'Writer']);
  });

  it('returns stored image addresses when the request is not https', async () => {
    const plain = await get('/creators?name=Poster', token, 'http://localhost');
    expect(plain.body.creators[0].imageUrl).toBe('https://pbs.twimg.com/profile_images/1/a.jpg');
  });

  it('counts the library, narrowed by type', async () => {
    const library = await get('/library');
    expect(library.status).toBe(200);
    expect(responseContract('GET', '/v1/library', 200)!.safeParse(library.body).success).toBe(true);
    // Open saves: started, article, corrected, post, anonymous; the inbox item; the finished
    // archived video.
    expect(library.body).toEqual({
      counts: {
        saved: 5,
        inProgress: 1,
        finished: 1,
        archived: 1,
        inbox: 1,
        creators: 4,
        tags: 2,
        collections: 2,
      },
      byType: { article: 3, post: 1, video: 2 },
    });
    const articles = await get('/library?type=article');
    expect(articles.body.counts).toEqual({
      saved: 3,
      inProgress: 0,
      finished: 0,
      archived: 0,
      inbox: 0,
      creators: 2,
      tags: 1,
      collections: 1,
    });
    const videos = await get('/library?type=video');
    expect(videos.body.counts).toMatchObject({ saved: 1, finished: 1, inbox: 1, creators: 1 });
  });

  it('needs library:read', () => {
    expect(requiredScope('GET', '/v1/creators')).toBe('library:read');
    expect(requiredScope('GET', '/v1/library')).toBe('library:read');
    expect(requiredScope('POST', '/v1/library')).toBe('unsupported');
  });

  it('shows a blog as followed by its address, once, until unfollowed', async () => {
    // The feed credits its posts to another name, so nothing it delivers is by "Writer".
    await sql(
      "INSERT INTO sources(id,owner_id,identity_key,platform,url,name,created_at) VALUES('src_crt_blog',?,'https://writer.example/','web','https://writer.example/','Writer','2026-01-07T00:00:00.000Z')",
      A.userId
    );
    await sql(
      "INSERT INTO source_routes(id,source_id,url,kind) VALUES('route_crt_blog','src_crt_blog','https://writer.example/rss','feed')"
    );
    const call = async (method: string, path: string, body?: unknown) => {
      const response = await runtime.mf.dispatchFetch(`${ORIGIN}/v1${path}`, {
        method,
        headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        ...(body ? { body: JSON.stringify(body) } : {}),
      });
      return { status: response.status, text: await response.text() };
    };
    const writer = async () => (await creators('?name=Writer')).creators[0];
    const site = async (url: string) => {
      const { status, body } = await get(`/following/site?url=${encodeURIComponent(url)}`);
      expect(status).toBe(200);
      expect(responseContract('GET', '/v1/following/site', 200)!.safeParse(body).success).toBe(
        true
      );
      return body.subscription;
    };
    expect((await writer()).subscription).toBeNull();
    expect(await site('https://writer.example/one')).toBeNull();

    const follow = { sourceId: 'src_crt_blog', routeId: 'route_crt_blog' };
    const answers = await Promise.all([
      call('POST', '/subscriptions', follow),
      call('POST', '/subscriptions', follow),
    ]);
    answers.push(await call('POST', '/subscriptions', { ...follow, autoSave: true }));
    expect(answers.map((answer) => answer.status)).toEqual([201, 201, 201]);
    const bodies = answers.map((answer) => JSON.parse(answer.text) as Json);
    expect(new Set(bodies.map((body) => body.id)).size).toBe(1);
    expect(bodies[2].autoSave).toBe(false);
    const id = bodies[0].id;

    expect(await writer()).toMatchObject({ followable: true, subscription: { id } });
    expect(await site('https://writer.example/one')).toMatchObject({ id });
    expect(await site('https://elsewhere.example/one')).toBeNull();

    // A second subscription from before follows were kept to one ends with the first.
    await sql(
      "INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) SELECT 'sub_crt_twice',owner_id,source_id,route_id,0,'{}','active',next_poll_at,created_at,updated_at FROM subscriptions WHERE id=?",
      id
    );
    expect((await call('DELETE', `/subscriptions/${id}`)).status).toBe(204);
    expect(await writer()).toMatchObject({ followable: true, subscription: null });
    expect(await site('https://writer.example/one')).toBeNull();
  });
});

describe('siteToFollow', () => {
  const post = 'https://blog.example/post';
  it('is the page, or the newest post when the page is missing or a social profile', () => {
    expect(siteToFollow('https://blog.example/', [post])).toBe('https://blog.example/');
    expect(siteToFollow(null, [post])).toBe(post);
    expect(siteToFollow('https://x.com/writer', [post])).toBe(post);
    expect(siteToFollow('https://github.com/writer', [post])).toBe(post);
    expect(siteToFollow(null, [])).toBeNull();
  });
  it('offers nothing for a Reddit community', () => {
    expect(siteToFollow(null, ['https://www.reddit.com/r/a/comments/1/b/'])).toBeNull();
  });
});

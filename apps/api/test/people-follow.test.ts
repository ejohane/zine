import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { save, saveSchema } from '../src/items';
import { responseContract } from '../src/openapi';
import { latelySkip, personId } from '../src/people';
import {
  appearanceKind,
  findAppearances,
  matchFound,
  namesThem,
  YOUTUBE_SEARCHES_PER_DAY,
  type FinderNet,
} from '../src/people-appearances';
import {
  aliasesOf,
  deliverFollows,
  PersonFollows,
  withdrawFollowDeliveries,
  type FollowRow,
} from '../src/people-follow';
import { creatorFacts, derivePeople, emptyEdits } from '../src/people-derive';
import { lately } from '../src/people-lately';
import { eraseAccountData } from '../src/portability';
import type { PushMessage } from '../src/push';
import type { Env } from '../src/types';

const ORIGIN = 'https://api.test';
const OWNER = { userId: 'follow-owner', contributor: 'fixture' };
const FRIEND = { userId: 'follow-friend', contributor: 'fixture' };
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

// Noon UTC today, so pushes fall inside the day in UTC and at night in Tokyo.
const AT = new Date(new Date().toISOString().slice(0, 10) + 'T12:00:00.000Z');
const daysAgo = (n: number) => new Date(AT.getTime() - n * 86_400_000).toISOString();
const ADA = personId('c:adalovelace');

describe('a follow after a rename or merge', () => {
  const show = creatorFacts({
    name: 'Analytical Pod',
    platform: 'youtube',
    kind: 'channel',
    url: null,
    image: null,
    total: 3,
    latestAt: '2026-12-01T00:00:00.000Z',
    following: false,
    samples: [],
  });
  show.resolution = {
    kind: 'show',
    people: [{ name: 'Ada Lovelace', role: 'host' }],
  } as typeof show.resolution;
  const row = (fields: Partial<FollowRow>): FollowRow => ({
    owner_id: 'o',
    follow_key: 'adalovelace',
    name: 'Ada Lovelace',
    aliases_json: '[]',
    handles_json: '[]',
    makes_json: '[]',
    options_json: '{}',
    last_push_at: null,
    created_at: '2026-12-01T00:00:00.000Z',
    updated_at: '2026-12-01T00:00:00.000Z',
    ...fields,
  });

  it('is still found once the person is renamed, by the names they were joined from', () => {
    const edits = emptyEdits();
    edits.people.set('h:adalovelace', { name: 'Ada King', hidden: false });
    const [renamed] = derivePeople([show], edits);
    expect(renamed).toMatchObject({ key: 'h:adalovelace', name: 'Ada King' });
    // The original spelling is kept as an alias, as written, for the finder to search.
    expect(aliasesOf(renamed)).toEqual(['Ada Lovelace']);
    const follows = new PersonFollows([row({})]);
    expect(follows.has(renamed)).toBe(true);
    // A follow made under the new name, found again with the old one only as an alias.
    const later = new PersonFollows([
      row({ follow_key: 'adaking', name: 'Ada King', aliases_json: '["Ada Lovelace"]' }),
    ]);
    const [original] = derivePeople([show]);
    expect(later.has(original)).toBe(true);
  });
});

describe('follow a person everywhere', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;
  let friendToken: string;
  let sequence = 0;

  async function call(path: string, method = 'GET', body?: unknown, bearer = token) {
    const response = await runtime.mf.dispatchFetch(`${ORIGIN}/v1${path}`, {
      method,
      headers: {
        authorization: `Bearer ${bearer}`,
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: (text ? JSON.parse(text) : null) as Json };
  }
  const contract = (method: string, path: string, status: number, body: unknown) =>
    expect(responseContract(method, path, status)!.safeParse(body).error?.issues ?? []).toEqual([]);
  async function sql(query: string, ...params: unknown[]) {
    return runtime.db
      .prepare(query)
      .bind(...params)
      .run();
  }
  async function rows<T>(query: string, ...params: unknown[]) {
    return (
      await runtime.db
        .prepare(query)
        .bind(...params)
        .all<T>()
    ).results;
  }
  async function item(owner: typeof OWNER, url: string, creator: string) {
    const saved = await save(env, owner, saveSchema.parse({ url }));
    const at = new Date(Date.UTC(2026, 0, 1, 0, 0, ++sequence)).toISOString();
    await sql(
      'INSERT OR IGNORE INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,?,?,NULL,?,?,?,0,?,?)',
      `enr_fol${String(sequence).padStart(4, '0')}`,
      saved.body.item.contentId,
      'creator',
      JSON.stringify(creator),
      JSON.stringify({ method: 'fixture' }),
      'fixture',
      'source',
      at,
      at
    );
    return saved.body.item.id as string;
  }
  async function appearance(
    id: string,
    url: string,
    fields: {
      kind?: string;
      duration?: number;
      title?: string;
      show?: string;
      via?: string;
      verdict?: string;
    } = {}
  ) {
    const { contentIdentity } = await import('../src/identity');
    const content = await contentIdentity(url);
    await sql(
      `INSERT INTO person_appearances(id,name_key,content_id,url,platform,title,show_name,published_at,duration_seconds,
        thumbnail,audio_url,kind,found_via,first_seen,verdict) VALUES(?,?,?,?,?,?,?,?,?,NULL,NULL,?,?,?,?)`,
      id,
      'adalovelace',
      content.id,
      content.url,
      content.platform,
      fields.title ?? `Ada Lovelace on engines ${id}`,
      fields.show ?? 'Analytical Pod',
      daysAgo(1),
      fields.duration ?? 3600,
      fields.kind ?? 'guest',
      fields.via ?? 'itunes',
      daysAgo(1),
      fields.verdict ?? null
    );
  }

  beforeAll(async () => {
    runtime = await runtimeHarness({
      outbound: async () => new Response('offline', { status: 503 }),
    });
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    token = await runtime.token(OWNER.userId);
    friendToken = await runtime.token(FRIEND.userId);
    for (const n of [1, 2]) {
      await item(OWNER, `https://example.com/ada-${n}`, 'Ada Lovelace');
      await item(FRIEND, `https://example.com/ada-${n}`, 'Ada Lovelace');
    }
    await item(OWNER, 'https://example.com/plato-1', 'Plato');
  });
  afterAll(async () => runtime?.close());

  it('follows, changes options and unfollows, privately to each owner', async () => {
    const before = await call(`/people/${ADA}`);
    expect(before.status).toBe(200);
    expect(before.body.person).toMatchObject({ followedEverywhere: false, followOptions: null });

    const followed = await call(`/people/${ADA}/follow`, 'PUT');
    expect(followed.status).toBe(200);
    contract('PUT', '/v1/people/{personId}/follow', 200, followed.body);
    expect(followed.body.person).toMatchObject({
      followedEverywhere: true,
      followOptions: { guests: true, talks: true, writing: true, clips: false, push: true },
    });

    // Blocked shows ("Not an appearance") survive an options change, read from the stored row.
    await sql(
      `UPDATE person_follows SET options_json=json_set(options_json,'$.blockedShows',json('["Fan Show"]'))
        WHERE owner_id=?`,
      OWNER.userId
    );
    const changed = await call(`/people/${ADA}/follow`, 'PUT', { options: { clips: true } });
    expect(changed.body.person.followOptions).toMatchObject({ clips: true, guests: true });
    expect(changed.body.person.followOptions.blockedShows).toBeUndefined();
    const [stored] = await rows<{ options_json: string }>(
      'SELECT options_json FROM person_follows WHERE owner_id=?',
      OWNER.userId
    );
    expect(JSON.parse(stored.options_json)).toMatchObject({
      clips: true,
      blockedShows: ['Fan Show'],
    });
    expect(
      (await call(`/people/${ADA}/follow`, 'PUT', { options: { nonsense: true } })).status
    ).toBe(422);

    const list = await call('/people?creator=Ada%20Lovelace');
    expect(list.body.people[0]).toMatchObject({ name: 'Ada Lovelace', followedEverywhere: true });
    // The friend has the same person, not followed.
    const theirs = await call(`/people/${ADA}`, 'GET', undefined, friendToken);
    expect(theirs.body.person.followedEverywhere).toBe(false);

    const exported = await call('/export/personFollows');
    expect(exported.status).toBe(200);
    expect(JSON.stringify(exported.body)).toContain('adalovelace');

    const plato = await call(`/people/${personId('c:plato')}/follow`, 'PUT');
    expect(plato.status).toBe(422);

    const gone = await call(`/people/${ADA}/follow`, 'DELETE');
    expect(gone.body.person.followedEverywhere).toBe(false);
    expect(await rows('SELECT * FROM person_follows WHERE owner_id=?', OWNER.userId)).toEqual([]);
  });

  it('keeps only results whose titles name them, apart from their own shows', () => {
    const ada = { key: 'adalovelace', name: 'Ada Lovelace', aliases: [], makes: ['Ada Lovelace'] };
    expect(namesThem('Ada Lovelace on the engine', ada)).toBe(true);
    expect(namesThem('Adalovelace fans', ada)).toBe(false);
    expect(namesThem('Lovelace, Ada', ada)).toBe(false);
    expect(appearanceKind('Keynote: Ada Lovelace')).toBe('talk');
    expect(appearanceKind('Ada Lovelace on numbers')).toBe('guest');
    const base = {
      publishedAt: daysAgo(2),
      durationSeconds: 1800,
      thumbnail: null,
      audioUrl: null,
      via: 'itunes' as const,
    };
    const kept = matchFound(
      ada,
      [
        { ...base, url: 'https://a.example/1', title: 'Ada Lovelace on numbers', show: 'Pod' },
        { ...base, url: 'https://a.example/2', title: 'Numbers with Charles', show: 'Pod' },
        { ...base, url: 'https://a.example/3', title: 'Ada Lovelace weekly', show: 'Ada Lovelace' },
        {
          ...base,
          url: 'https://a.example/4',
          title: 'Ada Lovelace long ago',
          show: 'Pod',
          publishedAt: daysAgo(40),
        },
      ],
      AT.getTime()
    );
    expect(kept.map((found) => found.url)).toEqual(['https://a.example/1']);
  });

  it('searches each followed name once a day, within the YouTube budget', async () => {
    await call(`/people/${ADA}/follow`, 'PUT');
    await call(`/people/${ADA}/follow`, 'PUT', undefined, friendToken);
    const asked: string[] = [];
    const youtubeCalls: string[] = [];
    const net: FinderNet = {
      fetch: async (input) => {
        const url = new URL(String(input));
        asked.push(url.hostname);
        return Response.json({
          results: [
            {
              trackName: 'Ada Lovelace on the Analytical Engine',
              collectionName: 'Engines Weekly',
              trackViewUrl: 'https://podcasts.apple.com/us/podcast/engines/id1?i=1000001&uo=4',
              releaseDate: daysAgo(2),
              trackTimeMillis: 3_000_000,
              episodeUrl: 'https://cdn.example/ep1.mp3',
            },
            {
              trackName: 'Charles Babbage alone',
              collectionName: 'Engines Weekly',
              trackViewUrl: 'https://podcasts.apple.com/us/podcast/engines/id1?i=1000002',
              releaseDate: daysAgo(2),
            },
          ],
        });
      },
      youtube: async (work) =>
        work(async (path) => {
          youtubeCalls.push(path);
          if (path === 'search')
            return {
              items: [
                {
                  id: { videoId: 'aaaaaaaaaaa' },
                  snippet: {
                    title: 'Ada Lovelace keynote at Engines Conference',
                    channelTitle: 'Engines Conf',
                    channelId: 'UCenginesconf000000000',
                    publishedAt: daysAgo(1),
                  },
                },
                {
                  id: { videoId: 'bbbbbbbbbbb' },
                  snippet: {
                    title: 'Ada Lovelace vlog',
                    channelTitle: 'Ada Lovelace',
                    channelId: 'UCadalovelace000000000',
                    publishedAt: daysAgo(1),
                  },
                },
              ],
            };
          if (path === 'channels')
            return {
              items: [{ id: 'UCenginesconf000000000', statistics: { subscriberCount: '250000' } }],
            };
          return {
            items: [
              { id: 'aaaaaaaaaaa', contentDetails: { duration: 'PT40M' } },
              { id: 'bbbbbbbbbbb', contentDetails: { duration: 'PT10M' } },
            ],
          };
        }),
    };
    const first = await findAppearances(env, { at: AT.getTime(), net });
    // One name for two followers; no Podcast Index without its keys.
    expect(first).toMatchObject({ searched: 1, stored: 2, youtubeSearches: 1 });
    expect(asked).toEqual(['itunes.apple.com']);
    // The conference channel isn't known to Zine: its subscriber count decides.
    expect(youtubeCalls).toEqual(['search', 'videos', 'channels']);
    const stored = await rows<Json>(
      'SELECT url,kind,found_via,duration_seconds,show_name FROM person_appearances ORDER BY url'
    );
    expect(stored).toEqual([
      {
        url: 'https://podcasts.apple.com/us/podcast/engines/id1?i=1000001',
        kind: 'guest',
        found_via: 'itunes',
        duration_seconds: 3000,
        show_name: 'Engines Weekly',
      },
      {
        url: 'https://www.youtube.com/watch?v=aaaaaaaaaaa',
        kind: 'talk',
        found_via: 'youtube',
        duration_seconds: 2400,
        show_name: 'Engines Conf',
      },
    ]);
    // Not again the same day.
    expect((await findAppearances(env, { at: AT.getTime() + 3600_000, net })).searched).toBe(0);

    // A day later, with today's YouTube searches spent, only the podcasts are searched.
    const tomorrow = AT.getTime() + 86_400_000 + 60_000;
    await sql(
      'INSERT INTO person_finder_days(day,youtube_searches) VALUES(?,?)',
      new Date(tomorrow).toISOString().slice(0, 10),
      YOUTUBE_SEARCHES_PER_DAY
    );
    youtubeCalls.length = 0;
    expect(await findAppearances(env, { at: tomorrow, net })).toMatchObject({
      searched: 1,
      youtubeSearches: 0,
    });
    expect(youtubeCalls).toEqual([]);

    const pool = await lately(env, OWNER.userId, AT.getTime());
    expect(pool.filter((entry) => entry.found).map((entry) => entry.title)).toEqual(
      expect.arrayContaining(['Ada Lovelace on the Analytical Engine'])
    );
    const timeline = await call(`/people/lately?person=${ADA}`);
    expect(timeline.status).toBe(200);
    expect(timeline.body.entries.some((entry: Json) => entry.found === true)).toBe(true);
    // Someone who doesn't follow her doesn't get what was searched for others.
    expect((await lately(env, 'nobody', AT.getTime())).some((entry) => entry.found)).toBe(false);
    await sql('DELETE FROM person_appearances');
  });

  it('brings appearances into the Inbox once, never over a decision, with one push a day', async () => {
    // The owner already dismissed one of them.
    const dismissed = await item(OWNER, 'https://example.com/ada-dismissed', 'Analytical Pod');
    await sql(
      "UPDATE personal_items SET status='dismissed',saved_at=NULL,decision_origin='explicit' WHERE id=?",
      dismissed
    );
    await appearance('app_one', 'https://example.com/ada-guest-1');
    await appearance('app_two', 'https://example.com/ada-guest-2');
    await appearance('app_dismissed', 'https://example.com/ada-dismissed');
    // A 10-minute video Claude called an appearance: a clip, only for those who want clips.
    await appearance('app_clip', 'https://example.com/ada-clip', {
      duration: 600,
      via: 'youtube',
      verdict: 'appearance',
    });
    // The owner wants clips, the friend does not; the friend wants no pushes.
    await call(`/people/${ADA}/follow`, 'PUT', { options: { clips: true } });
    await call(`/people/${ADA}/follow`, 'PUT', { options: { push: false } }, friendToken);

    const pushes: { owner: string; message: PushMessage }[] = [];
    const push = async (_env: Env, owner: string, message: PushMessage) => {
      pushes.push({ owner, message });
      return { sent: 1, failed: 0, removed: 0, configured: true };
    };
    const first = await deliverFollows(env, { at: AT, push });
    // Owner: two guest spots and the clip (the dismissed one passed over); friend: all but the clip.
    expect(first).toMatchObject({ delivered: 6, passed: 2, failed: 0 });
    expect(pushes).toEqual([
      {
        owner: OWNER.userId,
        message: expect.objectContaining({
          title: 'Ada Lovelace is on Analytical Pod',
          body: expect.stringContaining('Ada Lovelace on engines'),
        }),
      },
    ]);

    const inbox = await call('/items?status=received&limit=50');
    const arrived = inbox.body.items.filter((entry: Json) => entry.reason);
    expect(arrived.map((entry: Json) => entry.content.url).sort()).toEqual([
      'https://example.com/ada-clip',
      'https://example.com/ada-guest-1',
      'https://example.com/ada-guest-2',
    ]);
    expect(arrived.find((entry: Json) => entry.content.url.endsWith('guest-1')).reason).toEqual({
      kind: 'person',
      personName: 'Ada Lovelace',
      foundVia: 'itunes',
      show: 'Analytical Pod',
    });
    expect(arrived[0].occurrences[0]).toMatchObject({
      route: 'person',
      contributor: 'zine:person',
    });
    contract('GET', '/v1/items', 200, inbox.body);
    expect((await call(`/items/${dismissed}`)).body.status).toBe('dismissed');

    // Again: nothing new, nothing pushed, even after the owner dismisses an arrival.
    await call(`/items/${arrived[0].id}`, 'PATCH', { status: 'dismissed' });
    pushes.length = 0;
    expect(await deliverFollows(env, { at: AT, push })).toMatchObject({ delivered: 0, passed: 0 });
    expect((await call(`/items/${arrived[0].id}`)).body.status).toBe('dismissed');

    // A new guest spot the same day: into the Inbox, no second push.
    await appearance('app_three', 'https://example.com/ada-guest-3');
    expect(await deliverFollows(env, { at: AT, push })).toMatchObject({ delivered: 2 });
    expect(pushes).toEqual([]);

    // The next day at night in Tokyo: no push; at a Tokyo afternoon: one.
    await sql(
      "INSERT INTO devices(id,owner_id,token,environment,created_at,updated_at,time_zone) VALUES('dev_fol',?,'tok_fol','production',?,?,'Asia/Tokyo')",
      OWNER.userId,
      AT.toISOString(),
      AT.toISOString()
    );
    await appearance('app_four', 'https://example.com/ada-guest-4');
    // 00:00 in Tokyo.
    const night = new Date(AT.getTime() + 86_400_000 + 3 * 3600_000);
    expect(await deliverFollows(env, { at: night, push })).toMatchObject({ delivered: 2 });
    expect(pushes).toEqual([]);
    await appearance('app_five', 'https://example.com/ada-guest-5');
    // 14:00 in Tokyo the day after.
    const afternoon = new Date(AT.getTime() + 2 * 86_400_000 - 7 * 3600_000);
    await deliverFollows(env, { at: afternoon, push });
    expect(pushes.filter((p) => p.owner === OWNER.userId)).toHaveLength(1);

    // Follows no longer fill the Inbox: what they brought goes back out, even once the finder has
    // forgotten the appearance (app_five).
    await sql("DELETE FROM person_appearances WHERE id='app_five'");
    expect(await withdrawFollowDeliveries(env)).toBeGreaterThan(0);
    const left = await call('/items?status=received&limit=50');
    expect(left.body.items.filter((entry: Json) => entry.reason)).toEqual([]);
  });

  it('Lately keeps what Zine took back, not what the owner dismissed', () => {
    const pool = [
      { contentId: 'a', found: true },
      { contentId: 'b', found: true },
      { contentId: 'c', found: false },
    ];
    const skip = latelySkip(
      [
        { content_id: 'a', status: 'dismissed', decision_origin: 'automatic' },
        { content_id: 'b', status: 'dismissed', decision_origin: 'explicit' },
        { content_id: 'c', status: 'dismissed', decision_origin: 'automatic' },
        { content_id: 'd', status: 'received', decision_origin: null },
      ],
      pool
    );
    expect([...skip].sort()).toEqual(['b', 'c']);
  });

  it('is erased with the account', async () => {
    await eraseAccountData(env, OWNER.userId);
    expect(await rows('SELECT * FROM person_follows WHERE owner_id=?', OWNER.userId)).toEqual([]);
    expect(await rows('SELECT * FROM person_follow_seen WHERE owner_id=?', OWNER.userId)).toEqual(
      []
    );
  });
});

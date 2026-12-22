import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { contentIdentity } from '../src/identity';
import { responseContract } from '../src/openapi';
import {
  appearancePool,
  CheckAnswer,
  findAppearances,
  longEnough,
  matchFound,
  RECHECK_STATE,
  type CheckCandidate,
  type FinderNet,
  type Judge,
} from '../src/people-appearances';
import {
  blockedShowsOf,
  checkFollowAppearances,
  deliverAppearance,
  deliverFollows,
  wanted,
  withdrawFollowDeliveries,
  DEFAULT_FOLLOW_OPTIONS,
} from '../src/people-follow';
import { sourceKey } from '../src/people-sources';
import { eraseAccountData } from '../src/portability';
import type { Env } from '../src/types';

/**
 * Follow a person everywhere, stricter (docs/people.md, "Follow a person"): on 20 Dec 2026 a follow
 * of MrBeast brought fan and content-farm videos about him. Candidates now need length and a known
 * or big channel, and Claude's `appearance`; what was delivered before is re-checked once.
 */

const ORIGIN = 'https://api.test';
const OWNER = 'quality-owner';
const FRIEND = 'quality-friend';
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

const AT = new Date(new Date().toISOString().slice(0, 10) + 'T12:00:00.000Z');
const daysAgo = (n: number) => new Date(AT.getTime() - n * 86_400_000).toISOString();
const KEY = 'jimmydonaldson';
const PERSON = { key: KEY, name: 'Jimmy Donaldson', aliases: [], makes: ['MrBeast'] };

/** Five YouTube results for "Jimmy Donaldson", as the search found them on 20 Dec. */
const VIDEOS = [
  {
    id: 'fan00000001',
    title:
      'MrBeast Success Story 🔥 From Zero Views to a Global Empire | Jimmy Donaldson Top Youtuber',
    channel: 'FactsHub777',
    channelId: 'UCfactshub777000000000',
    duration: 'PT8M40S',
    subscribers: '12000',
  },
  {
    id: 'fan00000002',
    title: 'MrBeast : How Jimmy Donaldson Turned YouTube Into a Global Business Empire',
    channel: 'Empyreon Journey',
    channelId: 'UCempyreon000000000000',
    duration: 'PT24M',
    subscribers: '3400',
  },
  {
    id: 'fan00000003',
    title: "SHOCKING Secret: Jimmy Donaldson's Real Wealth",
    channel: 'Real Deal',
    channelId: 'UCrealdeal000000000000',
    duration: 'PT31M',
    subscribers: '2400000',
  },
  {
    id: 'real0000001',
    title: 'Jimmy Donaldson: Inside the Business of MrBeast | Full Interview',
    channel: 'Big Business Podcast',
    channelId: 'UCbigbusiness000000000',
    duration: 'PT2H4M',
    subscribers: '5100000',
  },
  {
    id: 'known000001',
    title: 'Jimmy Donaldson joins us for the whole hour',
    channel: 'Small Known Show',
    channelId: 'UCsmallknown0000000000',
    duration: 'PT58M',
    subscribers: '900',
  },
];

/** A judge that calls clickbait "about" and the rest appearances, counting what it was asked. */
function fakeJudge(asked: CheckCandidate[][]): Judge {
  return async (person, candidates) => {
    expect(person.name).toBe('Jimmy Donaldson');
    asked.push(candidates);
    return candidates.map((candidate) =>
      /secret|success story|how jimmy/i.test(candidate.title)
        ? { verdict: 'about' as const, reason: 'About him, not him taking part.' }
        : { verdict: 'appearance' as const, reason: 'He is the guest.' }
    );
  };
}

describe('candidate rules', () => {
  it('needs 15 minutes, YouTube 3 with clips, a podcast only when its length is known', () => {
    const youtube = { via: 'youtube' as const };
    expect(longEnough({ ...youtube, durationSeconds: 520 })).toBe(false);
    expect(longEnough({ ...youtube, durationSeconds: 520 }, true)).toBe(true);
    expect(longEnough({ ...youtube, durationSeconds: 120 }, true)).toBe(false);
    expect(longEnough({ ...youtube, durationSeconds: null })).toBe(false);
    expect(longEnough({ ...youtube, durationSeconds: 7440 })).toBe(true);
    expect(longEnough({ via: 'itunes', durationSeconds: 600 })).toBe(false);
    expect(longEnough({ via: 'itunes', durationSeconds: null })).toBe(true);
    expect(longEnough({ via: 'podcastindex', durationSeconds: 3600 })).toBe(true);
    const base = { publishedAt: daysAgo(1), thumbnail: null, audioUrl: null };
    const kept = matchFound(
      PERSON,
      [
        {
          ...base,
          url: 'https://y/1',
          title: VIDEOS[0].title,
          show: 'FactsHub777',
          via: 'youtube',
          durationSeconds: 520,
        },
        {
          ...base,
          url: 'https://y/2',
          title: VIDEOS[3].title,
          show: 'Big',
          via: 'youtube',
          durationSeconds: 7440,
        },
      ],
      AT.getTime()
    );
    expect(kept.map((found) => found.url)).toEqual(['https://y/2']);
  });

  it('per follow: clips only for YouTube with clips, and never a blocked show', () => {
    const row = { kind: 'guest' as const, show_name: 'Real Deal', found_via: 'youtube' as const };
    expect(wanted({ ...row, duration_seconds: 600 }, DEFAULT_FOLLOW_OPTIONS)).toBe(false);
    expect(
      wanted({ ...row, duration_seconds: 600 }, { ...DEFAULT_FOLLOW_OPTIONS, clips: true })
    ).toBe(true);
    expect(wanted({ ...row, duration_seconds: 3600 }, DEFAULT_FOLLOW_OPTIONS, ['real deal'])).toBe(
      false
    );
    expect(blockedShowsOf({ options_json: '{"blockedShows":["A",3]}' })).toEqual(['A']);
  });

  it('reads Claude’s answer strictly', () => {
    expect(
      CheckAnswer.safeParse({ verdicts: [{ index: 0, verdict: 'about', reason: 'x' }] }).success
    ).toBe(true);
    expect(
      CheckAnswer.safeParse({ verdicts: [{ index: 0, verdict: 'maybe', reason: 'x' }] }).success
    ).toBe(false);
  });
});

describe('follow a person everywhere, checked', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;

  async function sql(query: string, ...params: unknown[]) {
    return runtime.db
      .prepare(query)
      .bind(...params)
      .run();
  }
  async function rows<T = Json>(query: string, ...params: unknown[]) {
    return (
      await runtime.db
        .prepare(query)
        .bind(...params)
        .all<T>()
    ).results;
  }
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
  const follow = (owner: string, options = '{}') =>
    sql(
      `INSERT OR REPLACE INTO person_follows(owner_id,follow_key,name,aliases_json,makes_json,options_json,created_at,updated_at)
        VALUES(?,?,?,'[]','["MrBeast"]',?,?,?)`,
      owner,
      KEY,
      'Jimmy Donaldson',
      options,
      daysAgo(3),
      daysAgo(3)
    );
  /** An appearance as the finder stored it before the check existed. */
  async function appearance(
    id: string,
    fields: { title: string; show: string; duration: number; via?: string; url?: string }
  ) {
    const url = fields.url ?? `https://www.youtube.com/watch?v=${id.padEnd(11, '0').slice(0, 11)}`;
    const content = await contentIdentity(url);
    await sql(
      `INSERT INTO person_appearances(id,name_key,content_id,url,platform,title,show_name,published_at,duration_seconds,
        thumbnail,audio_url,kind,found_via,first_seen) VALUES(?,?,?,?,?,?,?,?,?,NULL,NULL,'guest',?,?)`,
      id,
      KEY,
      content.id,
      content.url,
      content.platform,
      fields.title,
      fields.show,
      daysAgo(1),
      fields.duration,
      fields.via ?? 'youtube',
      daysAgo(1)
    );
    return content.url;
  }
  /** Delivers an appearance the way the intake did before the check, whatever it is. */
  async function deliverUnchecked(id: string, owner: string) {
    const [row] = await rows(
      `SELECT a.*,f.owner_id,f.follow_key,f.name AS follow_name,f.options_json FROM person_appearances a
        JOIN person_follows f ON f.follow_key=a.name_key WHERE a.id=? AND f.owner_id=?`,
      id,
      owner
    );
    // The old intake brought anything 3 minutes or longer.
    return (await deliverAppearance(env, { ...row, options_json: '{"clips":true}' } as never))
      .itemId as string;
  }
  const status = async (itemId: string) =>
    (await rows('SELECT status FROM personal_items WHERE id=?', itemId))[0]?.status;

  beforeAll(async () => {
    runtime = await runtimeHarness({
      outbound: async () => new Response('offline', { status: 503 }),
    });
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    token = await runtime.token(OWNER);
  });
  afterAll(async () => runtime?.close());

  it('rejects the MrBeast fan channels and delivers the real interview', async () => {
    await follow(OWNER);
    // Zine already knows one small show.
    await sql(
      'INSERT INTO people_sources(key,platform,name,facts_json,facts_digest,seen_at,created_at) VALUES(?,?,?,?,?,?,?)',
      sourceKey('youtube', 'Small Known Show'),
      'youtube',
      'Small Known Show',
      '{}',
      'x',
      daysAgo(1),
      daysAgo(1)
    );
    const channelCalls: string[] = [];
    const net: FinderNet = {
      fetch: async () => Response.json({ results: [] }),
      youtube: async (work) =>
        work(async (path, params) => {
          if (path === 'search')
            return {
              items: VIDEOS.map((video) => ({
                id: { videoId: video.id },
                snippet: {
                  title: video.title,
                  channelTitle: video.channel,
                  channelId: video.channelId,
                  publishedAt: daysAgo(1),
                  description: 'short',
                },
              })),
            };
          if (path === 'videos')
            return {
              items: VIDEOS.map((video) => ({
                id: video.id,
                contentDetails: { duration: video.duration },
                snippet: { description: `Full description of ${video.title}` },
              })),
            };
          channelCalls.push(params.id);
          expect(params.part).toBe('statistics');
          return {
            items: VIDEOS.map((video) => ({
              id: video.channelId,
              statistics: { subscriberCount: video.subscribers },
            })),
          };
        }),
    };
    const found = await findAppearances(env, { at: AT.getTime(), net });
    expect(found).toMatchObject({ searched: 1, youtubeSearches: 1 });
    // The 8-minute one is short; the known show needs no count; one statistics call for the rest.
    expect(channelCalls).toEqual([
      'UCempyreon000000000000,UCrealdeal000000000000,UCbigbusiness000000000',
    ]);
    const stored = await rows(
      'SELECT title,show_name,channel_id,description,verdict FROM person_appearances ORDER BY title'
    );
    expect(stored.map((row) => row.show_name).sort()).toEqual([
      'Big Business Podcast',
      'Real Deal',
      'Small Known Show',
    ]);
    expect(stored.every((row) => row.verdict === null && row.channel_id)).toBe(true);
    expect(stored[0].description).toContain('Full description');
    expect(
      await rows('SELECT channel_id,subscribers FROM person_finder_channels ORDER BY channel_id')
    ).toEqual([
      { channel_id: 'UCbigbusiness000000000', subscribers: 5100000 },
      { channel_id: 'UCempyreon000000000000', subscribers: 3400 },
      { channel_id: 'UCrealdeal000000000000', subscribers: 2400000 },
    ]);

    // Without the key nothing from YouTube is delivered, and that is counted.
    expect(await checkFollowAppearances(env, { at: AT.getTime(), judge: null })).toMatchObject({
      waiting: 3,
      checked: 0,
    });
    expect(await deliverFollows(env, { at: AT, checked: false })).toMatchObject({ delivered: 0 });

    // Claude: the big "SHOCKING Secret" channel is about him; the interviews are appearances.
    const asked: CheckCandidate[][] = [];
    const checked = await checkFollowAppearances(env, {
      at: AT.getTime(),
      judge: fakeJudge(asked),
      net: { fetch },
    });
    expect(checked).toMatchObject({ checked: 3, about: 1, failed: 0 });
    // Batched: one call for the name, with what Zine knows about each candidate.
    expect(asked).toHaveLength(1);
    expect(asked[0].find((c) => c.show === 'Big Business Podcast')).toMatchObject({
      source: 'YouTube',
      minutes: 124,
    });
    expect(
      await rows('SELECT show_name,verdict FROM person_appearances ORDER BY show_name')
    ).toEqual([
      { show_name: 'Big Business Podcast', verdict: 'appearance' },
      { show_name: 'Real Deal', verdict: 'about' },
      { show_name: 'Small Known Show', verdict: 'appearance' },
    ]);
    // Checked once: nothing is asked again.
    await checkFollowAppearances(env, {
      at: AT.getTime(),
      judge: fakeJudge(asked),
      net: { fetch },
    });
    expect(asked).toHaveLength(1);

    expect(await deliverFollows(env, { at: AT, checked: true })).toMatchObject({ delivered: 2 });
    const inbox = await call('/items?status=received&limit=50');
    const arrived = inbox.body.items.filter((entry: Json) => entry.reason);
    expect(arrived.map((entry: Json) => entry.reason.show).sort()).toEqual([
      'Big Business Podcast',
      'Small Known Show',
    ]);
    expect(arrived[0].reason).toMatchObject({ kind: 'person', foundVia: 'youtube' });
    expect(
      responseContract('GET', '/v1/items', 200)!.safeParse(inbox.body).error?.issues ?? []
    ).toEqual([]);
  });

  it('without the key, podcast episodes that pass the rules still arrive', async () => {
    await appearance('pod_long', {
      title: 'Jimmy Donaldson on philanthropy',
      show: 'Giving Pod',
      duration: 3000,
      via: 'itunes',
      url: 'https://podcasts.apple.com/us/podcast/giving/id9?i=1000009',
    });
    expect(await deliverFollows(env, { at: AT, checked: false })).toMatchObject({ delivered: 1 });
    // With the key, an unchecked one waits for the check.
    await appearance('pod_wait', {
      title: 'Jimmy Donaldson, again',
      show: 'Giving Pod',
      duration: 3000,
      via: 'itunes',
      url: 'https://podcasts.apple.com/us/podcast/giving/id9?i=1000010',
    });
    expect(await deliverFollows(env, { at: AT, checked: true })).toMatchObject({ delivered: 0 });
    await sql("DELETE FROM person_appearances WHERE id='pod_wait'");
  });

  it('re-checks what was delivered before, once, taking back only untouched Inbox items', async () => {
    await sql('DELETE FROM person_appearances WHERE verdict IS NULL');
    await sql('DELETE FROM service_state WHERE name=?', RECHECK_STATE);
    await follow(FRIEND);
    const fan = {
      short: await appearance('old_short', {
        title: VIDEOS[0].title,
        show: 'FactsHub777',
        duration: 520,
      }),
      about: await appearance('old_about', {
        title: VIDEOS[1].title,
        show: 'Empyreon Journey',
        duration: 1440,
      }),
      opened: await appearance('old_opened', {
        title: VIDEOS[2].title,
        show: 'Real Deal 2',
        duration: 1900,
      }),
      saved: await appearance('old_saved', {
        title: 'Jimmy Donaldson Success Story part 2',
        show: 'FactsHub777',
        duration: 1900,
      }),
      subscribed: await appearance('old_subbed', {
        title: 'How Jimmy Donaldson spends',
        show: 'Spend Channel',
        duration: 1900,
      }),
      real: await appearance('old_real', {
        title: 'Jimmy Donaldson sits down with us',
        show: 'Long Talks',
        duration: 5400,
      }),
    };
    expect(Object.keys(fan)).toHaveLength(6);
    const items: Record<string, string> = {};
    for (const id of [
      'old_short',
      'old_about',
      'old_opened',
      'old_saved',
      'old_subbed',
      'old_real',
    ])
      items[id] = await deliverUnchecked(id, OWNER);
    const friendShort = await deliverUnchecked('old_short', FRIEND);
    // The owner opened one, saved one, and a subscription brought one too.
    await sql(
      'INSERT INTO item_opens(item_id,owner_id,opened_at) VALUES(?,?,?)',
      items.old_opened,
      OWNER,
      AT.toISOString()
    );
    expect((await call(`/items/${items.old_saved}`, 'PATCH', { status: 'saved' })).status).toBe(
      200
    );
    await sql(
      "INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at) VALUES('occ_sub',?,?,'zine:subscription','subscription','sub_x',?)",
      OWNER,
      items.old_subbed,
      AT.toISOString()
    );

    const asked: CheckCandidate[][] = [];
    const first = await checkFollowAppearances(env, {
      at: AT.getTime(),
      judge: fakeJudge(asked),
      net: { fetch },
    });
    // The short one fails the rules without asking Claude; five go to Claude.
    expect(asked.flat().map((c) => c.title)).not.toContain(VIDEOS[0].title);
    expect(asked.flat()).toHaveLength(5);
    expect(first).toMatchObject({ rechecked: 6, about: 5 });
    expect(
      Object.fromEntries(
        (await rows("SELECT id,verdict FROM person_appearances WHERE id LIKE 'old_%'")).map((r) => [
          r.id,
          r.verdict,
        ])
      )
    ).toEqual({
      old_short: 'about',
      old_about: 'about',
      old_opened: 'about',
      old_saved: 'about',
      old_subbed: 'about',
      old_real: 'appearance',
    });
    // Untouched ones are taken back, for each owner; the rest stay as the owner left them.
    expect(await status(items.old_short)).toBe('dismissed');
    expect(await status(friendShort)).toBe('dismissed');
    expect(await status(items.old_about)).toBe('dismissed');
    expect(await status(items.old_opened)).toBe('received');
    expect(await status(items.old_saved)).toBe('saved');
    expect(await status(items.old_subbed)).toBe('received');
    expect(await status(items.old_real)).toBe('received');
    expect(first.retracted).toBe(3);

    // Idempotent: the next run finds nothing left and marks the step done; then it is skipped.
    const second = await checkFollowAppearances(env, {
      at: AT.getTime(),
      judge: fakeJudge(asked),
      net: { fetch },
    });
    expect(second).toMatchObject({ rechecked: 0, retracted: 0 });
    expect(
      (await rows('SELECT value FROM service_state WHERE name=?', RECHECK_STATE))[0]?.value
    ).toBe('done');
    expect(asked).toHaveLength(1);
    expect(await status(items.old_opened)).toBe('received');
    // Nothing marked `about` reaches anyone again: the friend, who follows too, gets only
    // appearances (the old fan video they already had stays taken back).
    await deliverFollows(env, { at: AT, checked: true });
    expect(
      await rows(
        `SELECT s.appearance_id FROM person_follow_seen s JOIN person_appearances a ON a.id=s.appearance_id
          WHERE s.owner_id=? AND s.item_id IS NOT NULL AND a.verdict<>'appearance'`,
        FRIEND
      )
    ).toEqual([{ appearance_id: 'old_short' }]);
  });

  it('“Not an appearance” dismisses, records it for the owner only, and blocks the show', async () => {
    await appearance('nt_one', {
      title: 'Jimmy Donaldson guest spot',
      show: 'Clickbait Weekly',
      duration: 2400,
    });
    await sql("UPDATE person_appearances SET verdict='appearance' WHERE id='nt_one'");
    const mine = await deliverUnchecked('nt_one', OWNER);
    const theirs = await deliverUnchecked('nt_one', FRIEND);

    // Someone else's item is not found.
    const other = await call('/people/appearances/not-them', 'POST', { itemId: theirs });
    expect(other.status).toBe(404);
    expect(await status(theirs)).toBe('received');
    expect((await call('/people/appearances/not-them', 'POST', { nope: 1 })).status).toBe(422);

    const answer = await call('/people/appearances/not-them', 'POST', { itemId: mine });
    expect(answer.status).toBe(200);
    expect(answer.body).toEqual({ itemId: mine, dismissed: true, blockedShow: 'Clickbait Weekly' });
    expect(
      responseContract('POST', '/v1/people/appearances/not-them', 200)!.safeParse(answer.body).error
        ?.issues ?? []
    ).toEqual([]);
    expect(await status(mine)).toBe('dismissed');
    expect(await rows('SELECT owner_id,show_name FROM person_appearance_rejections')).toEqual([
      { owner_id: OWNER, show_name: 'Clickbait Weekly' },
    ]);
    const [own] = await rows(
      'SELECT options_json FROM person_follows WHERE owner_id=? AND follow_key=?',
      OWNER,
      KEY
    );
    expect(blockedShowsOf(own as never)).toEqual(['Clickbait Weekly']);
    const [friend] = await rows(
      'SELECT options_json FROM person_follows WHERE owner_id=? AND follow_key=?',
      FRIEND,
      KEY
    );
    expect(blockedShowsOf(friend as never)).toEqual([]);

    // Again: still fine, nothing doubles.
    const again = await call('/people/appearances/not-them', 'POST', { itemId: mine });
    expect(again.body).toMatchObject({ dismissed: false, blockedShow: 'Clickbait Weekly' });
    expect(
      blockedShowsOf(
        (await rows('SELECT options_json FROM person_follows WHERE owner_id=?', OWNER))[0] as never
      )
    ).toEqual(['Clickbait Weekly']);

    // A new appearance on that show passes the owner by; the friend still gets it.
    await appearance('nt_two', {
      title: 'Jimmy Donaldson returns',
      show: 'Clickbait Weekly',
      duration: 2400,
    });
    await sql("UPDATE person_appearances SET verdict='appearance' WHERE id='nt_two'");
    expect(await deliverFollows(env, { at: AT, checked: true })).toMatchObject({
      delivered: 1,
      passed: 1,
    });
    const [seen] = await rows(
      "SELECT item_id FROM person_follow_seen WHERE owner_id=? AND appearance_id='nt_two'",
      OWNER
    );
    expect(seen.item_id).toBeNull();

    // Lately honours the same rejection and block: neither shows for the owner, both for the friend.
    const pooled = async (owner: string) =>
      (await appearancePool(env, owner, AT.getTime())).map((item) => item.title);
    expect(await pooled(OWNER)).not.toContain('Jimmy Donaldson returns');
    expect(await pooled(OWNER)).not.toContain('Jimmy Donaldson guest spot');
    expect(await pooled(FRIEND)).toEqual(
      expect.arrayContaining(['Jimmy Donaldson returns', 'Jimmy Donaldson guest spot'])
    );
    // With the Claude key, an unchecked podcast waits for its verdict in Lately too.
    await appearance('nt_pod', {
      title: 'Jimmy Donaldson on the pod',
      show: 'Some Podcast',
      duration: 3600,
      via: 'itunes',
      url: 'https://example.com/nt_pod.mp3',
    });
    expect(await pooled(FRIEND)).toContain('Jimmy Donaldson on the pod');
    expect(
      (await appearancePool({ ...env, ANTHROPIC_API_KEY: 'k' } as Env, FRIEND, AT.getTime())).map(
        (item) => item.title
      )
    ).not.toContain('Jimmy Donaldson on the pod');

    // The follow's own options decide what Lately shows: no clips unless asked, no guest spots
    // once turned off.
    await appearance('nt_clip', { title: 'Jimmy Donaldson clip', show: 'Big Show', duration: 600 });
    await sql("UPDATE person_appearances SET verdict='appearance' WHERE id='nt_clip'");
    expect(await pooled(FRIEND)).not.toContain('Jimmy Donaldson clip');
    await sql(
      "UPDATE person_follows SET options_json=json_set(options_json,'$.clips',json('true')) WHERE owner_id=?",
      FRIEND
    );
    expect(await pooled(FRIEND)).toContain('Jimmy Donaldson clip');
    await sql(
      "UPDATE person_follows SET options_json=json_set(options_json,'$.guests',json('false')) WHERE owner_id=?",
      FRIEND
    );
    expect(await pooled(FRIEND)).toEqual([]);
    await sql(
      "UPDATE person_follows SET options_json=json_set(options_json,'$.guests',json('true')) WHERE owner_id=?",
      FRIEND
    );

    // Two rejections at once from different shows both keep their block.
    for (const [id, show] of [
      ['nt_a', 'Show A'],
      ['nt_b', 'Show B'],
    ]) {
      await appearance(id, { title: `Jimmy Donaldson on ${show}`, show, duration: 2400 });
      await sql("UPDATE person_appearances SET verdict='appearance' WHERE id=?", id);
    }
    const [a, b] = [await deliverUnchecked('nt_a', FRIEND), await deliverUnchecked('nt_b', FRIEND)];
    const friendToken = await runtime.token(FRIEND);
    await Promise.all([
      call('/people/appearances/not-them', 'POST', { itemId: a }, friendToken),
      call('/people/appearances/not-them', 'POST', { itemId: b }, friendToken),
    ]);
    expect(
      blockedShowsOf(
        (await rows('SELECT options_json FROM person_follows WHERE owner_id=?', FRIEND))[0] as never
      ).sort()
    ).toEqual(['Show A', 'Show B']);

    // At the cap the oldest block goes, never the one just made.
    await sql(
      "UPDATE person_follows SET options_json=json_set(options_json,'$.blockedShows',json(?)) WHERE owner_id=?",
      JSON.stringify(Array.from({ length: 100 }, (_, n) => `Old ${n}`)),
      FRIEND
    );
    await appearance('nt_c', {
      title: 'Jimmy Donaldson on Show C',
      show: 'Show C',
      duration: 2400,
    });
    await sql("UPDATE person_appearances SET verdict='appearance' WHERE id='nt_c'");
    const c = await deliverUnchecked('nt_c', FRIEND);
    await call('/people/appearances/not-them', 'POST', { itemId: c }, friendToken);
    const capped = blockedShowsOf(
      (await rows('SELECT options_json FROM person_follows WHERE owner_id=?', FRIEND))[0] as never
    );
    expect(capped).toHaveLength(100);
    expect(capped[0]).toBe('Old 1');
    expect(capped.slice(-2)).toEqual(['Old 99', 'Show C']);

    // A take-back that failed earlier is tried again on the next run, even without the key.
    await appearance('nt_r', { title: 'About Jimmy Donaldson', show: 'Fan Facts', duration: 2400 });
    const left = await deliverUnchecked('nt_r', FRIEND);
    await sql("UPDATE person_appearances SET verdict='about' WHERE id='nt_r'");
    expect(await status(left)).toBe('received');
    const run = await checkFollowAppearances(env, { at: AT.getTime(), judge: null });
    expect(run.retracted).toBe(1);
    expect(await status(left)).toBe('dismissed');

    // Follows no longer bring anything into the Inbox: what they brought, untouched, goes back,
    // whatever the verdict; an opened one stays.
    for (const id of ['nt_w1', 'nt_w2'])
      await appearance(id, { title: `Jimmy Donaldson ${id}`, show: 'Big Show', duration: 3600 });
    await sql("UPDATE person_appearances SET verdict='appearance' WHERE id IN ('nt_w1','nt_w2')");
    const untouched = await deliverUnchecked('nt_w1', FRIEND);
    const opened = await deliverUnchecked('nt_w2', FRIEND);
    // As after identity reconciliation: the seen row points at a retired item, the arrival at
    // the live one. It is still found.
    await sql("UPDATE person_follow_seen SET item_id='itm_retired' WHERE item_id=?", untouched);
    await sql(
      'INSERT INTO item_opens(item_id,owner_id,opened_at) VALUES(?,?,?)',
      opened,
      FRIEND,
      daysAgo(0)
    );
    expect(await withdrawFollowDeliveries(env)).toBeGreaterThanOrEqual(1);
    expect(await status(untouched)).toBe('dismissed');
    expect(await status(opened)).toBe('received');

    await eraseAccountData(env, OWNER);
    expect(
      await rows('SELECT * FROM person_appearance_rejections WHERE owner_id=?', OWNER)
    ).toEqual([]);
  });

  it('applies the candidate rules to rows kept before them that were never delivered', async () => {
    await appearance('legacy_short', {
      title: 'Jimmy Donaldson quick chat',
      show: 'Some Podcast',
      duration: 300,
      via: 'itunes',
      url: 'https://example.com/legacy_short.mp3',
    });
    const asked: CheckCandidate[][] = [];
    await checkFollowAppearances(env, { at: AT.getTime(), judge: fakeJudge(asked) });
    expect(asked.flat().map((candidate) => candidate.title)).not.toContain(
      'Jimmy Donaldson quick chat'
    );
    expect(
      (await rows("SELECT verdict FROM person_appearances WHERE id='legacy_short'"))[0]?.verdict
    ).toBe('about');
  });
});

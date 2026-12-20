import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { deleteItem, save, saveSchema } from '../src/items';
import { responseContract } from '../src/openapi';
import { eraseAccountData } from '../src/portability';
import type { CreatorFacts, Person } from '../src/people-derive';
import { latelyEntries, type LatelyEntry, type PoolItem } from '../src/people-lately';
import {
  fallbackExplanation,
  makeRounds,
  roundsBursts,
  roundsFor,
  roundsKey,
  roundsPicks,
  roundsView,
  validExplanation,
  withoutRounds,
  type Explainer,
  type RoundsBurst,
} from '../src/people-rounds';
import type { Env } from '../src/types';

const AT = Date.parse('2026-12-20T12:00:00.000Z');
const day = (n: number) => new Date(AT - n * 86_400_000).toISOString();

function person(key: string, name: string, extra: Partial<Person> = {}): Person {
  return {
    key,
    parts: [key],
    name,
    image: null,
    makes: [],
    links: [],
    following: true,
    total: 1,
    latestAt: null,
    mentionedIn: [],
    mentioned: 0,
    ...extra,
  };
}
let sequence = 0;
function item(fields: Partial<PoolItem>): PoolItem {
  sequence += 1;
  return {
    contentId: `cnt_${String(sequence).padStart(3, '0')}`,
    url: `https://example.com/${sequence}`,
    platform: 'youtube',
    type: 'video',
    title: null,
    creator: null,
    publishedAt: day(1),
    seenAt: day(1),
    durationSeconds: null,
    thumbnail: null,
    people: [],
    ...fields,
  };
}
const greene = person('m:Robert Greene', 'Robert Greene');
const spot = (creator: string, ago: number, minutes = 60, title = `Robert Greene on ${creator}`) =>
  item({
    title,
    creator,
    publishedAt: day(ago),
    seenAt: day(ago),
    durationSeconds: minutes * 60,
    people: ['Robert Greene'],
  });
const burstsOf = (pool: PoolItem[], people: Person[] = [greene]) =>
  roundsBursts(
    latelyEntries(pool, people, { at: AT }),
    new Map(people.map((one) => [one.key, one])),
    { at: AT }
  );

describe('making the rounds: detection', () => {
  it('needs three distinct shows, with clips folded into their episode', () => {
    // Two shows, one of them with clips: not a burst.
    const two = [
      spot('Modern Wisdom', 2, 112),
      spot('Modern Wisdom', 2, 3, 'Robert Greene clip: power'),
      spot('Modern Wisdom', 1, 4, 'Robert Greene clip: ego'),
      spot('Impact Theory', 3),
    ];
    expect(burstsOf(two)).toEqual([]);
    // A third show makes one, one spot per show, the clips under the full episode.
    const three = [...two, spot('The Diary of a CEO', 5, 91)];
    const [burst] = burstsOf(three);
    expect(burst.entries.map((entry) => entry.item.creator)).toEqual([
      'Modern Wisdom',
      'Impact Theory',
      'The Diary of a CEO',
    ]);
    expect(burst.entries[0].item.durationSeconds).toBe(112 * 60);
    expect(burst.days).toBe(5);
    expect(burst.signature.split(',')).toEqual(
      burst.entries.map((entry) => entry.contentId).sort()
    );
    // Two spellings of one show are one show.
    expect(
      burstsOf([spot('Huberman Lab', 1), spot('huberman lab', 2), spot('Lewis Howes', 3)])
    ).toEqual([]);
  });

  it('keeps to a ten-day window, the busiest one', () => {
    // Three shows spread over twelve days: no ten-day window holds three.
    expect(burstsOf([spot('A Show', 13), spot('B Show', 7), spot('C Show', 1)])).toEqual([]);
    // Four in the last week and one long before: the window holds the four.
    const [burst] = burstsOf([
      spot('Old Show', 13),
      spot('A Show', 6),
      spot('B Show', 4),
      spot('C Show', 2),
      spot('D Show', 1),
    ]);
    expect(burst.entries.map((entry) => entry.item.creator)).toEqual([
      'D Show',
      'C Show',
      'B Show',
      'A Show',
    ]);
    expect(burst.days).toBe(6);
  });

  it('only for people you follow or who may have a Home pick, and only guest spots', () => {
    const stranger = person('m:Robert Greene', 'Robert Greene', { following: false });
    const pool = [spot('A Show', 1), spot('B Show', 2), spot('C Show', 3)];
    expect(burstsOf(pool, [stranger])).toEqual([]);
    const known = { ...stranger, image: 'https://img.example/rg.jpg', total: 4 };
    expect(burstsOf(pool, [known])).toHaveLength(1);
    // Mentions (named in the summary, not the title) are not guest spots.
    const mentions = ['A Show', 'B Show', 'C Show'].map((creator) =>
      item({ title: 'A talk about power', creator, people: ['Robert Greene'] })
    );
    expect(burstsOf(mentions)).toEqual([]);
  });
});

function sampleBurst(): RoundsBurst {
  return burstsOf([
    spot('Modern Wisdom', 2, 112),
    spot('The Diary of a CEO', 3, 91),
    spot('Impact Theory', 4, 70),
    spot('Huberman Lab', 5, 140),
  ])[0];
}

describe('making the rounds: explanation', () => {
  it('keeps only two different picks among the episodes it was given', () => {
    const episodes = [
      { id: 'e1', contentId: 'cnt_a' },
      { id: 'e2', contentId: 'cnt_b' },
      { id: 'e3', contentId: 'cnt_c' },
    ];
    const good = {
      reason: ' around his new book. ',
      picks: [
        { id: 'e2', why: 'The longest, and the only one on how he researches' },
        { id: 'e3', why: 'Different ground: his early jobs' },
      ],
      sameGround: 'Impact Theory mostly retells the opening chapters.',
    };
    expect(validExplanation(good, episodes)).toEqual({
      reason: 'around his new book',
      picks: [
        { contentId: 'cnt_b', why: 'The longest, and the only one on how he researches' },
        { contentId: 'cnt_c', why: 'Different ground: his early jobs' },
      ],
      sameGround: 'Impact Theory mostly retells the opening chapters.',
    });
    expect(validExplanation({ ...good, reason: '' }, episodes)?.reason).toBeNull();
    for (const picks of [
      [good.picks[0]],
      [good.picks[0], good.picks[0]],
      [good.picks[0], { id: 'e9', why: 'Made up' }],
      [good.picks[0], { id: 'e1', why: ' ' }],
      [...good.picks, { id: 'e1', why: 'Three' }],
    ])
      expect(validExplanation({ ...good, picks }, episodes)).toBeNull();
    expect(validExplanation('not json', episodes)).toBeNull();
  });

  it('falls back to the longest and one on a show you follow', () => {
    const burst = sampleBurst();
    const none = fallbackExplanation(burst, () => false);
    expect(none.reason).toBeNull();
    expect(none.picks.map((pick) => pick.why)).toEqual([null, null]);
    const byId = new Map(burst.entries.map((entry) => [entry.contentId, entry.item.creator]));
    // Longest first, then the newest of the rest.
    expect(none.picks.map((pick) => byId.get(pick.contentId))).toEqual([
      'Huberman Lab',
      'Modern Wisdom',
    ]);
    const followed = fallbackExplanation(burst, (show) => show === 'Impact Theory');
    expect(followed.picks.map((pick) => byId.get(pick.contentId))).toEqual([
      'Huberman Lab',
      'Impact Theory',
    ]);
    const view = roundsView(burst, followed);
    expect(view.rest.map((entry) => entry.item.creator)).toEqual([
      'Modern Wisdom',
      'The Diary of a CEO',
    ]);
  });

  it('folds the burst out of the timeline and into one Home pick', () => {
    const pool = [
      spot('Modern Wisdom', 2, 112),
      spot('The Diary of a CEO', 3, 91),
      spot('Impact Theory', 4, 70),
    ];
    const known = { ...greene, image: 'https://img.example/rg.jpg' };
    const people = new Map([[known.key, known]]);
    const entries = latelyEntries(pool, [known], { at: AT });
    const [burst] = roundsBursts(entries, people, { at: AT });
    const view = roundsView(
      burst,
      fallbackExplanation(burst, () => false)
    );
    expect(withoutRounds(entries, [burst])).toEqual([]);
    const picks = roundsPicks(entries, [view], people, new Map<string, CreatorFacts>(), new Set(), {
      at: AT,
    });
    expect(picks).toHaveLength(1);
    expect(picks[0].entry.contentId).toBe(view.picked[0].contentId);
    expect(picks[0].rounds).toEqual({ showCount: 3 });
  });
});

describe('making the rounds: cache and API', () => {
  const ORIGIN = 'https://api.test';
  const OWNER = 'rounds-owner';
  const OTHER = 'rounds-other';
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;
  const claudeAsked: string[] = [];
  let n = 0;

  async function sql(query: string, ...params: unknown[]) {
    await runtime.db
      .prepare(query)
      .bind(...params)
      .run();
  }
  async function item(owner: string, url: string, fields: Record<string, unknown>) {
    const saved = await save(
      env,
      { userId: owner, contributor: 'fixture' },
      saveSchema.parse({ url })
    );
    for (const [field, value] of Object.entries(fields)) {
      n += 1;
      const at = new Date().toISOString();
      await sql(
        'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,?,?,NULL,?,?,?,0,?,?)',
        `enr_rnd${String(n).padStart(4, '0')}`,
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
    return {
      id: saved.body.item.id as string,
      contentId: saved.body.item.contentId as string,
    };
  }
  async function call(path: string) {
    const response = await runtime.mf.dispatchFetch(`${ORIGIN}/v1${path}`, {
      headers: { authorization: `Bearer ${token}` },
    });
    return { status: response.status, body: (await response.json()) as any }; // eslint-disable-line @typescript-eslint/no-explicit-any
  }

  beforeAll(async () => {
    runtime = await runtimeHarness({
      bindings: { ANTHROPIC_API_KEY: 'test-key' },
      outbound: async (request) => {
        if (new URL(request.url).hostname === 'api.anthropic.com') {
          const body = (await request.json()) as { messages: { content: string }[] };
          const asked = body.messages[0].content;
          claudeAsked.push(asked);
          const ids = [...asked.matchAll(/"id": "(e\d+)"/g)].map((match) => match[1]);
          return Response.json({
            id: 'msg_rounds',
            type: 'message',
            role: 'assistant',
            model: 'claude-sonnet-5-5',
            content: [
              {
                type: 'text',
                text: JSON.stringify({
                  reason: 'around her new book',
                  picks: [
                    { id: ids[0], why: 'The longest, and the only one on her research' },
                    { id: ids[1], why: 'Different ground: her early jobs' },
                  ],
                  sameGround: 'The rest retell the opening chapters.',
                }),
              },
            ],
            stop_reason: 'end_turn',
            stop_sequence: null,
            usage: { input_tokens: 10, output_tokens: 10 },
          });
        }
        return new Response('offline', { status: 503 });
      },
    });
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    token = await runtime.token(OWNER);
    const now = new Date().toISOString();
    // A show the owner subscribes to, hosted by Anna Lee: she is someone they follow.
    const hosted: string[] = [];
    for (const k of [1, 2, 3])
      hosted.push(
        (
          await item(OWNER, `https://example.com/two-hosts-${k}`, {
            creator: 'Two Hosts Pod',
            description: `Ep ${k} https://x.com/annalee https://x.com/bomartin`,
            entities: [
              { name: 'Anna Lee', kind: 'person' },
              { name: 'Bo Martin', kind: 'person' },
            ],
          })
        ).id
      );
    await sql(
      "INSERT INTO sources(id,owner_id,identity_key,platform,url,name,created_at) VALUES('src_rnd',?,'url:feed','web','https://pod.example/feed','Two Hosts Pod',?)",
      OWNER,
      now
    );
    await sql(
      "INSERT INTO source_routes(id,source_id,url,kind) VALUES('route_rnd','src_rnd','https://pod.example/feed','feed')"
    );
    await sql(
      "INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) VALUES('sub_rnd',?,'src_rnd','route_rnd',0,'{}','active',?,?,?)",
      OWNER,
      now,
      now,
      now
    );
    await sql(
      "INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at) VALUES('occ_rnd',?,?,'zine:subscription','subscription','sub_rnd',?)",
      OWNER,
      hosted[0],
      now
    );
    // Anna Lee on three other shows, in the owner's own items.
    for (const [show, minutes] of [
      ['North Show', 95],
      ['East Show', 40],
      ['West Show', 60],
    ] as const)
      await item(OWNER, `https://example.com/anna-${show.split(' ')[0].toLowerCase()}`, {
        title: `Anna Lee on ${show}`,
        creator: show,
        durationSeconds: minutes * 60,
        description: `Anna Lee talks about her new book on ${show}.`,
        entities: [{ name: 'Anna Lee', kind: 'person' }],
      });
  });
  afterAll(async () => runtime?.close());

  it('shows one card for someone on the rounds, explained in the background, kept per owner', async () => {
    const first = await call('/people/lately?rounds=1');
    expect(first.status).toBe(200);
    expect(
      responseContract('GET', '/v1/people/lately', 200)!.safeParse(first.body).error?.issues ?? []
    ).toEqual([]);
    const [round] = first.body.rounds;
    expect(round).toMatchObject({ name: 'Anna Lee', showCount: 3, days: 1 });
    expect(round.personId).toMatch(/^per_/);
    expect(round.picks).toHaveLength(2);
    expect(round.rest).toHaveLength(1);
    expect(round.picks[0]).toMatchObject({ kind: 'appeared', title: 'Anna Lee on North Show' });
    expect(round.picks[0].itemId).toMatch(/^itm_/);
    // Folded out of the timeline with rounds=1, still there without it.
    const titles = (body: { entries: { title: string }[] }) => body.entries.map((e) => e.title);
    expect(titles(first.body).filter((title) => title?.startsWith('Anna Lee on'))).toEqual([]);
    const plain = await call('/people/lately');
    expect(titles(plain.body).filter((title) => title?.startsWith('Anna Lee on'))).toHaveLength(3);
    // kind=rounds gives only the cards; other kinds none.
    const only = await call('/people/lately?kind=rounds');
    expect(only.body.entries).toEqual([]);
    expect(only.body.rounds).toHaveLength(1);
    expect((await call('/people/lately?kind=made')).body.rounds).toEqual([]);

    // Claude's explanation arrives after a background call; the owner's items make it theirs.
    let explained = round;
    for (let tries = 0; tries < 40 && !explained.reason; tries++) {
      await new Promise((resolve) => setTimeout(resolve, 100));
      explained = (await call('/people/lately?kind=rounds')).body.rounds[0];
    }
    expect(explained.reason).toBe('around her new book');
    expect(explained.picks.map((pick: { why: string }) => pick.why)).toEqual([
      'The longest, and the only one on her research',
      'Different ground: her early jobs',
    ]);
    expect(explained.sameGround).toBe('The rest retell the opening chapters.');
    expect(claudeAsked).toHaveLength(1);
    expect(claudeAsked[0]).toContain('Anna Lee talks about her new book on North Show.');
    expect(claudeAsked[0]).not.toContain(OWNER);
    const rows = await runtime.db
      .prepare('SELECT owner_id,person,item_ids FROM people_rounds')
      .all<{ owner_id: string | null; person: string; item_ids: string }>();
    expect(rows.results).toHaveLength(1);
    expect(rows.results[0]).toMatchObject({ owner_id: OWNER, person: 'annalee' });
    expect(JSON.parse(rows.results[0].item_ids)).toHaveLength(3);
    // Picks for Home: Anna has no picture, so no Home pick, but the response stays valid.
    const picks = await call('/people/lately/picks');
    expect(
      responseContract('GET', '/v1/people/lately/picks', 200)!.safeParse(picks.body).error
        ?.issues ?? []
    ).toEqual([]);

    // Erased with the account.
    await eraseAccountData(env, OWNER);
    const left = await runtime.db
      .prepare('SELECT COUNT(*) AS n FROM people_rounds')
      .first<{ n: number }>();
    expect(left!.n).toBe(0);
  });

  it('keeps an explanation from public metadata for everyone, an owner one for its owner', async () => {
    const burst = sampleBurst();
    const explainer: Explainer = async ({ episodes }) => ({
      output: {
        reason: 'around his new book',
        picks: [
          { id: episodes[0].id, why: 'One' },
          { id: episodes[1].id, why: 'Two' },
        ],
        sameGround: '',
      },
      model: 'test',
    });
    // Not in the shared public pool (there is none here): the owner's row.
    await makeRounds(env, OTHER, burst, new Map(), explainer);
    expect((await roundsFor(env, OTHER, [burst])).known.get(roundsKey(burst))?.reason).toBe(
      'around his new book'
    );
    expect((await roundsFor(env, 'someone-else', [burst])).known.size).toBe(0);
    expect((await roundsFor(env, 'someone-else', [burst])).missing).toHaveLength(1);
    // Every episode in the shared public pool and none of theirs: one row for everyone.
    await env.ARTIFACTS.put(
      'people-lately/public-v2.json',
      JSON.stringify({
        builtAt: new Date().toISOString(),
        items: burst.entries.map((entry: LatelyEntry) => entry.item),
      })
    );
    await makeRounds(env, OTHER, burst, new Map(), explainer);
    const shared = await runtime.db
      .prepare('SELECT COUNT(*) AS n FROM people_rounds WHERE owner_id IS NULL')
      .first<{ n: number }>();
    expect(shared!.n).toBe(1);
    expect((await roundsFor(env, 'someone-else', [burst])).known.size).toBe(1);
    // A failure is kept as one, so it is not tried again for a day.
    const failing = { ...burst, signature: `${burst.signature},cnt_zzz` };
    await makeRounds(env, OTHER, failing, new Map(), async () => {
      throw new Error('down');
    });
    const after = await roundsFor(env, OTHER, [failing]);
    expect(after.known.size).toBe(0);
    expect(after.missing).toEqual([]);
    // Claude naming an episode it was not given: nothing kept but the failure; the fallback shows.
    const wrong = { ...burst, signature: `${burst.signature},cnt_yyy` };
    await makeRounds(env, OTHER, wrong, new Map(), async () => ({
      output: {
        reason: 'x',
        picks: [
          { id: 'e1', why: 'a' },
          { id: 'e99', why: 'b' },
        ],
        sameGround: '',
      },
      model: 'test',
    }));
    expect((await roundsFor(env, OTHER, [wrong])).known.size).toBe(0);
  });
  /** A burst of these saved items, as Lately would see them. */
  function burstOf(items: { contentId: string }[]) {
    return burstsOf(
      items.map((one, index) => ({
        ...spot(['North Pod', 'East Pod', 'West Pod', 'South Pod'][index], index + 1),
        contentId: one.contentId,
      }))
    )[0];
  }
  const answer: Explainer = async ({ episodes }) => ({
    output: {
      reason: 'around his new book',
      picks: [
        { id: episodes[0].id, why: 'One' },
        { id: episodes[1].id, why: 'Two' },
      ],
      sameGround: '',
    },
    model: 'test',
  });
  async function description(contentId: string, owner: string | null, value: string, priority = 0) {
    n += 1;
    const at = new Date().toISOString();
    await sql(
      'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,?,?,?,NULL,?,?,?,?,?,?)',
      `enr_rnd${String(n).padStart(4, '0')}`,
      contentId,
      owner,
      'description',
      JSON.stringify(value),
      JSON.stringify({ method: 'fixture' }),
      'zine:provider',
      'source',
      priority,
      at,
      at
    );
  }

  it('reads only the provider descriptions the public pool may read', async () => {
    const PRIVATE = 'rounds-private';
    const PUBLIC = 'rounds-public';
    const saved: { id: string; contentId: string }[] = [];
    for (const id of ['rndpriv0001', 'rndpriv0002', 'rndpriv0003'])
      saved.push(await item(PRIVATE, `https://www.youtube.com/watch?v=${id}`, {}));
    // The third also came to someone through a public channel feed.
    const theirs = await item(PUBLIC, 'https://www.youtube.com/watch?v=rndpriv0003', {});
    const at = new Date().toISOString();
    const feed = 'https://www.youtube.com/feeds/videos.xml?channel_id=UCrounds0000000000000000';
    await sql(
      "INSERT INTO sources(id,owner_id,identity_key,platform,url,name,created_at) VALUES('src_rndpub',?,'url:rndpub','youtube',?,'South Pod',?)",
      PUBLIC,
      feed,
      at
    );
    await sql(
      "INSERT INTO source_routes(id,source_id,url,kind) VALUES('route_rndpub','src_rndpub',?,'youtube_feed')",
      feed
    );
    await sql(
      "INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) VALUES('sub_rndpub',?,'src_rndpub','route_rndpub',0,'{}','active',?,?,?)",
      PUBLIC,
      at,
      at,
      at
    );
    await sql(
      "INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at) VALUES('occ_rndpub',?,?,'zine:subscription','subscription','sub_rndpub',?)",
      PUBLIC,
      theirs.id,
      at
    );
    // Recorded for an account whose copy nobody else may read: never read, even ahead of others.
    await description(saved[0].contentId, PRIVATE, 'PRIVATE ONE');
    await description(saved[1].contentId, PRIVATE, 'PRIVATE TWO', 10);
    await description(saved[1].contentId, null, 'Public two');
    await description(saved[2].contentId, PRIVATE, 'PRIVATE THREE', 10);
    await description(saved[2].contentId, PUBLIC, 'Authorized three');
    const burst = burstOf(saved);
    await env.ARTIFACTS.put(
      'people-lately/public-v2.json',
      JSON.stringify({
        builtAt: new Date().toISOString(),
        items: burst.entries.map((entry: LatelyEntry) => entry.item),
      })
    );
    const asked: string[] = [];
    await makeRounds(env, 'rounds-reader', burst, new Map(), async (input) => {
      asked.push(JSON.stringify(input.episodes));
      return answer(input);
    });
    expect(asked).toHaveLength(1);
    expect(asked[0]).not.toContain('PRIVATE');
    expect(asked[0]).toContain('Public two');
    expect(asked[0]).toContain('Authorized three');
    // Only public-pool metadata was read: one row for everyone.
    expect(
      (await roundsFor(env, 'someone-else', [burst])).known.get(roundsKey(burst))
    ).toBeTruthy();
  });

  it('never keeps an owner explanation after its item or account is deleted mid-call', async () => {
    const owner = 'rounds-fence';
    const saved: { id: string; contentId: string }[] = [];
    for (const name of ['north', 'east', 'west'])
      saved.push(await item(owner, `https://example.com/fence-${name}`, {}));
    const owned = new Map(saved.map((one) => [one.contentId, { id: one.id, status: 'saved' }]));
    const burst = burstOf(saved);
    const rows = async () =>
      (await runtime.db
        .prepare('SELECT COUNT(*) AS n FROM people_rounds WHERE owner_id=?')
        .bind(owner)
        .first<{ n: number }>())!.n;
    // Deleted while Claude is asked: the claim goes with it, and the answer does not bring it back.
    await makeRounds(env, owner, burst, owned, async (input) => {
      await deleteItem(env, owner, saved[0].id);
      return answer(input);
    });
    expect(await rows()).toBe(0);
    // A failure after a deletion is not kept either.
    const others = [...saved.slice(1), await item(owner, 'https://example.com/fence-south', {})];
    const again = burstOf(others);
    const ownedAgain = new Map(
      others.map((one) => [one.contentId, { id: one.id, status: 'saved' }])
    );
    await makeRounds(env, owner, again, ownedAgain, async () => {
      await deleteItem(env, owner, saved[1].id);
      throw new Error('down');
    });
    expect(await rows()).toBe(0);
    // Erased while Claude is asked: nothing of theirs is kept.
    const last: { id: string; contentId: string }[] = [];
    for (const name of ['a', 'b', 'c'])
      last.push(await item(owner, `https://example.com/fence-late-${name}`, {}));
    await makeRounds(
      env,
      owner,
      burstOf(last),
      new Map(last.map((one) => [one.contentId, { id: one.id, status: 'saved' }])),
      async (input) => {
        await eraseAccountData(env, owner);
        return answer(input);
      }
    );
    expect(await rows()).toBe(0);
  });

  it('keeps two people on the same shows apart', async () => {
    const owner = 'rounds-pair';
    const saved: { id: string; contentId: string }[] = [];
    for (const name of ['one', 'two', 'three'])
      saved.push(await item(owner, `https://example.com/pair-${name}`, {}));
    const burst = burstOf(saved);
    const other = { ...burst, person: 'm:Ann Other', name: 'Ann Other' };
    const owned = new Map(saved.map((one) => [one.contentId, { id: one.id, status: 'saved' }]));
    await makeRounds(env, owner, burst, owned, answer);
    await makeRounds(env, owner, other, owned, async ({ episodes }) => ({
      output: {
        reason: 'around her film',
        picks: [
          { id: episodes[2].id, why: 'Three' },
          { id: episodes[1].id, why: 'Two' },
        ],
        sameGround: '',
      },
      model: 'test',
    }));
    const { known } = await roundsFor(env, owner, [burst, other]);
    expect(burst.signature).toBe(other.signature);
    expect(known.get(roundsKey(burst))?.reason).toBe('around his new book');
    expect(known.get(roundsKey(other))?.reason).toBe('around her film');
  });
});

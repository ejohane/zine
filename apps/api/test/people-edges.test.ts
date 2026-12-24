import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { save, saveSchema } from '../src/items';
import { requiredScope } from '../src/permissions';
import { responseContract } from '../src/openapi';
import {
  cohostEdges,
  connectionsOf,
  itemEdges,
  lookupOf,
  nameIndex,
  namesInTitle,
  reasonText,
  recordPeopleEdges,
  suggestionsFrom,
  type Edge,
} from '../src/people-edges';
import {
  creatorFacts,
  derivePeople,
  derivePeopleAndHidden,
  emptyEdits,
  joinKey,
  type CreatorFacts,
  type Person,
} from '../src/people-derive';
import { sourceKey } from '../src/people-sources';
import type { Env } from '../src/types';

const index = nameIndex(['Andrej Karpathy', 'Dwarkesh Patel', 'Sarah Guo', 'Elad Gil', 'Andrew']);
const item = (title: string, extra: Record<string, unknown> = {}) => ({
  contentId: `cnt_${title.length}_${title.slice(0, 6)}`,
  title,
  creator: 'No Priors',
  publishedAt: '2025-03-01T00:00:00.000Z',
  seenAt: '2026-12-01T00:00:00.000Z',
  durationSeconds: 3600,
  ...extra,
});

function person(name: string, extra: Partial<Person> = {}): Person {
  return {
    key: `h:${name}`,
    parts: [`h:${name}`],
    name,
    image: 'xavatar:someone:0123abcd',
    makes: [],
    links: [],
    following: false,
    total: 1,
    latestAt: null,
    mentionedIn: [],
    mentioned: 0,
    ...extra,
  };
}

describe('people edges', () => {
  it('finds whole full names in titles, never a bare first name', () => {
    expect(namesInTitle('Andrej Karpathy & Dwarkesh Patel on AGI', index)).toEqual([
      'Andrej Karpathy',
      'Dwarkesh Patel',
    ]);
    expect(namesInTitle('Andrej talks to Andrew about agents', index)).toEqual([]);
    expect(namesInTitle('ANDREJ KARPATHY: software 3.0', index)).toEqual(['Andrej Karpathy']);
  });

  it('makes guest → host edges, co-guest edges and co-host edges', () => {
    const hosts = ['Sarah Guo', 'Elad Gil'];
    const edges = itemEdges(
      item('Andrej Karpathy and Dwarkesh Patel with Sarah Guo'),
      index,
      hosts
    );
    const hosted = edges.filter((edge) => edge.kind === 'hosted');
    expect(hosted.map((edge) => [edge.aName, edge.bName])).toEqual([
      ['Andrej Karpathy', 'Sarah Guo'],
      ['Andrej Karpathy', 'Elad Gil'],
      ['Dwarkesh Patel', 'Sarah Guo'],
      ['Dwarkesh Patel', 'Elad Gil'],
    ]);
    const together = edges.filter((edge) => edge.kind === 'together');
    expect(together).toHaveLength(1);
    expect([together[0].a, together[0].b]).toEqual(
      [joinKey('Andrej Karpathy'), joinKey('Dwarkesh Patel')].sort()
    );
    expect(edges.every((edge) => edge.at === '2025-03-01T00:00:00.000Z')).toBe(true);
    // A clip adds nothing: the full episode carries the conversation.
    expect(itemEdges(item('Andrej Karpathy', { durationSeconds: 90 }), index, hosts)).toEqual([]);
    // A host named in their own title is not their own guest.
    expect(itemEdges(item('Sarah Guo answers questions'), index, hosts)).toEqual([]);
    const cohosts = cohostEdges('youtube:nopriors', 'No Priors', [...hosts, 'Elad'], 'x');
    expect(cohosts).toHaveLength(1);
    expect(cohosts[0]).toMatchObject({ kind: 'cohost', ref: 'src:youtube:nopriors' });
  });

  it('counts a conversation once and weighs co-hosts above a guest spot', () => {
    const karpathy = person('Andrej Karpathy');
    const lookup = lookupOf([karpathy]);
    const self = new Set([joinKey('Andrej Karpathy')]);
    const edge = (other: string, kind: Edge['kind'], ref: string): Edge => ({
      a: joinKey('Andrej Karpathy'),
      b: joinKey(other),
      aName: 'Andrej Karpathy',
      bName: other,
      kind,
      ref,
      show: 'Show',
      at: '2024-01-01T00:00:00.000Z',
    });
    const ties = connectionsOf(
      [
        edge('Sarah Guo', 'hosted', 'c1'),
        edge('Sarah Guo', 'hosted', 'c1'),
        edge('Sarah Guo', 'hosted', 'c2'),
        edge('Elad Gil', 'cohost', 'src:x'),
      ],
      self,
      lookup
    );
    expect(ties.map((tie) => [tie.name, tie.refs.size, tie.weight])).toEqual([
      ['Elad Gil', 1, 3],
      ['Sarah Guo', 2, 2],
    ]);
  });

  it('suggests people tied to two or more people you follow, with a reason', () => {
    const karpathy = person('Andrej Karpathy', { following: true });
    const dwarkesh = person('Dwarkesh Patel', { following: true });
    const schulman = person('John Schulman');
    const lookup = lookupOf([karpathy, dwarkesh, schulman]);
    const together = (a: string, b: string, ref: string, show: string): Edge => {
      const [x, y] = [a, b].sort((p, q) => joinKey(p).localeCompare(joinKey(q)));
      return {
        a: joinKey(x),
        b: joinKey(y),
        aName: x,
        bName: y,
        kind: 'together',
        ref,
        show,
        at: '2024-01-01T00:00:00.000Z',
      };
    };
    const hosted = (guest: string, host: string, ref: string, show: string): Edge => ({
      a: joinKey(guest),
      b: joinKey(host),
      aName: guest,
      bName: host,
      kind: 'hosted',
      ref,
      show,
      at: '2024-01-01T00:00:00.000Z',
    });
    const edges = [
      together('John Schulman', 'Andrej Karpathy', 'e1', 'Show One'),
      together('John Schulman', 'Andrej Karpathy', 'e2', 'Show Two'),
      hosted('John Schulman', 'Dwarkesh Patel', 'e3', 'Dwarkesh Podcast'),
      // One tie only: not suggested.
      hosted('Andrej Karpathy', 'Sarah Guo', 'e4', 'No Priors'),
      hosted('Andrej Karpathy', 'Sarah Guo', 'e5', 'No Priors'),
      // Two followed people together tells nothing new.
      together('Andrej Karpathy', 'Dwarkesh Patel', 'e6', 'Show One'),
    ];
    const found = suggestionsFrom(edges, lookup);
    expect(found.map((one) => one.name)).toEqual(['John Schulman']);
    expect(found[0]).toMatchObject({
      id: schulman.key,
      weight: 3,
      ties: ['Andrej Karpathy', 'Dwarkesh Patel'],
      reason: 'On 3 shows with Andrej Karpathy and Dwarkesh Patel, both of whom you follow',
    });
    expect(suggestionsFrom(edges, lookup, { minimum: 1 }).map((one) => one.reason)).toContain(
      'Hosted Andrej Karpathy twice on No Priors'
    );
    // Hidden people are never suggested.
    expect(
      suggestionsFrom(
        edges,
        lookupOf([karpathy, dwarkesh, schulman], {
          merges: [],
          splits: [],
          people: new Map([['h:John Schulman', { name: null, hidden: true }]]),
          creators: [],
          links: [],
        })
      )
    ).toEqual([]);
  });

  it('knows people by their original names, follows of the person and hidden real names', () => {
    const facts = (name: string, resolution: CreatorFacts['resolution']): CreatorFacts => ({
      ...creatorFacts({
        name,
        platform: 'youtube',
        kind: 'channel',
        url: null,
        image: null,
        total: 3,
        latestAt: '2026-12-01T00:00:00.000Z',
        following: false,
        samples: [],
      }),
      resolution,
    });
    const jre = facts('PowerfulJRE', {
      kind: 'person',
      people: [{ name: 'Joe Rogan', role: 'owner' }],
    } as CreatorFacts['resolution']);
    const pod = facts('Two Hosts Pod', {
      kind: 'show',
      people: [
        { name: 'Anna Lee', role: 'host' },
        { name: 'Zed Quinn', role: 'host' },
      ],
    } as CreatorFacts['resolution']);
    const edge = (a: string, b: string, ref: string): Edge => ({
      a: joinKey(a),
      b: joinKey(b),
      aName: a,
      bName: b,
      kind: 'hosted',
      ref,
      show: 'Show',
      at: '2024-01-01T00:00:00.000Z',
    });
    // Renamed: still found under the name edges were recorded with.
    const renames = emptyEdits();
    renames.people.set('h:annalee', { name: 'Anna Lee-Park', hidden: false });
    const people = derivePeople([pod], renames);
    const anna = people.find((one) => one.key === 'h:annalee')!;
    expect(anna.name).toBe('Anna Lee-Park');
    expect(lookupOf(people).people.get(joinKey('Anna Lee'))?.key).toBe('h:annalee');
    // Followed everywhere without following their show: they count as followed.
    const edges = [edge('Carla Ruiz', 'Anna Lee', 'c1'), edge('Carla Ruiz', 'Zed Quinn', 'c2')];
    expect(suggestionsFrom(edges, lookupOf(people))).toEqual([]);
    const followed = lookupOf(people, renames, { followed: () => true });
    expect(followed.follows(anna)).toBe(true);
    expect(suggestionsFrom(edges, followed).map((one) => one.name)).toEqual(['Carla Ruiz']);
    // Hiding a channel hides its real owner, under the name edges know him by.
    const hides = emptyEdits();
    hides.people.set('c:powerfuljre', { name: null, hidden: true });
    const { people: shown, hidden } = derivePeopleAndHidden([jre, pod], hides);
    expect(hidden).toContain('Joe Rogan');
    const lookup = lookupOf(shown, hides, { hidden, followed: () => true });
    expect(lookup.hidden.has(joinKey('Joe Rogan'))).toBe(true);
    expect(
      suggestionsFrom(
        [edge('Joe Rogan', 'Anna Lee', 'c3'), edge('Joe Rogan', 'Zed Quinn', 'c4')],
        lookup
      )
    ).toEqual([]);
  });

  it('words reasons from the edges', () => {
    const through = (name: string, refs: [string, string, string | null][]) => ({
      name,
      weight: refs.length,
      refs: new Map(
        refs.map(([ref, role, show]) => [ref, { role: role as 'host', show }] as const)
      ),
    });
    expect(reasonText([through('A B', [['1', 'host', 'Pod']])])).toBe('Hosted A B once on Pod');
    expect(
      reasonText([through('A B', [['1', 'host', 'Pod']]), through('C D', [['2', 'host', 'Pod']])])
    ).toBe('Hosted A B and C D on Pod, both of whom you follow');
    expect(
      reasonText([
        through('A B', [['1', 'guest', 'All-In']]),
        through('C D', [['1', 'guest', 'All-In']]),
        through('E F', [['1', 'guest', 'All-In']]),
      ])
    ).toBe('Was on All-In with A B, C D and E F, all of whom you follow');
    expect(
      reasonText([
        through('A B', [['src:1', 'cohost', 'Pod']]),
        through('C D', [['src:1', 'cohost', 'Pod']]),
      ])
    ).toBe('Co-hosts Pod with A B and C D, both of whom you follow');
  });
});

const ORIGIN = 'https://api.test';
const OWNER = { userId: 'edges-owner', contributor: 'fixture' };
const FRIEND = 'edges-friend';
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

describe('who they talk to', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;
  let sequence = 0;

  async function sql(query: string, ...params: unknown[]) {
    await runtime.db
      .prepare(query)
      .bind(...params)
      .run();
  }
  async function call(path: string) {
    const response = await runtime.mf.dispatchFetch(`${ORIGIN}/v1${path}`, {
      headers: { authorization: `Bearer ${token}` },
    });
    const text = await response.text();
    return { status: response.status, body: (text ? JSON.parse(text) : null) as Json };
  }
  const contract = (path: string, body: unknown) =>
    expect(responseContract('GET', path, 200)!.safeParse(body).error?.issues ?? []).toEqual([]);

  /** An item for `owner`, its fields from the source, optionally from a subscription to `route`. */
  async function item(
    owner: string,
    url: string,
    fields: Record<string, unknown>,
    route?: { url: string; kind: string; platform: string; name: string }
  ) {
    const saved = await save(
      env,
      { userId: owner, contributor: 'fixture' },
      saveSchema.parse({ url })
    );
    for (const [field, value] of Object.entries(fields)) {
      sequence += 1;
      const at = new Date().toISOString();
      await sql(
        'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,?,?,NULL,?,?,?,0,?,?)',
        `enr_edg${String(sequence).padStart(4, '0')}`,
        saved.body.item.contentId,
        field,
        JSON.stringify(value),
        JSON.stringify({ method: 'fixture' }),
        'zine:provider',
        'source',
        at,
        at
      );
    }
    if (route) {
      sequence += 1;
      const n = sequence;
      const at = new Date().toISOString();
      await sql(
        'INSERT INTO sources(id,owner_id,identity_key,platform,url,name,created_at) VALUES(?,?,?,?,?,?,?)',
        `src_edg${n}`,
        owner,
        `url:${route.url}#${n}`,
        route.platform,
        route.url,
        route.name,
        at
      );
      await sql(
        'INSERT INTO source_routes(id,source_id,url,kind) VALUES(?,?,?,?)',
        `route_edg${n}`,
        `src_edg${n}`,
        route.url,
        route.kind
      );
      await sql(
        "INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) VALUES(?,?,?,?,0,'{}','active',?,?,?)",
        `sub_edg${n}`,
        owner,
        `src_edg${n}`,
        `route_edg${n}`,
        at,
        at,
        at
      );
      await sql(
        "INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at) VALUES(?,?,?,'zine:subscription','subscription',?,?)",
        `occ_edg${n}`,
        owner,
        saved.body.item.id,
        `sub_edg${n}`,
        at
      );
    }
    return saved.body.item.id as string;
  }
  const channel = (name: string, id: string) => ({
    url: `https://www.youtube.com/feeds/videos.xml?channel_id=UC${id.padEnd(22, '0')}`,
    kind: 'youtube_feed',
    platform: 'youtube',
    name,
  });
  async function resolved(name: string, kind: string, people: [string, string][]) {
    const at = new Date().toISOString();
    await sql(
      `INSERT INTO people_sources(key,platform,name,facts_json,facts_digest,resolution_json,model,resolved_at,seen_at,created_at)
        VALUES(?,?,?,'{}','x',?,'fixture',?,?,?)
        ON CONFLICT(key) DO UPDATE SET resolution_json=excluded.resolution_json,resolved_at=excluded.resolved_at`,
      sourceKey('youtube', name),
      'youtube',
      name,
      JSON.stringify({
        kind,
        people: people.map(([person, role]) => ({ name: person, role, evidence: 'fixture' })),
      }),
      at,
      at,
      '2023-05-01T00:00:00.000Z'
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

    // The owner follows two shows: one hosted by two people, and one person's own channel.
    await item(
      OWNER.userId,
      'https://www.youtube.com/watch?v=twohosts001',
      { title: 'Episode one', creator: 'Two Hosts Pod' },
      channel('Two Hosts Pod', 'twohosts')
    );
    await item(
      OWNER.userId,
      'https://www.youtube.com/watch?v=bomartin001',
      { title: 'My week', creator: 'Bo Martin' },
      channel('Bo Martin', 'bomartin')
    );
    await resolved('Two Hosts Pod', 'show', [
      ['Anna Lee', 'host'],
      ['Zed Quinn', 'cohost'],
    ]);
    await resolved('Bo Martin', 'person', [['Bo Martin', 'owner']]);
    // Someone who hosts a show of their own, so their name is known to everyone.
    await resolved('Carla Cast', 'show', [['Carla Ruiz', 'host']]);
    // A photo of Carla, found on the web.
    await sql(
      `INSERT INTO people_profiles(key,name,context_json,profile_json,looked_up_at,seen_at,created_at)
        VALUES('carlaruiz','Carla Ruiz','{"name":"Carla Ruiz","sources":[]}',?,?,?,?)`,
      JSON.stringify({
        socials: [],
        photo: { url: 'https://img.example/carla.jpg', page: 'https://carla.example' },
      }),
      new Date().toISOString(),
      new Date().toISOString(),
      new Date().toISOString()
    );

    // Another account's public subscriptions: Carla on both shows, a clip, and a first name.
    const friendChannel = channel('Feed', 'friendsfeed');
    await item(
      FRIEND,
      'https://www.youtube.com/watch?v=carlaonpod1',
      {
        title: 'Carla Ruiz on building tools',
        creator: 'Two Hosts Pod',
        durationSeconds: 3600,
        publishedAt: '2024-02-01T00:00:00.000Z',
      },
      friendChannel
    );
    await item(
      FRIEND,
      'https://www.youtube.com/watch?v=carlaonbo01',
      {
        title: 'Carla Ruiz and Dana Wu on Bo Martin',
        creator: 'Bo Martin',
        durationSeconds: 4000,
        publishedAt: '2025-02-01T00:00:00.000Z',
      },
      friendChannel
    );
    await item(
      FRIEND,
      'https://www.youtube.com/watch?v=carlaclip01',
      { title: 'Carla Ruiz clip', creator: 'Two Hosts Pod', durationSeconds: 60 },
      friendChannel
    );
    await item(
      FRIEND,
      'https://www.youtube.com/watch?v=carlafirst1',
      { title: 'Carla returns', creator: 'Two Hosts Pod', durationSeconds: 3600 },
      friendChannel
    );
  });
  afterAll(async () => runtime?.close());

  it('records edges from public items only, never whose', async () => {
    const first = await recordPeopleEdges(env);
    expect(first.live).toBeGreaterThan(0);
    const rows = (
      await runtime.db
        .prepare('SELECT * FROM people_edges ORDER BY kind,a,b,ref')
        .all<Record<string, string>>()
    ).results;
    const seen = rows.map((row) => `${row.kind}:${row.a_name}>${row.b_name}@${row.show}`);
    expect(seen).toEqual(
      expect.arrayContaining([
        'hosted:Carla Ruiz>Anna Lee@Two Hosts Pod',
        'hosted:Carla Ruiz>Zed Quinn@Two Hosts Pod',
        'hosted:Carla Ruiz>Bo Martin@Bo Martin',
        'cohost:Anna Lee>Zed Quinn@Two Hosts Pod',
      ])
    );
    // Dana Wu hosts nothing anywhere, so the shared names don't know her; the clip and the
    // first name add nothing.
    expect(seen.some((one) => one.includes('Dana'))).toBe(false);
    expect(rows.filter((row) => row.kind === 'hosted')).toHaveLength(3);
    const dump = JSON.stringify(rows);
    for (const owner of [OWNER.userId, FRIEND]) expect(dump).not.toContain(owner);
    const columns = (
      await runtime.db.prepare("SELECT name FROM pragma_table_info('people_edges')").all<{
        name: string;
      }>()
    ).results.map((row) => row.name);
    expect(columns.some((name) => /owner|user/.test(name))).toBe(false);
    // Again within the hour: nothing new is read; the backfill finished on the first run.
    expect(await recordPeopleEdges(env)).toEqual({ live: 0, backfill: 0 });
    expect(
      (await runtime.db.prepare('SELECT COUNT(*) AS n FROM people_edges').first<{ n: number }>())!.n
    ).toBe(rows.length);
    // The history is read again once a day at most, and only for sources resolved since.
    const pass = async () =>
      (await runtime.db
        .prepare("SELECT value FROM service_state WHERE name='people_edges_backfill_pass'")
        .first<{ value: string }>())!.value;
    const ago = (days: number) => new Date(Date.now() - days * 86_400_000).toISOString();
    const resolvedAt = (
      await runtime.db
        .prepare('SELECT key,resolved_at FROM people_sources')
        .all<{ key: string; resolved_at: string }>()
    ).results;
    await sql('UPDATE people_sources SET resolved_at=?', ago(3));
    const before = ago(2);
    await sql("UPDATE service_state SET value=? WHERE name='people_edges_backfill_pass'", before);
    await recordPeopleEdges(env);
    expect(await pass()).toBe(before);
    await sql('UPDATE people_sources SET resolved_at=? WHERE key=?', ago(0), resolvedAt[0].key);
    await recordPeopleEdges(env);
    expect(Date.parse(await pass())).toBeGreaterThan(Date.now() - 60_000);
    expect(
      (await runtime.db
        .prepare("SELECT value FROM service_state WHERE name='people_edges_backfill'")
        .first<{ value: string }>())!.value
    ).toBe('done');
    for (const row of resolvedAt)
      await sql('UPDATE people_sources SET resolved_at=? WHERE key=?', row.resolved_at, row.key);
  });

  it('shows who someone talks to, who has them on, and people to follow through them', async () => {
    expect(requiredScope('GET', '/v1/people/per_x/connections')).toBe('library:read');
    expect(requiredScope('GET', '/v1/people/suggestions')).toBe('library:read');
    const overview = await call('/people');
    const anna = (overview.body.following.people as Json[]).find((p) => p.name === 'Anna Lee')!;
    expect(anna).toBeTruthy();
    const page = await call(`/people/${anna.id}/connections`);
    expect(page.status).toBe(200);
    contract('/v1/people/{personId}/connections', page.body);
    const names = (page.body.people as Json[]).map((p) => p.name);
    expect(names).toEqual(['Zed Quinn', 'Carla Ruiz']);
    const zed = (page.body.people as Json[])[0];
    expect(zed).toMatchObject({ kinds: ['cohost'], following: true, shows: ['Two Hosts Pod'] });
    expect(zed.personId).toMatch(/^per_/);
    const carla = (page.body.people as Json[])[1];
    expect(carla).toMatchObject({ count: 1, kinds: ['hosted'], following: false, personId: null });
    expect(carla.imageUrl).toContain('/v1/img/people/carlaruiz');
    // Carla was on Anna's and Bo's shows, both people the owner follows.
    expect(page.body.suggestions).toEqual([
      expect.objectContaining({
        name: 'Carla Ruiz',
        ties: expect.arrayContaining(['Anna Lee', 'Bo Martin', 'Zed Quinn']),
        reason: 'Was on 2 shows with Anna Lee, Bo Martin and Zed Quinn, all of whom you follow',
      }),
    ]);

    // From the host's side: Carla is among the people Bo Martin talks to; nobody has him on.
    const bo = (overview.body.following.people as Json[]).find((p) => p.name === 'Bo Martin')!;
    const boPage = await call(`/people/${bo.id}/connections`);
    expect((boPage.body.people as Json[]).map((p) => p.name)).toContain('Carla Ruiz');
    expect(boPage.body.hosts).toEqual([]);

    const suggestions = await call('/people/suggestions');
    expect(suggestions.status).toBe(200);
    contract('/v1/people/suggestions', suggestions.body);
    expect((suggestions.body.suggestions as Json[]).map((s) => s.name)).toEqual(['Carla Ruiz']);
  });

  it("adds the owner's own items for their view only", async () => {
    // The owner saved a talk naming Carla with Dana Wu on Bo's channel; Dana is in their People
    // only from their own saves.
    for (const n of [1, 2])
      await item(OWNER.userId, `https://example.com/dana-${n}`, {
        title: `Notes ${n}`,
        creator: `Blog ${n}`,
        entities: [{ name: 'Dana Wu', kind: 'person' }],
      });
    // Worked out from the library as it is now, not the build kept from before these saves.
    await runtime.db.prepare('DELETE FROM people_builds').run();
    const overview = await call('/people?section=network&limit=200');
    const dana = (overview.body.people as Json[]).find((p) => p.name === 'Dana Wu')!;
    expect(dana).toBeTruthy();
    const page = await call(`/people/${dana.id}/connections`);
    contract('/v1/people/{personId}/connections', page.body);
    // From the public pool on the fly: Dana was on Bo's channel, with Carla.
    expect((page.body.hosts as Json[]).map((p) => p.name)).toEqual(['Bo Martin']);
    expect((page.body.people as Json[]).map((p) => p.name).sort()).toEqual([
      'Bo Martin',
      'Carla Ruiz',
    ]);
    // Nothing about Dana was stored in the shared table.
    expect(
      (await runtime.db
        .prepare(
          "SELECT COUNT(*) AS n FROM people_edges WHERE a_name='Dana Wu' OR b_name='Dana Wu'"
        )
        .first<{ n: number }>())!.n
    ).toBe(0);
  });
});

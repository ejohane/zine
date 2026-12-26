import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { contribute } from '../src/enrichment';
import { getHome, homeCard, homeDraftSchema, missedOrder } from '../src/home';
import { getItem } from '../src/items';
import { responseContract } from '../src/openapi';
import type { Env } from '../src/types';

describe('personal Home editorial', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  beforeAll(async () => {
    runtime = await runtimeHarness();
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
  });
  afterAll(async () => runtime?.close());

  type FixtureBody = Awaited<ReturnType<typeof getHome>> & {
    item: { id: string };
    token: string;
    records: { sections: { collections: unknown[] } }[];
  };

  async function call(token: string, path: string, method = 'GET', body?: unknown) {
    const response = await runtime.mf.dispatchFetch(`http://localhost/v1${path}`, {
      method,
      headers: {
        authorization: `Bearer ${token}`,
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    return {
      status: response.status,
      body: (response.status === 204 ? null : await response.json()) as FixtureBody,
    };
  }

  async function saveItems(token: string, prefix: string, count: number) {
    const ids = [];
    for (let index = 0; index < count; index++) {
      const saved = await call(token, '/saves', 'POST', {
        url: `https://example.com/${prefix}-${index}`,
      });
      expect(saved.status).toBe(201);
      const id = saved.body.item.id as string;
      ids.push(id);
      await runtime.db
        .prepare('UPDATE personal_items SET saved_at=? WHERE id=?')
        .bind(new Date(Date.UTC(2026, 10, index + 1)).toISOString(), id)
        .run();
    }
    return ids;
  }

  const daysAgo = (days: number) => new Date(Date.now() - days * 86_400_000).toISOString();
  const ids = (cards: { id: string }[]) => cards.map(({ id }) => id);
  type Section = FixtureBody['sections'][number];
  const missed = (body: FixtureBody) => body.sections.find((section) => section.kind === 'missed');

  /** One save per age, newest first in the returned list order given. */
  async function saveAged(token: string, prefix: string, ages: number[]) {
    const saved = [];
    for (const [index, age] of ages.entries()) {
      const response = await call(token, '/saves', 'POST', {
        url: `https://example.com/${prefix}-${index}`,
      });
      expect(response.status).toBe(201);
      const id = response.body.item.id as string;
      saved.push(id);
      await runtime.db
        .prepare('UPDATE personal_items SET saved_at=? WHERE id=?')
        .bind(daysAgo(age), id)
        .run();
    }
    return saved;
  }

  async function progress(token: string, itemId: string, body: unknown) {
    expect((await call(token, `/items/${itemId}/progress`, 'PATCH', body)).status).toBe(200);
  }

  it('resurfaces old, never-started saves in a last rail that repeats nothing above', async () => {
    const token = await runtime.token('missed-owner');
    const other = await runtime.token('missed-other');
    const fresh = await saveAged(token, 'missed-fresh', [1, 2, 3, 4, 5, 6, 7, 8]);
    const recentish = await saveAged(token, 'missed-recentish', [60, 119]);
    const old = await saveAged(token, 'missed-old', [130, 200, 300, 400, 500, 600, 700, 800]);
    const started = await saveAged(token, 'missed-started', [210, 220, 230, 240]);
    const [unstartedZero, completed, archived, repository] = await saveAged(
      token,
      'missed-excluded',
      [250, 260, 270, 280]
    );
    const foreign = await saveAged(other, 'missed-foreign', [300, 310, 320]);
    for (const itemId of started)
      await progress(token, itemId, { position: 0.3, unit: 'fraction' });
    await progress(token, unstartedZero, { position: 0, unit: 'fraction' });
    await progress(token, completed, { completed: true });
    expect((await call(token, `/items/${archived}`, 'PATCH', { archived: true })).status).toBe(200);
    await runtime.db
      .prepare("UPDATE personal_items SET content_type='repository' WHERE id=?")
      .bind(repository)
      .run();

    const home = (await call(token, '/home')).body;
    expect(responseContract('GET', '/v1/home', 200)?.safeParse(home).success).toBe(true);
    expect(home.sections.map(({ kind }: Section) => kind)).toEqual(['resume', 'recent', 'missed']);
    const rail = missed(home)!;
    expect(rail).toMatchObject({ id: 'missed', kind: 'missed', title: 'The ones that got away' });
    expect(new Set(ids(rail.cards))).toEqual(new Set([...old, unstartedZero]));
    for (const excluded of [...fresh, ...recentish, ...started, completed, archived, repository])
      expect(ids(rail.cards)).not.toContain(excluded);
    expect(ids(rail.cards)).not.toContain(foreign[0]);
    // The other owner's only saves are old, but Just saved already shows them.
    const otherHome = (await call(other, '/home')).body;
    expect(otherHome.sections.map(({ kind }: Section) => kind)).toEqual(['recent']);
    expect(new Set(ids(otherHome.sections[0].cards))).toEqual(new Set(foreign));
    // Stable for the day: every read agrees, card order included.
    expect(ids(missed((await call(token, '/home')).body)!.cards)).toEqual(ids(rail.cards));

    // Cards an edition places above are not repeated, in the preview as on Home.
    const draft = {
      leadBeforeRecent: false,
      collections: [{ title: 'From the shelf', itemIds: old.slice(0, 2) }],
    };
    const preview = (await call(token, '/home/preview', 'POST', draft)).body;
    expect(preview.sections.map(({ kind }: Section) => kind)).toEqual([
      'resume',
      'recent',
      'collection',
      'missed',
    ]);
    expect(new Set(ids(missed(preview)!.cards))).toEqual(new Set([...old.slice(2), unstartedZero]));
    const shown = preview.sections.flatMap((section: Section) => ids(section.cards));
    expect(new Set(shown).size).toBe(shown.length);
  });

  it('has no feed cap: twelve collections of four sit beside full live sections and the rail', async () => {
    const token = await runtime.token('missed-full');
    const owner = 'missed-full';
    const started = await saveAged(token, 'full-started', [50, 51, 52, 53, 54, 55, 56]);
    await saveAged(token, 'full-fresh', [1, 2, 3, 4, 5, 6, 7, 8]);
    const editorial = await saveAged(
      token,
      'full-editorial',
      Array.from({ length: 72 }, (_, index) => 10 + index / 10)
    );
    const old = await saveAged(
      token,
      'full-old',
      Array.from({ length: 14 }, (_, index) => 200 + index)
    );
    for (const itemId of started) await progress(token, itemId, { position: 30, unit: 'seconds' });
    // Cards carry real contributions; articles are stored as R2 artifacts. editorial[5] waits in
    // its collection's backlog.
    const principal = { userId: owner, contributor: 'home-test' };
    const provenance = { method: 'home-test', inputContributionIds: [] };
    for (const itemId of [editorial[0], editorial[5], editorial[6]]) {
      await contribute(env, principal, itemId, {
        field: 'title',
        value: `Title for ${itemId}`,
        category: 'source',
        provenance,
      });
      await contribute(env, principal, itemId, {
        field: 'article',
        value: { text: 'A retained paragraph of article text. '.repeat(80) },
        category: 'source',
        provenance,
      });
    }
    const draft = {
      leadBeforeRecent: false,
      collections: Array.from({ length: 12 }, (_, index) => ({
        title: `Set ${index + 1}`,
        itemIds: editorial.slice(index * 6, index * 6 + 6),
      })),
    };
    const home = (await call(token, '/home/preview', 'POST', draft)).body;
    expect(responseContract('GET', '/v1/home', 200)?.safeParse(home).success).toBe(true);
    expect(home.sections.map(({ kind }: Section) => kind)).toEqual([
      'resume',
      'recent',
      ...Array(12).fill('collection'),
      'missed',
    ]);
    const cardsOf = (kind: string) =>
      home.sections.filter((section: Section) => section.kind === kind);
    expect(cardsOf('resume')[0].cards).toHaveLength(6);
    expect(cardsOf('recent')[0].cards).toHaveLength(5);
    cardsOf('collection').forEach((section: Section, index: number) => {
      expect(ids(section.cards)).toEqual(editorial.slice(index * 6, index * 6 + 4));
      expect(section.backlog).toBe(2);
    });
    const rail = home.sections.at(-1)!;
    expect(rail.cards).toHaveLength(10);
    expect(old).toEqual(expect.arrayContaining(ids(rail.cards)));
    const shown = home.sections.flatMap((section: Section) => ids(section.cards));
    expect(shown).toHaveLength(6 + 5 + 48 + 10);
    expect(new Set(shown).size).toBe(shown.length);
    for (const section of home.sections as Section[])
      if (section.kind !== 'collection') expect(section).not.toHaveProperty('backlog');

    // Read directly to count statements and storage reads, and to compare every card with the
    // card built from the full item.
    let statements = 0;
    let objects = 0;
    const counted = {
      DB: new Proxy(env.DB, {
        get(target, prop) {
          if (prop === 'prepare') statements++;
          const value = Reflect.get(target, prop);
          return typeof value === 'function' ? value.bind(target) : value;
        },
      }),
      ARTIFACTS: new Proxy(env.ARTIFACTS, {
        get(target, prop) {
          if (prop === 'get') objects++;
          const value = Reflect.get(target, prop);
          return typeof value === 'function' ? value.bind(target) : value;
        },
      }),
    } as unknown as Env;
    const direct = await getHome(counted, owner, draft);
    const cards = direct.sections.flatMap((section) => section.cards);
    expect(cards).toHaveLength(69);
    // Four independent reads (a preview reads no stored edition), one eligibility read and one
    // contributions read; none per card here, because no card has a creator record to look up.
    // Only the two shown articles are read; backlog ids are never loaded.
    expect(statements).toBe(6);
    expect(objects).toBe(2);
    expect(cards.find((card) => card.id === editorial[0])?.content).toMatchObject({
      title: `Title for ${editorial[0]}`,
      readMinutes: expect.any(Number),
      preview: expect.stringContaining('A retained paragraph'),
    });
    const sampled = [
      ...direct.sections.map((section) => section.cards[0]),
      ...cards.filter((card) => [editorial[0], editorial[6]].includes(card.id)),
    ];
    for (const card of sampled)
      expect(card).toEqual(homeCard(await getItem(env, owner, card.id, ['article', 'thread'])));

    const sparse = await runtime.token('missed-sparse');
    await saveAged(sparse, 'sparse-old', [200, 300]);
    expect(missed((await call(sparse, '/home')).body)).toBeUndefined();
  });

  it('rotates the rail by UTC day without reshuffling when one candidate leaves', () => {
    const pool = Array.from({ length: 60 }, (_, index) => `itm_${index.toString(16)}`);
    const today = missedOrder('usr_a', '2026-12-03', pool);
    expect(missedOrder('usr_a', '2026-12-03', [...pool].reverse())).toEqual(today);
    expect(new Set(today)).toEqual(new Set(pool));
    expect(missedOrder('usr_a', '2026-12-04', pool).slice(0, 10)).not.toEqual(today.slice(0, 10));
    expect(missedOrder('usr_b', '2026-12-03', pool).slice(0, 10)).not.toEqual(today.slice(0, 10));
    const without = missedOrder(
      'usr_a',
      '2026-12-03',
      pool.filter((itemId) => itemId !== today[3])
    );
    expect(without).toEqual(today.filter((itemId) => itemId !== today[3]));
  });

  it('previews without publication, then removes completed cards from the live edition', async () => {
    const token = await runtime.token('home-owner');
    const saves = await saveItems(token, 'editorial', 10);
    expect(
      (
        await call(token, `/items/${saves[0]}/progress`, 'PATCH', {
          position: 0.4,
          unit: 'fraction',
        })
      ).status
    ).toBe(200);
    const draft = {
      leadBeforeRecent: true,
      collections: [
        { title: 'The first collection', itemIds: saves.slice(1, 4) },
        { title: 'The smaller collection', itemIds: [saves[4], saves[8]] },
      ],
    };
    const preview = await call(token, '/home/preview', 'POST', draft);
    expect(preview.status).toBe(200);
    expect(preview.body.counts).toMatchObject({ saved: 10, inbox: 0 });
    expect(Object.values(preview.body.counts.savedByType).reduce((sum, n) => sum + n, 0)).toBe(10);
    expect(preview.body.sections.map(({ kind }: { kind: string }) => kind)).toEqual([
      'resume',
      'collection',
      'recent',
    ]);
    expect((await call(token, '/home')).body.editionId).toBeNull();

    const published = await call(token, '/home/edition', 'PUT', { draft, expectedEditionId: null });
    expect(published.status).toBe(200);
    const initial = (await call(token, '/home')).body;
    expect(responseContract('GET', '/v1/home', 200)?.safeParse(initial).success).toBe(true);
    expect(initial.sections[1].cards.map(({ id }: { id: string }) => id)).toEqual(
      saves.slice(1, 4)
    );
    for (const itemId of [saves[0], saves[2], saves[9]]) {
      expect(
        (await call(token, `/items/${itemId}/progress`, 'PATCH', { completed: true })).status
      ).toBe(200);
    }
    const current = (await call(token, '/home')).body;
    expect(current.editionId).toBe(published.body.editionId);
    expect(current.generatedAt).toBe(initial.generatedAt);
    expect(current.sections.map(({ kind }: { kind: string }) => kind)).toEqual([
      'collection',
      'recent',
    ]);
    expect(current.sections[0].id).toBe(initial.sections[1].id);
    expect(current.sections[0].cards.map(({ id }: { id: string }) => id)).toEqual([
      saves[1],
      saves[3],
    ]);
    expect(current.sections[1].cards.map(({ id }: { id: string }) => id)).toEqual(
      saves.slice(4, 9).reverse()
    );
    expect(
      await call(token, '/home/edition', 'PUT', { draft, expectedEditionId: current.editionId })
    ).toMatchObject({ status: 409, body: { error: { code: 'home_edition_changed' } } });
    expect((await call(token, '/home')).body.editionId).toBe(current.editionId);
    expect((await call(token, `/items/${saves[1]}`, 'DELETE')).status).toBe(204);
    const exported = await call(token, '/export/homeEdition');
    expect(exported.body.records[0].sections.collections).toEqual([draft.collections[1]]);
  });

  it('isolates ownership, scopes, conflicting publishers, and account erasure', async () => {
    const token = await runtime.token('home-publisher');
    const other = await runtime.token('home-other');
    const saves = await saveItems(token, 'publisher', 2);
    const draft = {
      leadBeforeRecent: false,
      collections: [{ title: 'A pairing', itemIds: saves }],
    };
    const initial = { draft, expectedEditionId: null };
    const foreign = await call(other, '/home/edition', 'PUT', initial);
    expect(foreign.status).toBe(409);
    expect((await call(other, '/home/preview', 'POST', draft)).body.sections).toEqual([]);
    const results = await Promise.all([
      call(token, '/home/edition', 'PUT', initial),
      call(token, '/home/edition', 'PUT', initial),
    ]);
    expect(results.map((response) => response.status).sort()).toEqual([200, 409]);

    const read = await call(token, '/tokens', 'POST', { name: 'Home read' });
    expect((await call(read.body.token, '/home')).status).toBe(200);
    expect((await call(read.body.token, '/home/preview', 'POST', draft)).status).toBe(200);
    expect((await call(read.body.token, '/home/edition', 'PUT', initial)).status).toBe(403);
    expect((await call(token, '/account/data', 'DELETE')).status).toBe(200);
    expect((await call(token, '/home')).body).toEqual({
      editionId: null,
      generatedAt: null,
      sections: [],
      counts: { saved: 0, inbox: 0, savedByType: {} },
    });
  });

  const collections = (body: FixtureBody) =>
    body.sections.filter((section: Section) => section.kind === 'collection');
  const section = (body: FixtureBody, kind: string) =>
    body.sections.find((candidate: Section) => candidate.kind === kind);
  async function read(token: string) {
    const body = (await call(token, '/home')).body;
    expect(responseContract('GET', '/v1/home', 200)?.safeParse(body).success).toBe(true);
    const shown = body.sections.flatMap((candidate: Section) => ids(candidate.cards));
    expect(new Set(shown).size).toBe(shown.length);
    return body;
  }

  it('shows four cards per collection and moves its backlog up as cards are finished or removed', async () => {
    const token = await runtime.token('backlog-owner');
    await saveAged(token, 'backlog-fresh', [1, 2, 3, 4, 5]);
    const deep = await saveAged(
      token,
      'backlog-deep',
      Array.from({ length: 10 }, (_, index) => 10 + index)
    );
    const next = await saveAged(token, 'backlog-next', [30, 31, 32]);
    const draft = {
      leadBeforeRecent: false,
      collections: [
        { title: 'Deep', itemIds: deep },
        { title: 'Next', itemIds: next },
      ],
    };
    expect(
      (await call(token, '/home/edition', 'PUT', { draft, expectedEditionId: null })).status
    ).toBe(200);
    let home = await read(token);
    expect(collections(home).map(({ title, backlog }: Section) => [title, backlog])).toEqual([
      ['Deep', 6],
      ['Next', 0],
    ]);
    expect(ids(collections(home)[0].cards)).toEqual(deep.slice(0, 4));
    const deepId = collections(home)[0].id;

    // Finishing two shown cards: the other two keep their order and the backlog fills in.
    await progress(token, deep[1], { completed: true });
    await progress(token, deep[2], { completed: true });
    home = await read(token);
    expect(ids(collections(home)[0].cards)).toEqual([deep[0], deep[3], deep[4], deep[5]]);
    expect(collections(home)[0].backlog).toBe(4);

    // An archived card leaves the same way.
    expect((await call(token, `/items/${deep[0]}`, 'PATCH', { archived: true })).status).toBe(200);
    home = await read(token);
    expect(ids(collections(home)[0].cards)).toEqual(deep.slice(3, 7));
    expect(collections(home)[0]).toMatchObject({ id: deepId, backlog: 3 });

    // One eligible id left: the collection is omitted and the next one moves up.
    for (const itemId of deep.slice(3, 9)) await progress(token, itemId, { completed: true });
    home = await read(token);
    expect(collections(home).map(({ title }: Section) => title)).toEqual(['Next']);
    expect(ids(collections(home)[0].cards)).toEqual(next);
    expect(home.sections.flatMap((candidate: Section) => ids(candidate.cards))).not.toContain(
      deep[9]
    );

    // Unarchiving brings it back with two cards. Deleting (unsaving) one of its ids removes the
    // whole collection from the stored edition, backlog included: its title may reflect the
    // deleted item's material.
    expect((await call(token, `/items/${deep[0]}`, 'PATCH', { archived: false })).status).toBe(200);
    home = await read(token);
    expect(collections(home).map((candidate: Section) => ids(candidate.cards))).toEqual([
      [deep[0], deep[9]],
      next,
    ]);
    expect((await call(token, `/items/${deep[9]}`, 'DELETE')).status).toBe(204);
    home = await read(token);
    expect(collections(home).map(({ title }: Section) => title)).toEqual(['Next']);
    expect(ids(home.sections.flatMap((candidate: Section) => candidate.cards))).not.toContain(
      deep[0]
    );
  });

  it('shows twelve cards in a grid collection and reports its layout', async () => {
    const token = await runtime.token('grid-owner');
    await saveAged(token, 'grid-fresh', [1, 2, 3, 4, 5]);
    const many = await saveAged(
      token,
      'grid-many',
      Array.from({ length: 15 }, (_, index) => 10 + index)
    );
    const lead = await saveAged(token, 'grid-lead', [40, 41, 42]);
    const draft = {
      leadBeforeRecent: false,
      collections: [
        { title: 'Lead', itemIds: lead, layout: 'spotlight' },
        { title: 'Many', itemIds: many, layout: 'grid' },
      ],
    };
    expect(
      (await call(token, '/home/edition', 'PUT', { draft, expectedEditionId: null })).status
    ).toBe(200);
    const home = await read(token);
    const [first, grid] = collections(home);
    expect(first.layout).toBeUndefined();
    expect(grid).toMatchObject({ title: 'Many', layout: 'grid', backlog: 3 });
    expect(ids(grid.cards)).toEqual(many.slice(0, 12));
    const candidates = await call(token, '/home/candidates?days=30');
    expect(
      (
        candidates.body as unknown as { edition: { collections: { layout?: string }[] } }
      ).edition.collections.map(({ layout }) => layout)
    ).toEqual(['spotlight', 'grid']);
    expect(
      (
        await call(token, '/home/edition', 'PUT', {
          draft: { ...draft, collections: [{ title: 'Bad', itemIds: lead, layout: 'mosaic' }] },
          expectedEditionId: home.editionId,
        })
      ).status
    ).toBe(422);
  });

  it('drops finished, archived and deleted cards from the live sections and the rail', async () => {
    const token = await runtime.token('live-removal');
    const owner = 'live-removal';
    const fresh = await saveAged(token, 'live-fresh', [1, 2, 3, 4, 5, 6, 7, 8]);
    const opened = await saveAged(
      token,
      'live-opened',
      Array.from({ length: 9 }, (_, index) => 30 + index)
    );
    const old = await saveAged(
      token,
      'live-old',
      Array.from({ length: 14 }, (_, index) => 200 + index)
    );
    for (const [index, itemId] of opened.entries()) {
      await progress(token, itemId, { position: 0.2, unit: 'fraction' });
      await runtime.db
        .prepare('UPDATE progress SET updated_at=? WHERE item_id=?')
        .bind(daysAgo(index), itemId)
        .run();
    }
    let home = await read(token);
    expect(home.sections.map(({ kind }: Section) => kind)).toEqual(['resume', 'recent', 'missed']);
    expect(ids(section(home, 'resume')!.cards)).toEqual(opened.slice(0, 6));
    expect(ids(section(home, 'recent')!.cards)).toEqual(fresh.slice(0, 5));
    const today = new Date().toISOString().slice(0, 10);
    let pool = old;
    expect(ids(section(home, 'missed')!.cards)).toEqual(
      missedOrder(owner, today, pool).slice(0, 10)
    );

    const actions: ((itemId: string) => Promise<void>)[] = [
      (itemId) => progress(token, itemId, { completed: true }),
      async (itemId) =>
        expect((await call(token, `/items/${itemId}`, 'PATCH', { archived: true })).status).toBe(
          200
        ),
      // Only inbox arrivals can be dismissed; a saved item is unsaved by deleting it.
      async (itemId) => expect((await call(token, `/items/${itemId}`, 'DELETE')).status).toBe(204),
    ];
    for (const act of actions) {
      const before = home;
      const kinds = ['resume', 'recent', 'missed'];
      const removed = kinds.map((kind) => section(before, kind)!.cards[1].id);
      for (const itemId of removed) await act(itemId);
      home = await read(token);
      const shown = home.sections.flatMap((candidate: Section) => ids(candidate.cards));
      for (const itemId of removed) expect(shown).not.toContain(itemId);
      for (const kind of kinds) {
        const kept = ids(section(before, kind)!.cards).filter((id) => !removed.includes(id));
        const after = ids(section(home, kind)!.cards);
        // Same size, the survivors in their order, the next candidate appended.
        expect(after).toHaveLength(section(before, kind)!.cards.length);
        expect(after.slice(0, kept.length)).toEqual(kept);
      }
      pool = pool.filter((itemId) => !removed.includes(itemId));
      expect(ids(section(home, 'missed')!.cards)).toEqual(
        missedOrder(owner, today, pool).slice(0, 10)
      );
    }
  });

  it('skips collection ids shown live and keeps every edition id out of the rail', async () => {
    const token = await runtime.token('edition-dedupe');
    const fresh = await saveAged(token, 'dedupe-fresh', [1, 2, 3, 4, 5]);
    const [opened] = await saveAged(token, 'dedupe-opened', [40]);
    await progress(token, opened, { position: 0.5, unit: 'fraction' });
    const picks = await saveAged(token, 'dedupe-picks', [10, 11, 12, 13, 14]);
    const old = await saveAged(
      token,
      'dedupe-old',
      Array.from({ length: 6 }, (_, index) => 200 + index)
    );
    const draft = {
      leadBeforeRecent: false,
      collections: [
        {
          title: 'Mixed',
          itemIds: [fresh[0], picks[0], opened, picks[1], picks[2], picks[3], old[0], old[1]],
        },
      ],
    };
    expect(
      (await call(token, '/home/edition', 'PUT', { draft, expectedEditionId: null })).status
    ).toBe(200);
    const home = await read(token);
    expect(ids(section(home, 'resume')!.cards)).toEqual([opened]);
    expect(ids(section(home, 'recent')!.cards)).toContain(fresh[0]);
    expect(collections(home)[0]).toMatchObject({ backlog: 2 });
    expect(ids(collections(home)[0].cards)).toEqual(picks.slice(0, 4));
    // old[0] and old[1] wait in the backlog, so the rail does not burn them.
    expect(new Set(ids(section(home, 'missed')!.cards))).toEqual(new Set(old.slice(2)));
  });

  it('renders a stored edition from before backlogs with four cards per collection', async () => {
    const token = await runtime.token('stored-edition');
    await saveAged(token, 'stored-fresh', [1, 2, 3, 4, 5]);
    const picks = await saveAged(
      token,
      'stored-picks',
      Array.from({ length: 10 }, (_, index) => 10 + index)
    );
    const stored = {
      leadBeforeRecent: true,
      collections: [
        { title: 'Eight', itemIds: picks.slice(0, 8) },
        { title: 'Two', itemIds: picks.slice(8) },
      ],
    };
    await runtime.db
      .prepare('INSERT INTO home_editions(owner_id,id,generated_at,sections_json) VALUES(?,?,?,?)')
      .bind('stored-edition', 'hed_stored', '2026-11-01T00:00:00.000Z', JSON.stringify(stored))
      .run();
    const home = await read(token);
    expect(home.sections.map(({ kind }: Section) => kind)).toEqual([
      'collection',
      'recent',
      'collection',
    ]);
    expect(
      collections(home).map((candidate: Section) => [ids(candidate.cards), candidate.backlog])
    ).toEqual([
      [picks.slice(0, 4), 4],
      [picks.slice(8), 0],
    ]);
  });

  it('limits a draft to twenty ids per collection and 120 unique ids per edition', async () => {
    const fake = (start: number, count: number) =>
      Array.from(
        { length: count },
        (_, index) => `itm_${(start + index).toString(16).padStart(8, '0')}`
      );
    const draft = (...sizes: number[]) => {
      let next = 0;
      return {
        leadBeforeRecent: false,
        collections: sizes.map((size, index) => {
          next += size;
          return { title: `C${index}`, itemIds: fake(next - size, size) };
        }),
      };
    };
    const valid = (value: unknown) => homeDraftSchema.safeParse(value).success;
    expect(valid(draft(20))).toBe(true);
    expect(valid(draft(21))).toBe(false);
    expect(valid(draft(20, 20, 20, 20, 20, 20))).toBe(true);
    expect(valid(draft(20, 20, 20, 20, 20, 19, 2))).toBe(false);
    expect(valid(draft(...Array(13).fill(2)))).toBe(false);
    expect(valid(draft(1))).toBe(false);
    const duplicated = draft(3, 3);
    duplicated.collections[1].itemIds[2] = duplicated.collections[0].itemIds[0];
    expect(valid(duplicated)).toBe(false);

    const token = await runtime.token('draft-limits');
    expect((await call(token, '/home/preview', 'POST', draft(21))).status).toBe(422);
    expect((await call(token, '/home/preview', 'POST', draft(20, 20, 20, 20, 20, 20))).status).toBe(
      200
    );
    const saves = await saveAged(
      token,
      'limits',
      Array.from({ length: 20 }, (_, index) => 10 + index)
    );
    const full = { leadBeforeRecent: false, collections: [{ title: 'Twenty', itemIds: saves }] };
    await progress(token, saves[19], { completed: true });
    expect(
      await call(token, '/home/edition', 'PUT', { draft: full, expectedEditionId: null })
    ).toMatchObject({ status: 409, body: { error: { code: 'home_edition_changed' } } });
    full.collections[0].itemIds = saves.slice(0, 19);
    expect(
      (await call(token, '/home/edition', 'PUT', { draft: full, expectedEditionId: null })).status
    ).toBe(200);
    // Just saved shows the five newest; the collection shows the next four and holds ten.
    const home = await read(token);
    expect(ids(section(home, 'recent')!.cards)).toEqual(saves.slice(0, 5));
    expect(ids(collections(home)[0].cards)).toEqual(saves.slice(5, 9));
    expect(collections(home)[0].backlog).toBe(10);
  });

  it('gives each card the hero fields of its item, under the item’s names, with no extra reads', async () => {
    const owner = 'hero-owner';
    const token = await runtime.token(owner);
    const [article, post] = await saveAged(token, 'hero', [1, 2]);
    const at = new Date().toISOString();
    const add = async (itemId: string, field: string, value: unknown) =>
      runtime.db
        .prepare(
          `INSERT INTO contributions(id,content_id,owner_id,field,value_json,provenance_json,contributor,category,priority,created_at,updated_at)
          SELECT ?,content_id,NULL,?,?,'{"method":"home-test"}','home-test','source',0,?,? FROM personal_items WHERE id=?`
        )
        .bind(
          `enr_${crypto.randomUUID().replaceAll('-', '')}`,
          field,
          JSON.stringify(value),
          at,
          at,
          itemId
        )
        .run();
    await add(article, 'description', 'What the article is about.');
    await add(article, 'publishedAt', '2026-10-01T09:00:00.000Z');
    await add(article, 'chapters', [{ startSeconds: 0, title: 'Intro' }]);
    await runtime.db
      .prepare("UPDATE personal_items SET content_type='post' WHERE id=?")
      .bind(post)
      .run();
    await add(post, 'thread', {
      selectedId: '1',
      posts: [
        { id: '1', author_id: 'a', text: 'Opening post' },
        { id: '2', author_id: 'a', text: 'Second post' },
      ],
    });

    const home = (await call(token, '/home')).body;
    expect(responseContract('GET', '/v1/home', 200)?.safeParse(home).success).toBe(true);
    const cards = home.sections.flatMap((section) => section.cards);
    const card = (itemId: string) => cards.find((candidate) => candidate.id === itemId)!;
    for (const itemId of [article, post]) {
      const item = await getItem(env, owner, itemId);
      expect(card(itemId)).toMatchObject({
        status: item.status,
        archived: item.archived,
        savedAt: item.savedAt,
      });
      expect(card(itemId).content.description).toEqual(item.content.description);
      expect(card(itemId).content.publishedAt).toEqual(item.content.publishedAt);
      expect(card(itemId).enrichment).toEqual({
        fields: item.enrichment.fields.thread ? { thread: item.enrichment.fields.thread } : {},
      });
    }
    expect(card(article)).toMatchObject({
      status: 'saved',
      archived: false,
      content: {
        description: 'What the article is about.',
        publishedAt: '2026-10-01T09:00:00.000Z',
      },
      enrichment: { fields: {} },
    });
    expect(card(article).content).not.toHaveProperty('chapters');
    expect(Object.keys(card(post).enrichment.fields)).toEqual(['thread']);
    expect(card(post).content).toMatchObject({ threadPosts: 2 });
    expect(card(post).content).not.toHaveProperty('thread');
  });

  it('lists edition candidates compactly with their place on Home and the full edition', async () => {
    const token = await runtime.token('candidates-owner');
    const owner = 'candidates-owner';
    const other = await runtime.token('candidates-other');
    const window = await saveAged(token, 'cand-window', [10, 11, 12, 13, 14, 15, 16, 17]);
    const fresh = await saveAged(token, 'cand-fresh', [1, 2]);
    const [old] = await saveAged(token, 'cand-old', [300]);
    const [finished] = await saveAged(token, 'cand-finished', [20]);
    await saveAged(other, 'cand-foreign', [5, 6]);
    await progress(token, finished, { completed: true });
    await progress(token, window[7], { position: 0.5, unit: 'fraction' });
    expect((await call(token, `/items/${window[0]}`, 'PATCH', { tags: ['design'] })).status).toBe(
      200
    );
    const principal = { userId: owner, contributor: 'home-test' };
    const provenance = { method: 'home-test', inputContributionIds: [] };
    await contribute(env, principal, window[0], {
      field: 'title',
      value: 'A considered title',
      category: 'source',
      provenance,
    });
    await contribute(env, principal, window[0], {
      field: 'summary',
      value: 'What it covers. '.repeat(40),
      category: 'source',
      provenance,
    });
    const empty = await call(token, '/home/candidates');
    expect(empty.status).toBe(200);
    expect(responseContract('GET', '/v1/home/candidates', 200)?.safeParse(empty.body).success).toBe(
      true
    );
    const listed = empty.body as unknown as {
      eligible: number;
      edition: unknown;
      window: { truncated: boolean };
      items: {
        id: string;
        title: string | null;
        tags: string[];
        about?: string;
        live?: string;
        started: boolean;
        edition?: { collection: number; shown: boolean };
      }[];
    };
    expect(listed.eligible).toBe(11);
    expect(listed.edition).toBeNull();
    const listedIds = listed.items.map(({ id }) => id);
    // Newest first; finished, foreign and out-of-window saves are absent.
    expect(listedIds).toEqual([...fresh, ...window]);
    const first = listed.items.find(({ id }) => id === window[0])!;
    expect(first).toMatchObject({ title: 'A considered title', tags: ['design'], started: false });
    expect(first).not.toHaveProperty('about');
    const withAbout = (await call(token, '/home/candidates?include=about')).body as unknown as {
      items: { id: string; about?: string }[];
    };
    const about = withAbout.items.find(({ id }) => id === window[0])!.about!;
    expect(about).toContain('What it covers.');
    expect(about.length).toBeLessThanOrEqual(240);
    expect(listed.items.find(({ id }) => id === fresh[0])?.live).toBe('justSaved');
    expect(listed.items.find(({ id }) => id === window[7])).toMatchObject({
      live: 'recentlyOpened',
      started: true,
    });

    // Titles must be plain to preview or publish; stored editions keep reading.
    for (const title of ['Deep work \u2014 notes', 'Rockets \u{1F680}', 'x'.repeat(91)]) {
      const draft = {
        leadBeforeRecent: false,
        collections: [{ title, itemIds: window.slice(0, 2) }],
      };
      expect((await call(token, '/home/preview', 'POST', draft)).status).toBe(422);
      expect(
        (await call(token, '/home/edition', 'PUT', { draft, expectedEditionId: null })).status
      ).toBe(422);
    }
    const draft = {
      leadBeforeRecent: false,
      collections: [
        { title: 'On craft', itemIds: [...window.slice(0, 6), old] },
        { title: 'Also worth it', itemIds: [window[6], fresh[1]] },
      ],
    };
    const published = await call(token, '/home/edition', 'PUT', { draft, expectedEditionId: null });
    expect(published.status).toBe(200);
    const after = (await call(token, '/home/candidates?days=30&limit=4')).body as unknown as {
      window: { truncated: boolean; days: number };
      edition: { id: string; collections: { title: string; itemIds: string[]; dropped: number }[] };
      items: { id: string; edition?: { collection: number; shown: boolean } }[];
    };
    expect(after.window).toMatchObject({ days: 30, truncated: true });
    expect(after.edition.id).toBe((published.body as unknown as { editionId: string }).editionId);
    expect(after.edition.collections[0]).toEqual({
      title: 'On craft',
      itemIds: [...window.slice(0, 6), old],
      dropped: 0,
    });
    // Edition ids outside the window are still listed, with where they sit.
    const placed = new Map(after.items.map((item) => [item.id, item.edition]));
    // Just saved shows the five newest (fresh and window[0..2]), so the collection's top four
    // are window[3..5] and the old save.
    expect(placed.get(old)).toEqual({ collection: 0, shown: true });
    expect(placed.get(window[0])).toEqual({ collection: 0, shown: false });
    expect(placed.get(window[4])).toEqual({ collection: 0, shown: true });
    // fresh[1] shows in Just saved, so "Also worth it" has fewer than two cards and is omitted.
    expect(placed.get(window[6])).toEqual({ collection: 1, shown: false });
    await progress(token, window[1], { completed: true });
    const dropped = (await call(token, '/home/candidates')).body as unknown as typeof after;
    expect(dropped.edition.collections[0].dropped).toBe(1);

    const read = await call(token, '/tokens', 'POST', { name: 'Candidates read' });
    expect((await call(read.body.token, '/home/candidates')).status).toBe(200);
    expect((await call(token, '/home/candidates?days=1')).status).toBe(422);
  });

  it('picks one open save at random, of the types asked for, and never a finished one', async () => {
    const token = await runtime.token('pick-owner');
    const pick = async (query = '') => {
      const response = await call(token, `/home/pick${query}`);
      expect(response.status).toBe(200);
      expect(responseContract('GET', '/v1/home/pick', 200)?.safeParse(response.body).success).toBe(
        true
      );
      return response.body as unknown as { card: { id: string } | null; total: number };
    };
    expect(await pick()).toEqual({ card: null, total: 0 });

    const saved = await saveItems(token, 'pick', 7);
    const [a, b, video, book, finished, archived, repository] = saved;
    await saveItems(await runtime.token('pick-other'), 'pick-foreign', 3);
    const typed = async (itemId: string, type: string) =>
      runtime.db
        .prepare('UPDATE personal_items SET content_type=? WHERE id=?')
        .bind(type, itemId)
        .run();
    for (const itemId of [a, b, finished, archived]) await typed(itemId, 'article');
    await typed(video, 'video');
    await typed(book, 'book');
    await typed(repository, 'repository');
    await progress(token, finished, { completed: true });
    // Started but not finished is still unfinished.
    await progress(token, a, { position: 0.4, unit: 'fraction' });
    expect((await call(token, `/items/${archived}`, 'PATCH', { archived: true })).status).toBe(200);

    // Drawing on with what was shown goes through every open save once, whatever its type.
    const seen: string[] = [];
    for (let draw = 0; draw < 4; draw++) {
      const { card, total } = await pick(seen.length ? `?seen=${seen.join(',')}` : '');
      expect(total).toBe(4);
      seen.push(card!.id);
    }
    expect(new Set(seen)).toEqual(new Set([a, b, video, book]));
    // Then round again, starting with the one shown longest ago.
    expect((await pick(`?seen=${seen.join(',')}`)).card!.id).toBe(seen[0]);

    // One category.
    expect(await pick('?type=video')).toMatchObject({ card: { id: video }, total: 1 });
    expect((await pick(`?type=article&seen=${a}`)).card!.id).toBe(b);
    expect((await pick(`?type=article&seen=${b}`)).card!.id).toBe(a);
    expect(await pick('?type=podcast_episode')).toEqual({ card: null, total: 0 });

    expect((await call(token, '/home/pick?seen=nope')).status).toBe(422);
    const read = await call(token, '/tokens', 'POST', { name: 'Pick read' });
    expect((await call(read.body.token, '/home/pick')).status).toBe(200);
  });

  it('narrows open saves by swiping, and never offers a finished one', async () => {
    const token = await runtime.token('mood-owner');
    type Card = { id: string } | null;
    const mood = async (query = '') => {
      const response = await call(token, `/home/mood${query}`);
      expect(response.status).toBe(200);
      expect(responseContract('GET', '/v1/home/mood', 200)?.safeParse(response.body).success).toBe(
        true
      );
      return response.body as unknown as {
        total: number;
        left: number;
        card: Card;
        onLike: Card;
        onPass: Card;
        finalists: { id: string }[];
        liked: { id: string }[];
      };
    };
    expect(await mood()).toMatchObject({ total: 0, left: 0, card: null, finalists: [], liked: [] });

    const saved = await saveItems(token, 'mood', 12);
    await saveItems(await runtime.token('mood-other'), 'mood-foreign', 3);
    const [finished, video] = saved;
    await progress(token, finished, { completed: true });
    await runtime.db
      .prepare(
        "UPDATE personal_items SET content_type='article' WHERE id IN (SELECT value FROM json_each(?))"
      )
      .bind(JSON.stringify(saved))
      .run();
    await runtime.db
      .prepare("UPDATE personal_items SET content_type='video' WHERE id=?")
      .bind(video)
      .run();

    let state = await mood('?seed=3');
    expect(state).toMatchObject({ total: 11, left: 11, finalists: [] });
    const first = state.card!.id;
    const swipes: string[] = [];
    while (state.card) {
      const liked = swipes.length % 2 === 0;
      const promised = liked ? state.onLike : state.onPass;
      swipes.push(`${state.card.id}:${liked ? 'like' : 'pass'}`);
      state = await mood(`?seed=3&swipes=${swipes.join(',')}`);
      // The card each answer promised is the one that comes.
      expect(state.card?.id).toBe(promised?.id);
      expect(swipes.length).toBeLessThan(11);
    }
    expect(state.finalists.length).toBeGreaterThan(0);
    expect(state.finalists.length).toBeLessThanOrEqual(3);
    expect(state.liked.at(-1)!.id).toBe(first);
    const offered = [...state.finalists, ...state.liked].map(({ id }) => id);
    expect(offered).not.toContain(finished);
    for (const id of offered) expect(saved).toContain(id);

    // One category with a single save goes straight to it.
    expect(await mood('?type=video')).toMatchObject({ card: null, finalists: [{ id: video }] });
    expect((await call(token, '/home/mood?swipes=nope')).status).toBe(422);
    expect((await call(token, '/home/mood?seed=x')).status).toBe(422);
    const read = await call(token, '/tokens', 'POST', { name: 'Mood read' });
    expect((await call(read.body.token, '/home/mood')).status).toBe(200);
  });
});

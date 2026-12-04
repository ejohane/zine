import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { missedOrder, type getHome } from '../src/home';
import { responseContract } from '../src/openapi';

describe('personal Home editorial', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  beforeAll(async () => {
    runtime = await runtimeHarness();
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

  it('caps the rail at ten outside the feed budget and omits it under three', async () => {
    const token = await runtime.token('missed-full');
    const started = await saveAged(token, 'full-started', [50, 51, 52]);
    await saveAged(token, 'full-fresh', [1, 2, 3, 4, 5, 6, 7, 8]);
    const editorial = await saveAged(
      token,
      'full-editorial',
      Array.from({ length: 24 }, (_, index) => 10 + index)
    );
    const old = await saveAged(
      token,
      'full-old',
      Array.from({ length: 14 }, (_, index) => 200 + index)
    );
    for (const itemId of started) await progress(token, itemId, { position: 30, unit: 'seconds' });
    const draft = {
      leadBeforeRecent: false,
      collections: Array.from({ length: 12 }, (_, index) => ({
        title: `Pair ${index + 1}`,
        itemIds: editorial.slice(index * 2, index * 2 + 2),
      })),
    };
    const home = (await call(token, '/home/preview', 'POST', draft)).body;
    const feed = home.sections.filter((section: Section) => section.kind !== 'missed');
    expect(feed.flatMap((section: Section) => section.cards)).toHaveLength(30);
    expect(feed.filter((section: Section) => section.kind === 'collection')).toHaveLength(11);
    const rail = home.sections.at(-1)!;
    expect(rail.kind).toBe('missed');
    expect(rail.cards).toHaveLength(10);
    expect(old).toEqual(expect.arrayContaining(ids(rail.cards)));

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
});

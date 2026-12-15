import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { responseContract } from '../src/openapi';
import { runtimeHarness } from '../scripts/runtime-harness';

type Body = {
  items: { id: string; openedAt: string }[];
  item: { id: string };
  itemId: string;
};

describe('recording opens and listing recently opened', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let request: (
    path: string,
    method?: string,
    body?: unknown,
    owner?: string
  ) => Promise<{
    status: number;
    body: Body;
  }>;
  beforeAll(async () => {
    runtime = await runtimeHarness();
    const tokens = new Map<string, string>();
    request = async (path, method = 'GET', body, owner = 'opens-owner') => {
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

  it('lists open items newest open first, without archived, finished or foreign opens', async () => {
    const ids: string[] = [];
    for (const name of ['first', 'second', 'third', 'finished'])
      ids.push(
        (await request('/v1/saves', 'POST', { url: `https://example.com/open-${name}` })).body.item
          .id
      );
    const [first, second, third, finished] = ids;

    expect((await request('/v1/items/opened')).body).toEqual({ items: [] });
    for (const itemId of [first, second, third, finished]) {
      const opened = await request(`/v1/items/${itemId}/opened`, 'POST');
      expect(opened.status).toBe(200);
      expect(opened.body.itemId).toBe(itemId);
      expect(
        responseContract('POST', '/v1/items/{itemId}/opened', 200)!.safeParse(opened.body).success
      ).toBe(true);
    }
    // Opening again moves an item to the front.
    await request(`/v1/items/${first}/opened`, 'POST');
    await request(`/v1/items/${third}`, 'PATCH', { archived: true });
    await request(`/v1/items/${finished}/progress`, 'PATCH', { completed: true });

    const list = await request('/v1/items/opened?limit=5');
    expect(list.status).toBe(200);
    expect(list.body.items.map((item: { id: string }) => item.id)).toEqual([first, second]);
    expect(list.body.items[0].openedAt).toEqual(expect.any(String));
    expect(responseContract('GET', '/v1/items/opened', 200)!.safeParse(list.body).success).toBe(
      true
    );
    const all = await request('/v1/items/opened?include=finished,readMinutes');
    expect(all.body.items.map((item: { id: string }) => item.id)).toEqual([
      first,
      finished,
      third,
      second,
    ]);
    expect((await request('/v1/items/opened?include=everything')).status).toBe(422);

    expect(
      (await request(`/v1/items/${first}/opened`, 'POST', undefined, 'someone-else')).status
    ).toBe(404);
    expect((await request('/v1/items/opened', 'GET', undefined, 'someone-else')).body).toEqual({
      items: [],
    });
  });

  it('forgets the open when the item is deleted', async () => {
    const itemId = (await request('/v1/saves', 'POST', { url: 'https://example.com/open-deleted' }))
      .body.item.id;
    await request(`/v1/items/${itemId}/opened`, 'POST');
    expect((await request(`/v1/items/${itemId}`, 'DELETE')).status).toBe(204);
    expect((await request(`/v1/items/${itemId}/opened`, 'POST')).status).toBe(404);
    const ids = (await request('/v1/items/opened')).body.items.map(
      (item: { id: string }) => item.id
    );
    expect(ids).not.toContain(itemId);
  });
});

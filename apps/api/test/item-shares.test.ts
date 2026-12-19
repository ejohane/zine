import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { requiredScope } from '../src/permissions';
import { responseContract } from '../src/openapi';

const ORIGIN = 'https://api.test';
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

describe('item shares', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let token: string;
  let otherToken: string;
  let item: string;
  let otherItem: string;

  async function call(path: string, method = 'GET', body?: unknown, bearer: string | null = token) {
    const response = await runtime.mf.dispatchFetch(`${ORIGIN}/v1${path}`, {
      method,
      headers: {
        ...(bearer ? { authorization: `Bearer ${bearer}` } : {}),
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: (text ? JSON.parse(text) : null) as Json };
  }
  const contract = (method: string, path: string, status: number, body: unknown) =>
    expect(responseContract(method, path, status)!.safeParse(body).success).toBe(true);

  beforeAll(async () => {
    runtime = await runtimeHarness();
    token = await runtime.token('share-owner');
    otherToken = await runtime.token('share-reader');
    item = (await call('/saves', 'POST', { url: 'https://example.com/shared-one' })).body.item.id;
    otherItem = (await call('/saves', 'POST', { url: 'https://example.com/not-yours' }, otherToken))
      .body.item.id;
  });
  afterAll(async () => runtime?.close());

  it('needs library:write to make a link', () => {
    expect(requiredScope('POST', '/v1/items/itm_1/share')).toBe('library:write');
  });

  it('makes one link per item that anyone can read without the owner state', async () => {
    const first = await call(`/items/${item}/share`, 'POST', { authorName: 'Erik' });
    expect(first.status).toBe(200);
    contract('POST', '/v1/items/{itemId}/share', 200, first.body);
    expect(first.body.url).toBe(`https://myzine.app/s/${first.body.code}`);

    // Sharing again (no body) gives the same link and keeps the name.
    const again = await call(`/items/${item}/share`, 'POST');
    expect(again.status).toBe(200);
    expect(again.body.code).toBe(first.body.code);

    const shared = await call(`/shared/items/${first.body.code}`, 'GET', undefined, null);
    expect(shared.status).toBe(200);
    contract('GET', '/v1/shared/items/{code}', 200, shared.body);
    expect(shared.body.kind).toBe('item');
    expect(shared.body.author.name).toBe('Erik');
    expect(shared.body.card.content.url).toBe('https://example.com/shared-one');
    expect(shared.body.card.savedAt).toBeNull();
    expect(shared.body.card.progress.position).toBeNull();
    expect(JSON.stringify(shared.body)).not.toContain('share-owner');

    // Another reader can save it to their own library by its URL.
    const saved = await call('/saves', 'POST', { url: shared.body.card.content.url }, otherToken);
    expect([200, 201]).toContain(saved.status);
    expect(saved.body.item.id).not.toBe(item);

    // The link ends with the item.
    expect((await call(`/items/${item}`, 'DELETE')).status).toBe(204);
    expect((await call(`/shared/items/${first.body.code}`, 'GET', undefined, null)).status).toBe(
      404
    );
  });

  it("refuses someone else's item and malformed links", async () => {
    expect((await call(`/items/${otherItem}/share`, 'POST')).status).toBe(404);
    expect((await call('/shared/items/NOT-A-CODE', 'GET', undefined, null)).status).toBe(404);
    expect((await call('/shared/items/abcdefgh23', 'GET', undefined, null)).status).toBe(404);
    expect((await call(`/items/${otherItem}/share`, 'POST', { nope: 1 }, otherToken)).status).toBe(
      422
    );
  });
});

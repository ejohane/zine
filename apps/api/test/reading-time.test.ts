import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';

describe('GET /v1/items?include=readMinutes', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  beforeAll(async () => {
    runtime = await runtimeHarness();
  });
  afterAll(async () => runtime?.close());

  it('adds the reading time to articles kept in full without returning their text', async () => {
    const token = await runtime.token('reading-time-owner');
    const request = async (path: string, method = 'GET', body?: unknown) => {
      const response = await runtime.mf.dispatchFetch(`http://localhost/v1${path}`, {
        method,
        headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        body: body ? JSON.stringify(body) : undefined,
      });
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      return { status: response.status, body: (await response.json()) as any };
    };
    const keep = async (url: string, article: unknown) => {
      const saved = await request('/saves', 'POST', { url });
      const id = saved.body.item.id as string;
      for (const [field, value] of Object.entries({ type: 'article', article })) {
        const written = await request(`/items/${id}/enrichment`, 'POST', {
          field,
          value,
          category: 'source',
          provenance: { method: 'test', inputContributionIds: [] },
        });
        expect(written.status, JSON.stringify(written.body)).toBeLessThan(300);
      }
      return id;
    };
    const text = 'word '.repeat(500);
    const full = await keep('https://example.com/full', { text, coverage: 'complete' });
    const partial = await keep('https://example.com/partial', { text, coverage: 'partial' });

    const contents = async (path: string) => {
      const { body } = await request(path);
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      return new Map<string, any>(body.items.map((item: any) => [item.id, item.content]));
    };
    expect((await contents('/items')).get(full)).not.toHaveProperty('readMinutes');
    for (const include of ['readMinutes', 'post,readMinutes']) {
      const listed = await contents(`/items?include=${include}`);
      expect(listed.get(full).readMinutes).toBe(3);
      expect(listed.get(partial)).not.toHaveProperty('readMinutes');
      for (const content of listed.values()) expect(content).not.toHaveProperty('article');
    }
  });
});

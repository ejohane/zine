import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { Client, StreamableHTTPClientTransport } from '@modelcontextprotocol/client';
import { runtimeHarness } from '../scripts/runtime-harness';

describe('MCP adapter through the official client and Worker HTTP transport', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let client: Client;
  beforeAll(async () => {
    runtime = await runtimeHarness();
    const token = await runtime.token('mcp-owner');
    client = new Client({ name: 'zine-api-verifier', version: '1.0.0' });
    const transport = new StreamableHTTPClientTransport(new URL('http://localhost/mcp'), {
      requestInit: { headers: { authorization: `Bearer ${token}` } },
      fetch: async (input, init) => {
        const request = new Request(input, init);
        const response = await runtime.mf.dispatchFetch(request.url, {
          method: request.method,
          headers: Object.fromEntries(request.headers),
          body: request.body ? await request.arrayBuffer() : undefined,
        });
        return new Response(await response.arrayBuffer(), {
          status: response.status,
          headers: Object.fromEntries(response.headers),
        });
      },
    });
    await client.connect(transport);
  });
  afterAll(async () => {
    await client?.close();
    await runtime?.close();
  });
  it('discovers tools and performs a durable save/read/search over the same REST contract', async () => {
    const tools = await client.listTools();
    expect(tools.tools.some((tool) => tool.name === 'zine_save')).toBe(true);
    const saved = await client.callTool({
      name: 'zine_save',
      arguments: {
        url: 'https://example.com/mcp-test',
        context: { text: 'MCP context' },
        idempotencyKey: 'mcp-save',
      },
    });
    expect(saved.isError).toBe(false);
    const body = saved.structuredContent as {
      status: number;
      result: { item: { id: string }; save: { id: string } };
    };
    expect(body.status).toBe(201);
    const read = await client.callTool({
      name: 'zine_get_item',
      arguments: { itemId: body.result.item.id },
    });
    expect(read.isError).toBe(false);
    const item = (read.structuredContent as { result: { context: { text: string }[] } }).result;
    expect(item.context[0].text).toBe('MCP context');
    const search = await client.callTool({
      name: 'zine_search',
      arguments: { query: 'MCP context', match: 'keyword' },
    });
    expect(
      (search.structuredContent as { result: { items: unknown[] } }).result.items
    ).toHaveLength(1);
  });
  it('keeps credential management outside agent tools and returns API failures as tool errors', async () => {
    const forbidden = await client.callTool({
      name: 'zine_request',
      arguments: { method: 'POST', path: '/v1/tokens', body: { name: 'Agent key' } },
    });
    expect(forbidden.isError).toBe(true);
    const missing = await client.callTool({
      name: 'zine_get_item',
      arguments: { itemId: 'itm_0000000000000000000000000000000000000000' },
    });
    expect(missing.isError).toBe(true);
    expect((missing.structuredContent as { status: number }).status).toBe(404);
  });
  it('authorizes canonical paths before routing encoded or traversing requests', async () => {
    for (const path of [
      '/v1/tokens?probe=1',
      '/v1//tokens',
      '/v1/items/../tokens',
      '/v1/items/%2e%2e/tokens',
      '/v1/%74okens',
      '/v1/items/%2F..%2Ftokens',
      '/v1/items/../account/data',
    ]) {
      const denied = await client.callTool({
        name: 'zine_request',
        arguments: { method: 'POST', path, body: { name: 'Must not be issued' } },
      });
      expect(denied.isError, path).toBe(true);
      expect(denied.structuredContent, path).toBeUndefined();
    }
  });
  it('builds a Home edition: candidates with guidance, preview with warnings, guarded publish', async () => {
    const prompts = await client.listPrompts();
    expect(prompts.prompts.map(({ name }) => name)).toContain('daily_home_edition');
    const prompt = await client.getPrompt({ name: 'daily_home_edition' });
    expect(JSON.stringify(prompt.messages)).toContain('zine_home_candidates');
    const ids: string[] = [];
    for (let index = 0; index < 9; index++) {
      const saved = await client.callTool({
        name: 'zine_save',
        arguments: { url: `https://example.com/mcp-home-${index}` },
      });
      ids.push((saved.structuredContent as { result: { item: { id: string } } }).result.item.id);
    }
    const candidates = await client.callTool({ name: 'zine_home_candidates', arguments: {} });
    expect(candidates.isError).toBe(false);
    const listed = candidates.structuredContent as {
      guidance: string;
      edition: null;
      columns: string[];
      rows: unknown[][];
    };
    expect(listed.guidance).toContain('# Daily Home edition');
    expect(listed.edition).toBeNull();
    expect(listed.columns.slice(0, 3)).toEqual(['id', 'type', 'savedOn']);
    expect(listed.rows.map((row) => row[0])).toEqual(expect.arrayContaining(ids));
    const newest = listed.rows.find((row) => row[0] === ids[8])!;
    expect(newest[listed.columns.indexOf('live')]).toBe('justSaved');
    expect(newest[listed.columns.indexOf('fresh')]).toBe(true);
    expect(listed.guidance).toContain('last 14 days');
    expect(newest[listed.columns.indexOf('about')]).toBeNull();
    // The five newest show in Just saved; the four oldest make a collection.
    const draft = {
      leadBeforeRecent: false,
      collections: [{ title: 'Older saves', itemIds: ids.slice(0, 4) }],
    };
    const preview = await client.callTool({ name: 'zine_home_edition', arguments: { draft } });
    expect(preview.isError).toBe(false);
    const previewed = preview.structuredContent as {
      mode: string;
      warnings: string[];
      sections: { kind: string; title: string; cards: { id: string }[] }[];
    };
    expect(previewed.mode).toBe('preview');
    expect(previewed.sections.find(({ kind }) => kind === 'collection')?.cards).toHaveLength(4);
    expect(previewed.warnings).toEqual([
      '"Older saves" leads with a card that has no image.',
      '"Older saves" shows only one format (article).',
    ]);
    const unguarded = await client.callTool({
      name: 'zine_home_edition',
      arguments: { mode: 'publish', draft },
    });
    expect(unguarded.isError).toBe(true);
    const dashed = await client.callTool({
      name: 'zine_home_edition',
      arguments: {
        mode: 'publish',
        expectedEditionId: null,
        draft: { ...draft, collections: [{ ...draft.collections[0], title: 'Old \u2014 saves' }] },
      },
    });
    expect(dashed.isError).toBe(true);
    const published = await client.callTool({
      name: 'zine_home_edition',
      arguments: { mode: 'publish', draft, expectedEditionId: null },
    });
    expect(published.isError).toBe(false);
    const { editionId } = (published.structuredContent as { published: { editionId: string } })
      .published;
    expect(editionId).toMatch(/^hed_/);
    const stale = await client.callTool({
      name: 'zine_home_edition',
      arguments: { mode: 'publish', draft, expectedEditionId: null },
    });
    expect(stale.isError).toBe(true);
    expect((stale.structuredContent as { status: number }).status).toBe(409);
    const again = await client.callTool({ name: 'zine_home_candidates', arguments: { days: 30 } });
    expect((again.structuredContent as { edition: { id: string } }).edition.id).toBe(editionId);
  });
  it('builds and publishes a zine: guidance, draft with warnings, read back, guarded republish', async () => {
    const prompts = await client.listPrompts();
    expect(prompts.prompts.map(({ name }) => name)).toContain('zine_editorial');
    const ids: string[] = [];
    for (let index = 0; index < 4; index++) {
      const saved = await client.callTool({
        name: 'zine_save',
        arguments: { url: `https://example.com/mcp-zine-${index}` },
      });
      ids.push((saved.structuredContent as { result: { item: { id: string } } }).result.item.id);
    }
    const listed = await client.callTool({ name: 'zine_list_zines', arguments: {} });
    expect(listed.isError).toBe(false);
    expect((listed.structuredContent as { guidance: string }).guidance).toContain(
      '# Zine editorials'
    );
    type View = {
      republished?: boolean;
      zine: {
        id: string;
        intro: string | null;
        published: { publishedAt: string; publicLink: string | null } | null;
        unpublishedChanges: boolean;
        sections: { title: string; items: { itemId: string; note: string | null }[] }[];
      };
      warnings: string[];
    };
    const created = await client.callTool({
      name: 'zine_create_zine',
      arguments: {
        title: 'Agent picks',
        sections: [
          {
            id: 's1',
            title: 'Worth your time',
            items: ids.slice(0, 2).map((itemId) => ({ itemId })),
          },
        ],
      },
    });
    expect(created.isError).toBe(false);
    const draft = created.structuredContent as View;
    expect(draft.zine.id).toMatch(/^zin_/);
    expect(draft.zine.published).toBeNull();
    expect(draft.warnings).toEqual([
      'The zine has no intro.',
      '"Worth your time" has only 2 item(s); a lead section reads thin.',
      '"Worth your time" leads with an item that has no image.',
      '"Worth your time" has no notes.',
    ]);
    const zineId = draft.zine.id;
    const updated = await client.callTool({
      name: 'zine_update_zine',
      arguments: {
        zineId,
        changes: {
          intro: 'Four things I keep coming back to.',
          sections: [
            {
              id: 's1',
              title: 'Worth your time',
              layout: 'lead',
              items: ids.map((itemId, index) => ({
                itemId,
                note: index === 0 ? 'Start here.' : null,
              })),
            },
          ],
        },
      },
    });
    expect(updated.isError).toBe(false);
    const edited = updated.structuredContent as View;
    expect(edited.zine.sections[0].items.map(({ itemId }) => itemId)).toEqual(ids);
    expect(edited.zine.sections[0].items[0].note).toBe('Start here.');
    expect(edited.warnings).toEqual(['"Worth your time" leads with an item that has no image.']);
    const foreign = await client.callTool({
      name: 'zine_update_zine',
      arguments: {
        zineId,
        changes: {
          sections: [
            {
              id: 's1',
              title: 'Nope',
              items: [{ itemId: 'itm_0000000000000000000000000000000000000000' }],
            },
          ],
        },
      },
    });
    expect(foreign.isError).toBe(true);
    expect((foreign.structuredContent as { status: number }).status).toBe(422);

    const published = await client.callTool({
      name: 'zine_publish_zine',
      arguments: { zineId, authorName: 'Erik' },
    });
    expect(published.isError).toBe(false);
    const first = published.structuredContent as View;
    expect(first.republished).toBe(false);
    expect(first.zine.published?.publishedAt).toBeTruthy();
    // Publishing makes no link: the reader shares from the app.
    expect(first.zine.published?.publicLink).toBeNull();
    expect(first.zine.unpublishedChanges).toBe(false);

    await client.callTool({
      name: 'zine_update_zine',
      arguments: { zineId, changes: { title: 'Agent picks, revised' } },
    });
    const read = await client.callTool({ name: 'zine_get_zine', arguments: { zineId } });
    expect((read.structuredContent as View).zine.unpublishedChanges).toBe(true);
    const unguarded = await client.callTool({ name: 'zine_publish_zine', arguments: { zineId } });
    expect(unguarded.isError).toBe(true);
    const again = await client.callTool({
      name: 'zine_publish_zine',
      arguments: { zineId, republish: true },
    });
    expect(again.isError).toBe(false);
    expect((again.structuredContent as View).republished).toBe(true);
    expect((again.structuredContent as View).zine.unpublishedChanges).toBe(false);
    // The author name from the first publish stays on the copy.
    const link = await client.callTool({
      name: 'zine_request',
      arguments: { method: 'POST', path: `/v1/zines/${zineId}/public-link` },
    });
    const url = (link.structuredContent as { result: { published: { slug: string } } }).result
      .published.slug;
    const shared = await runtime.mf.dispatchFetch(`http://localhost/v1/shared/zines/${url}`);
    const copy = (await shared.json()) as { title: string; author: { name: string } };
    expect(copy.title).toBe('Agent picks, revised');
    expect(copy.author.name).toBe('Erik');
  });
  it('lists recently opened items for a widget in one small, fully keyed result', async () => {
    const tools = await client.listTools();
    const tool = tools.tools.find(({ name }) => name === 'zine_recently_opened');
    expect(tool?.annotations?.readOnlyHint).toBe(true);
    const call = async (args: Record<string, unknown> = {}) => {
      const response = await client.callTool({ name: 'zine_recently_opened', arguments: args });
      expect(response.isError).toBe(false);
      const text = (response.content as { type: string; text: string }[])[0].text;
      expect(JSON.parse(text)).toEqual(response.structuredContent);
      expect(text.length).toBeLessThan(10_000);
      return response.structuredContent as {
        at: string;
        more: boolean;
        items: Record<string, unknown>[];
      };
    };
    const empty = await call();
    expect(empty).toEqual({ at: expect.any(String), items: [], more: false });

    const ids: string[] = [];
    for (const name of ['first', 'second', 'third']) {
      const saved = await client.callTool({
        name: 'zine_save',
        arguments: { url: `https://www.example.com/opened-${name}` },
      });
      ids.push((saved.structuredContent as { result: { item: { id: string } } }).result.item.id);
    }
    const [first, second, third] = ids;
    for (const itemId of ids)
      await client.callTool({
        name: 'zine_request',
        arguments: { method: 'POST', path: `/v1/items/${itemId}/opened` },
      });
    await client.callTool({
      name: 'zine_progress',
      arguments: { itemId: second, progress: { position: 0.4, unit: 'fraction' } },
    });
    await client.callTool({
      name: 'zine_progress',
      arguments: { itemId: third, progress: { completed: true } },
    });

    const one = await call({ limit: 1 });
    expect(one.items.map(({ id }) => id)).toEqual([second]);
    expect(one.more).toBe(true);
    expect(one.items[0]).toEqual({
      id: second,
      title: expect.any(String),
      creator: null,
      type: 'article',
      source: 'example.com',
      url: `https://myzine.app/item/${second}`,
      sourceUrl: 'https://www.example.com/opened-second',
      imageUrl: null,
      lastOpenedAt: expect.any(String),
      savedAt: expect.any(String),
      progress: 0.4,
      durationSeconds: null,
      readingMinutes: null,
      finished: false,
    });

    const open = await call();
    expect(open.items.map(({ id }) => id)).toEqual([second, first]);
    expect(open.more).toBe(false);

    const all = await call({ includeFinished: true, limit: 12 });
    expect(all.items.map(({ id }) => id)).toEqual([third, second, first]);
    expect(all.items[0]).toMatchObject({ finished: true, progress: 1 });

    const invalid = await client.callTool({
      name: 'zine_recently_opened',
      arguments: { limit: 13 },
    });
    expect(invalid.isError).toBe(true);
  });
});

import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { itemImageUrl } from '../src/image-proxy';
import { responseContract } from '../src/openapi';

const ORIGIN = 'https://api.test';
const ARTICLE_TEXT = 'Readable article text for the share sheet preview. '.repeat(120);
const PREVIEW_KEYS = [
  'url',
  'platform',
  'type',
  'title',
  'creator',
  'creatorImageUrl',
  'thumbnailUrl',
  'siteName',
  'description',
  'durationSeconds',
  'readingTimeMinutes',
].sort();
/** Tables a save writes; a preview must leave every one of them untouched. */
const SAVE_TABLES = [
  'personal_items',
  'content_items',
  'save_occurrences',
  'jobs',
  'idempotency',
  'contributions',
  'item_tags',
  'context_entries',
  'enrichment_components',
  'search_documents',
  'collection_members',
];
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

describe('share sheet endpoints: save preview and tag list', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let token: string;
  const upstream: string[] = [];

  const outbound = async (request: Request) => {
    const url = new URL(request.url);
    if (url.hostname === 'cloudflare-dns.com')
      return Response.json({
        Status: 0,
        Answer: url.searchParams.get('type') === 'AAAA' ? [] : [{ type: 1, data: '93.184.216.34' }],
      });
    upstream.push(url.hostname + url.pathname);
    expect(request.headers.get('authorization')).toBeNull();
    if (url.hostname === 'article.example')
      return new Response(
        `<html lang="en"><head><title>Fallback title</title>
        <meta property="og:title" content="A previewed article">
        <meta property="og:description" content="What the article is about">
        <meta name="author" content="Ada Author">
        <meta property="og:image" content="https://images.example/cover.jpg">
        <link rel="icon" type="image/png" href="https://images.example/icon.png">
        </head><body><article><h1>A previewed article</h1><p>${ARTICLE_TEXT}</p></article></body></html>`,
        { headers: { 'content-type': 'text/html' } }
      );
    if (url.hostname === 'broken.example') return new Response('unavailable', { status: 500 });
    if (url.hostname === 'slow.example') {
      await new Promise((resolve) => setTimeout(resolve, 6000));
      return new Response('<html><head><title>Too late</title></head></html>', {
        headers: { 'content-type': 'text/html' },
      });
    }
    throw new Error(`Unexpected upstream ${url.hostname}${url.pathname}`);
  };

  async function call(
    path: string,
    method = 'GET',
    body?: unknown,
    as: string | null = token,
    origin = ORIGIN
  ) {
    const response = await runtime.mf.dispatchFetch(`${origin}/v1${path}`, {
      method,
      headers: {
        ...(as === null ? {} : { authorization: `Bearer ${as}` }),
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: (text ? JSON.parse(text) : null) as Json };
  }
  const preview = (body: unknown, as: string | null = token) =>
    call('/saves/preview', 'POST', body, as);
  async function counts() {
    const result: Record<string, number> = {};
    for (const table of SAVE_TABLES)
      result[table] = (await runtime.db
        .prepare(`SELECT COUNT(*) AS n FROM ${table}`)
        .first<number>('n'))!;
    return result;
  }
  async function scopedToken(session: string, scopes: string[]) {
    const created = await call('/tokens', 'POST', { name: 'Share sheet fixture', scopes }, session);
    expect(created.status).toBe(201);
    return created.body.token as string;
  }

  beforeAll(async () => {
    runtime = await runtimeHarness({ outbound });
    token = await runtime.token('share-owner');
  });
  afterAll(async () => runtime?.close());

  it('requires authentication for both routes', async () => {
    expect((await preview({ url: 'https://article.example/a' }, null)).status).toBe(401);
    expect((await call('/tags', 'GET', undefined, null)).status).toBe(401);
  });

  it('needs the save capability to preview and the read capability to list tags', async () => {
    const session = await runtime.token('share-scopes');
    const reader = await scopedToken(session, ['library:read']);
    const writer = await scopedToken(session, ['library:write']);
    expect(await preview({ url: 'https://broken.example/scoped' }, reader)).toMatchObject({
      status: 403,
      body: { error: { code: 'insufficient_scope', details: { requiredScope: 'library:write' } } },
    });
    expect((await preview({ url: 'https://broken.example/scoped' }, writer)).status).toBe(200);
    expect(await call('/tags', 'GET', undefined, writer)).toMatchObject({
      status: 403,
      body: { error: { details: { requiredScope: 'library:read' } } },
    });
    expect(await call('/tags', 'GET', undefined, reader)).toEqual({
      status: 200,
      body: { tags: [] },
    });
  });

  it('rejects what a save would reject, with the same code, and validates its body', async () => {
    for (const url of [
      'https://www.youtube.com/about',
      'https://open.spotify.com/concert/123',
      'http://localhost/private',
      'https://10.0.0.1/private',
      'ftp://example.com/file',
    ]) {
      const save = await call('/saves', 'POST', { url });
      const previewed = await preview({ url });
      expect(previewed.status, url).toBe(422);
      expect(previewed.body.error.code, url).toBe(save.body.error.code);
    }
    expect((await preview({})).status).toBe(422);
    expect((await preview({ url: 'https://article.example/a', tags: ['x'] })).status).toBe(422);
    expect((await preview({ url: 'https://article.example/a', sharedText: 7 })).status).toBe(422);
  });

  it('fetches metadata for a new URL without writing or queueing anything', async () => {
    const before = await counts();
    upstream.length = 0;
    const result = await preview({
      url: 'https://article.example/story?utm_source=share&b=2&a=1#section',
      sharedText: 'Ignored because the page has a title',
    });
    expect(result.status).toBe(200);
    expect(Object.keys(result.body).sort()).toEqual(['existing', 'preview']);
    expect(Object.keys(result.body.preview).sort()).toEqual(PREVIEW_KEYS);
    expect(result.body).toEqual({
      preview: {
        url: 'https://article.example/story?a=1&b=2',
        platform: 'web',
        type: 'article',
        title: 'A previewed article',
        creator: 'Ada Author',
        creatorImageUrl: 'https://images.example/icon.png',
        thumbnailUrl: 'https://images.example/cover.jpg',
        siteName: 'article.example',
        description: 'What the article is about',
        durationSeconds: null,
        readingTimeMinutes: 5,
      },
      existing: null,
    });
    expect(responseContract('POST', '/v1/saves/preview', 200)!.safeParse(result.body).success).toBe(
      true
    );
    expect(upstream).toEqual(['article.example/story']);
    expect(await counts()).toEqual(before);
    // The provider budget lease taken for the fetch is released again.
    expect(
      await runtime.db
        .prepare("SELECT lease_token FROM provider_budgets WHERE scope='host:article.example'")
        .first('lease_token')
    ).toBeNull();
    // The preview URL is the identity the save then uses.
    const saved = await call('/saves', 'POST', {
      url: 'https://article.example/story?utm_source=share&b=2&a=1#section',
    });
    expect(saved.body.item.url).toBe(result.body.preview.url);
  });

  it('returns 200 with nulls when the page cannot be fetched, using sharedText as a fallback', async () => {
    const before = await counts();
    const failed = await preview({ url: 'https://broken.example/post' });
    expect(failed).toEqual({
      status: 200,
      body: {
        preview: {
          url: 'https://broken.example/post',
          platform: 'web',
          type: 'article',
          title: null,
          creator: null,
          creatorImageUrl: null,
          thumbnailUrl: null,
          siteName: 'broken.example',
          description: null,
          durationSeconds: null,
          readingTimeMinutes: null,
        },
        existing: null,
      },
    });
    const shared = await preview({
      url: 'https://broken.example/post',
      sharedText: 'First line of the shared post\nMore of what it says https://broken.example/post',
    });
    expect(shared.body.preview).toMatchObject({
      title: 'First line of the shared post',
      description: 'First line of the shared post\nMore of what it says',
    });
    expect(await counts()).toEqual(before);
  });

  it('gives up on a slow source within the time cap', async () => {
    const started = Date.now();
    const slow = await preview({ url: 'https://slow.example/page' });
    expect(Date.now() - started).toBeLessThan(5500);
    expect(slow.status).toBe(200);
    expect(slow.body.preview.title).toBeNull();
    expect(slow.body.existing).toBeNull();
  });

  it('returns nulls without fetching while the provider budget is held or cooling down', async () => {
    await runtime.db
      .prepare(
        "INSERT INTO provider_budgets(scope,not_before,lease_until,lease_token) VALUES('host:cooling.example',?,NULL,NULL)"
      )
      .bind(new Date(Date.now() + 600000).toISOString())
      .run();
    upstream.length = 0;
    const cooling = await preview({ url: 'https://cooling.example/a' });
    expect(cooling.status).toBe(200);
    expect(cooling.body.preview.title).toBeNull();
    expect(upstream).toEqual([]);
  });

  it('prefers the metadata Zine already holds for an existing item, following aliases', async () => {
    const saved = await call('/saves', 'POST', { url: 'https://held.example/essay' });
    const itemId = saved.body.item.id as string;
    for (const [field, value] of [
      ['title', 'Held title'],
      ['creator', { name: 'Held Creator' }],
      ['thumbnail', 'https://images.example/held.jpg'],
      ['creatorImageUrl', 'https://images.example/held-avatar.png'],
      ['description', 'Held description'],
      ['article', { text: 'word '.repeat(700), coverage: 'unknown' }],
    ] as const)
      expect(
        (
          await call(`/items/${itemId}/enrichment`, 'POST', {
            field,
            value,
            provenance: { method: 'test-fixture' },
          })
        ).status
      ).toBe(201);
    expect((await call(`/items/${itemId}`, 'PATCH', { archived: true })).status).toBe(200);
    const before = await counts();
    upstream.length = 0;
    const held = await preview({ url: 'https://held.example/essay?utm_campaign=x' });
    expect(held.status).toBe(200);
    expect(held.body).toEqual({
      preview: {
        url: 'https://held.example/essay',
        platform: 'web',
        type: 'article',
        title: 'Held title',
        creator: 'Held Creator',
        creatorImageUrl: await itemImageUrl(
          ORIGIN,
          itemId,
          'creator',
          'https://images.example/held-avatar.png'
        ),
        thumbnailUrl: await itemImageUrl(
          ORIGIN,
          itemId,
          'thumbnail',
          'https://images.example/held.jpg'
        ),
        siteName: 'held.example',
        description: 'Held description',
        durationSeconds: null,
        readingTimeMinutes: 4,
      },
      existing: { itemId, status: 'saved', archived: true },
    });
    expect(responseContract('POST', '/v1/saves/preview', 200)!.safeParse(held.body).success).toBe(
      true
    );
    expect(upstream).toEqual([]);
    expect(await counts()).toEqual(before);
    // Without https (local development) images stay as stored, like item responses.
    const local = await call(
      '/saves/preview',
      'POST',
      { url: 'https://held.example/essay' },
      token,
      'http://localhost'
    );
    expect(local.body.preview.thumbnailUrl).toBe('https://images.example/held.jpg');

    // A reconciled duplicate resolves to its canonical item, as the item routes do.
    const duplicate = await call('/saves', 'POST', { url: 'https://held.example/essay-copy' });
    expect((await call(`/items/${duplicate.body.item.id}`, 'DELETE')).status).toBe(204);
    await runtime.db
      .prepare(
        'INSERT INTO item_aliases(alias_item_id,owner_id,canonical_item_id,created_at) VALUES(?,?,?,?)'
      )
      .bind(duplicate.body.item.id, 'share-owner', itemId, new Date().toISOString())
      .run();
    const aliased = await preview({ url: 'https://held.example/essay-copy' });
    expect(aliased.body.existing).toEqual({ itemId, status: 'saved', archived: true });
    expect(aliased.body.preview.url).toBe('https://held.example/essay');
    expect(aliased.body.preview.title).toBe('Held title');
  });

  it('fetches for an existing item Zine has no metadata for yet, and ignores deleted items', async () => {
    const saved = await call('/saves', 'POST', { url: 'https://article.example/pending' });
    upstream.length = 0;
    const pending = await preview({ url: 'https://article.example/pending' });
    expect(pending.body.existing).toEqual({
      itemId: saved.body.item.id,
      status: 'saved',
      archived: false,
    });
    expect(pending.body.preview.title).toBe('A previewed article');
    // Not yet stored for the item, so the image proxy cannot serve it: original URL.
    expect(pending.body.preview.thumbnailUrl).toBe('https://images.example/cover.jpg');
    expect(upstream).toEqual(['article.example/pending']);
    expect((await call(`/items/${saved.body.item.id}`, 'DELETE')).status).toBe(204);
    expect((await preview({ url: 'https://article.example/pending' })).body.existing).toBeNull();
  });

  it("never reveals another owner's item", async () => {
    const other = await runtime.token('share-other');
    await call('/saves', 'POST', { url: 'https://held.example/private', tags: ['secret'] }, other);
    const mine = await preview({ url: 'https://held.example/private' });
    expect(mine.status).toBe(200);
    expect(mine.body.existing).toBeNull();
    expect(
      ((await call('/tags')).body.tags as { name: string }[]).map((tag) => tag.name)
    ).not.toContain('secret');
  });

  it('lists distinct tags on non-deleted items by count, then name', async () => {
    const owner = await runtime.token('tag-owner');
    const save = async (path: string, tags: string[]) =>
      (await call('/saves', 'POST', { url: `https://tags.example/${path}`, tags }, owner)).body.item
        .id as string;
    await save('a', ['design', 'zebra', 'apple']);
    await save('b', ['design', 'zebra']);
    await save('c', ['design', 'mango']);
    const archived = await save('d', ['mango']);
    expect((await call(`/items/${archived}`, 'PATCH', { archived: true }, owner)).status).toBe(200);
    const deleted = await save('e', ['zebra', 'gone']);
    expect((await call(`/items/${deleted}`, 'DELETE', undefined, owner)).status).toBe(204);
    // Deletion clears tags; a leftover row on a deleted item still must not count.
    await runtime.db
      .prepare("INSERT INTO item_tags(item_id,tag) VALUES(?,'gone')")
      .bind(deleted)
      .run();
    const listed = await call('/tags', 'GET', undefined, owner);
    expect(responseContract('GET', '/v1/tags', 200)!.safeParse(listed.body).success).toBe(true);
    expect(listed).toEqual({
      status: 200,
      body: {
        tags: [
          { name: 'design', count: 3 },
          { name: 'mango', count: 2 },
          { name: 'zebra', count: 2 },
          { name: 'apple', count: 1 },
        ],
      },
    });
  });
});

import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { responseContract } from '../src/openapi';
import { extractWebDocument } from '../src/providers/web';
import { readerBlocks, readerBlocksSchema, readerText } from '../src/reader';

const BASE = 'https://publisher.example/p/thick';
const LONG = 'Great works of any art unfurl in response to your attention. '.repeat(6);

describe('reader blocks', () => {
  it('keeps paragraphs, headings, emphasis and links as typed blocks', () => {
    const blocks = readerBlocks(
      `<h1>I like 'em thick</h1>
      <p>I was wrong about this. There is such thing as <em>thickness</em>. Read
        <a href="/p/other">the other post</a> and <strong>this</strong>.</p>
      <p>Second   paragraph<br>after a break.</p>
      <h2>Sorry to butt in</h2>
      <h4>A small heading</h4>`,
      BASE,
      "I like 'em thick"
    );
    expect(blocks).toEqual([
      {
        kind: 'paragraph',
        spans: [
          { text: 'I was wrong about this. There is such thing as ' },
          { text: 'thickness', em: true },
          { text: '. Read ' },
          { text: 'the other post', href: 'https://publisher.example/p/other' },
          { text: ' and ' },
          { text: 'this', strong: true },
          { text: '.' },
        ],
      },
      { kind: 'paragraph', spans: [{ text: 'Second paragraph\nafter a break.' }] },
      { kind: 'heading', level: 2, spans: [{ text: 'Sorry to butt in' }] },
      { kind: 'heading', level: 3, spans: [{ text: 'A small heading' }] },
    ]);
    expect(readerBlocksSchema.safeParse(blocks).success).toBe(true);
  });

  it('keeps quotes, lists, code, rules and captioned https images', () => {
    const blocks = readerBlocks(
      `<blockquote><p>City planners operate on a premise.</p><p>Nothing could be less true.</p></blockquote>
      <ul><li>Bears the marks of <em>effort</em></li><li>Gives you an egg to crack</li></ul>
      <ol><li>One</li></ol>
      <pre><code>let x = 1;\n  x += 1</code></pre>
      <hr><hr>
      <figure><img src="https://img.example/a.jpg" srcset="https://img.example/a.jpg 1x, https://img.example/a@2x.jpg 2x"><figcaption>On the left: a painting.</figcaption></figure>
      <img src="http://img.example/insecure.jpg">
      <img src="https://img.example/pixel.gif" width="1" height="1">`,
      BASE
    );
    expect(blocks).toEqual([
      { kind: 'quote', spans: [{ text: 'City planners operate on a premise.' }] },
      { kind: 'quote', spans: [{ text: 'Nothing could be less true.' }] },
      {
        kind: 'list',
        ordered: false,
        items: [
          [{ text: 'Bears the marks of ' }, { text: 'effort', em: true }],
          [{ text: 'Gives you an egg to crack' }],
        ],
      },
      { kind: 'list', ordered: true, items: [[{ text: 'One' }]] },
      { kind: 'code', text: 'let x = 1;\n  x += 1' },
      { kind: 'rule' },
      { kind: 'image', url: 'https://img.example/a@2x.jpg', caption: 'On the left: a painting.' },
    ]);
  });

  it('drops scripts, forms and unsafe links, and gathers loose text into paragraphs', () => {
    const blocks = readerBlocks(
      `<div>Loose text <a href="javascript:alert(1)">click</a><script>alert(1)</script>
        <p>Inside a paragraph</p>Trailing text<iframe src="https://x.example"></iframe></div>
        <p>   </p>`,
      BASE
    );
    expect(blocks).toEqual([
      { kind: 'paragraph', spans: [{ text: 'Loose text click' }] },
      { kind: 'paragraph', spans: [{ text: 'Inside a paragraph' }] },
      { kind: 'paragraph', spans: [{ text: 'Trailing text' }] },
    ]);
  });

  it('turns blocks into paragraph-separated text', () => {
    expect(
      readerText([
        { kind: 'heading', level: 2, spans: [{ text: 'Heading' }] },
        { kind: 'paragraph', spans: [{ text: 'One ' }, { text: 'two', em: true }] },
        { kind: 'list', ordered: false, items: [[{ text: 'a' }], [{ text: 'b' }]] },
        { kind: 'rule' },
      ])
    ).toBe('Heading\n\nOne two\n\n• a\n• b');
  });

  it('is kept with the article at extraction, and the article text keeps its paragraphs', () => {
    const result = extractWebDocument({
      url: BASE,
      headers: new Headers({ 'content-type': 'text/html' }),
      text: `<html lang="en"><head><title>Thick</title></head><body><main><article>
        <h1>Thick</h1><p>${LONG}</p><h2>Sorry to butt in</h2><p>For most of my life, <em>I</em> treated art museums like scavenger hunts. ${LONG}</p>
        </article></main></body></html>`,
    });
    const article = result.contributions.find((value) => value.field === 'article')?.value as {
      text: string;
      blocks: unknown[];
    };
    expect(article.blocks).toContainEqual({
      kind: 'heading',
      level: 2,
      spans: [{ text: 'Sorry to butt in' }],
    });
    expect(article.text).toContain(`${LONG.trim()}\n\nSorry to butt in\n\nFor most of my life, I`);
  });
});

type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

describe('GET /v1/items/{itemId}/reader', () => {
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
    if (url.hostname === 'article.example')
      return new Response(
        `<html lang="en"><head><title>A long read</title><meta name="author" content="Ada Author"></head>
        <body><article><h1>A long read</h1><p>${LONG}</p><h2>Part two</h2><p><em>${LONG}</em></p></article></body></html>`,
        { headers: { 'content-type': 'text/html' } }
      );
    if (url.hostname === 'empty.example')
      return new Response(
        '<html><head><title>Nothing</title></head><body><nav>Menu</nav></body></html>',
        {
          headers: { 'content-type': 'text/html' },
        }
      );
    throw new Error(`Unexpected upstream ${url.hostname}${url.pathname}`);
  };
  async function call(path: string, method = 'GET', body?: unknown) {
    const response = await runtime.mf.dispatchFetch(`https://api.test/v1${path}`, {
      method,
      headers: {
        authorization: `Bearer ${token}`,
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: (text ? JSON.parse(text) : null) as Json };
  }
  const save = async (url: string) => {
    const saved = await call('/saves', 'POST', { url });
    expect(saved.status).toBeLessThan(300);
    return saved.body.item?.id ?? saved.body.itemId;
  };

  beforeAll(async () => {
    runtime = await runtimeHarness({ outbound });
    token = await runtime.token('reader-owner');
  });
  afterAll(async () => runtime?.close());

  it('reads an older save from its source and returns typed blocks', async () => {
    const itemId = await save('https://article.example/long-read');
    upstream.length = 0;
    const result = await call(`/items/${itemId}/reader`);
    expect(result.status).toBe(200);
    expect(
      responseContract('GET', '/v1/items/{itemId}/reader', 200)!.parse(result.body)
    ).toBeTruthy();
    expect(result.body).toMatchObject({
      itemId,
      url: 'https://article.example/long-read',
      status: 'available',
      source: 'fetched',
    });
    expect(result.body.readMinutes).toBeGreaterThan(0);
    expect(result.body.blocks[0]).toEqual({ kind: 'paragraph', spans: [{ text: LONG.trim() }] });
    expect(result.body.blocks[1]).toEqual({
      kind: 'heading',
      level: 2,
      spans: [{ text: 'Part two' }],
    });
    expect(upstream).toEqual(['article.example/long-read']);
  });

  it('says why when there is no reader version, without fetching non-articles', async () => {
    const empty = await save('https://empty.example/page');
    expect((await call(`/items/${empty}/reader`)).body).toMatchObject({
      status: 'unavailable',
      reasonCode: 'readable_text_not_available',
      blocks: [],
    });
    const video = await save('https://www.youtube.com/watch?v=dQw4w9WgXcQ');
    upstream.length = 0;
    expect((await call(`/items/${video}/reader`)).body).toMatchObject({
      status: 'unavailable',
      reasonCode: 'not_an_article',
    });
    expect(upstream).toEqual([]);
  });

  it('is owner-scoped', async () => {
    const itemId = await save('https://article.example/private');
    const other = await runtime.token('reader-stranger');
    const response = await runtime.mf.dispatchFetch(`https://api.test/v1/items/${itemId}/reader`, {
      headers: { authorization: `Bearer ${other}` },
    });
    expect(response.status).toBe(404);
  });
});

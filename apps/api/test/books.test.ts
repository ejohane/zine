import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { Client, StreamableHTTPClientTransport } from '@modelcontextprotocol/client';
import { runtimeHarness } from '../scripts/runtime-harness';
import { amazonProduct, amazonShortLink, kindleShare } from '../src/amazon';
import { catalogueLink } from '../src/book-links';
import { bookPassages, itemBooks, namedBooks } from '../src/books';
import { identify } from '../src/identity';
import { findBook, isbn13, sameBook, searchCatalogue } from '../src/providers/book-catalogue';
import type { Env } from '../src/types';
import { amazonDescription } from '../src/providers/books';
import { extractWeb, extractWebDocument } from '../src/providers/web';

const PRODUCT = 'https://www.amazon.com/dp/B00SFZB93Y';
// Representative of Amazon's Kindle page; its description line is the live one from Nov 2026.
const KINDLE_PAGE = `<html lang="en-us"><head><title>The Devil's Chessboard - Kindle edition</title>
<meta name="description" content="Amazon.com: The Devil&#39;s Chessboard: Allen Dulles, the CIA, and the Rise of America&#39;s Secret Government — A CIA Biography eBook : Talbot, David: Kindle Store">
</head><body><span id="productTitle"> The Devil's Chessboard: Allen Dulles, the CIA, and the Rise of America's Secret Government </span>
<div id="bylineInfo"><span class="author"><a class="a-link-normal">David Talbot</a><span class="contribution">(Author)</span></span>
<span class="author"><a class="a-link-normal">Peter Altschuler</a><span class="contribution">(Narrator)</span></span></div>
<img id="landingImage" src="https://m.media-amazon.com/images/I/small.jpg" data-old-hires="https://m.media-amazon.com/images/I/large.jpg">
<div id="bookDescription_feature_div"><div class="a-expander-content"><p>A history of Allen Dulles.</p><p>And of the CIA.</p></div></div>
<div class="follow">Follow the author</div><p>${'Reviews, menus and other things that are not the book. '.repeat(20)}</p></body></html>`;
const html = (text: string, url = 'https://books.example/one') => ({
  url,
  headers: new Headers({ 'content-type': 'text/html' }),
  text,
});
const fields = (contributions: { field: string; value: unknown }[]) =>
  Object.fromEntries(contributions.map(({ field, value }) => [field, value]));
const answer = (url: URL) =>
  Response.json({
    Status: 0,
    Answer: url.searchParams.get('type') === 'AAAA' ? [] : [{ type: 1, data: '93.184.216.34' }],
  });

afterEach(() => vi.unstubAllGlobals());

describe('Amazon links', () => {
  it('names one product however it is linked, keeping the key of earlier saves', () => {
    for (const url of [
      PRODUCT,
      `${PRODUCT}?ref_=quick_view_ref_tag`,
      'https://www.amazon.com/Devils-Chessboard-Allen-Dulles/dp/b00sfzb93y/ref=sr_1_1?tag=x-20',
      'https://amazon.com/gp/product/B00SFZB93Y',
      'https://www.amazon.com/gp/aw/d/B00SFZB93Y#details',
      'https://read.amazon.com/kp/kshare?asin=B00SFZB93Y&id=abc',
    ])
      expect(identify(url)).toMatchObject({ key: `url:${PRODUCT}`, url: PRODUCT, kind: 'article' });
    expect(amazonProduct('https://www.amazon.co.uk/dp/0141033576')?.url).toBe(
      'https://www.amazon.co.uk/dp/0141033576'
    );
    for (const url of [
      'https://amazon.com.evil.example/dp/B00SFZB93Y',
      'https://www.amazon.com/dp/SHORT',
      'https://www.amazon.com/s?k=books',
      'https://aws.amazon.com/dp/B00SFZB93Y',
    ])
      expect(amazonProduct(url)).toBeUndefined();
    expect(amazonShortLink('https://a.co/025bPYw1')).toBe(true);
    expect(amazonShortLink('https://a.co/')).toBe(false);
  });

  it('stops a share link at its product, before the sign-in page', async () => {
    const requested: string[] = [];
    vi.stubGlobal('fetch', async (input: string | URL) => {
      const url = new URL(String(input));
      if (url.hostname === 'cloudflare-dns.com') return answer(url);
      requested.push(url.toString());
      return new Response(null, {
        status: 302,
        headers: { location: 'https://read.amazon.com/kp/kshare?asin=B00SFZB93Y&id=1' },
      });
    });
    const result = await extractWeb('https://a.co/025bPYw1');
    expect(result.resolvedUrl).toBe(PRODUCT);
    expect(result.contributions).toEqual([]);
    expect(requested).toEqual(['https://a.co/025bPYw1']);
  });

  it('reads the book, not the shop page around it', () => {
    const found = fields(extractWebDocument(html(KINDLE_PAGE, PRODUCT)).contributions);
    expect(found).toMatchObject({
      type: 'book',
      title:
        "The Devil's Chessboard: Allen Dulles, the CIA, and the Rise of America's Secret Government",
      creator: 'David Talbot',
      thumbnail: 'https://m.media-amazon.com/images/I/large.jpg',
      description: 'A history of Allen Dulles.\n\nAnd of the CIA.',
      structuredData: [{ '@type': 'Book', asin: 'B00SFZB93Y' }],
    });
    expect(found).not.toHaveProperty('article');
    expect(found).not.toHaveProperty('links');
  });

  it('reads the title and author from the page description', () => {
    expect(
      amazonDescription(
        "Amazon.com: The Devil's Chessboard: Allen Dulles eBook : Talbot, David: Kindle Store"
      )
    ).toEqual({ title: "The Devil's Chessboard: Allen Dulles", author: 'David Talbot' });
    expect(
      amazonDescription(
        'A Mind at Play: How Claude Shannon Invented the Information Age: Soni, Jimmy, Goodman, Rob: 9781476766690: Amazon.com: Books'
      )
    ).toEqual({
      title: 'A Mind at Play: How Claude Shannon Invented the Information Age',
      author: 'Jimmy Soni, Rob Goodman',
    });
    expect(amazonDescription('Amazon.com: USB cable : Electronics')).toBeUndefined();
  });

  it('leaves other products as ordinary links', () => {
    const page =
      '<html><head><title>Amazon.com: USB cable</title></head><body><span id="productTitle">USB cable</span></body></html>';
    const found = fields(
      extractWebDocument(html(page, 'https://www.amazon.com/dp/B0FX5K4QR3')).contributions
    );
    expect(found.title).toBe('Amazon.com: USB cable');
    expect(found).not.toHaveProperty('type');
  });

  it('tries the phone page, and asks to retry when Amazon refuses both', async () => {
    const requested: string[] = [];
    let phone = KINDLE_PAGE;
    vi.stubGlobal('fetch', async (input: string | URL) => {
      const url = new URL(String(input));
      if (url.hostname === 'cloudflare-dns.com') return answer(url);
      requested.push(url.pathname);
      return url.pathname.startsWith('/gp/aw/d/')
        ? new Response(phone, { headers: { 'content-type': 'text/html' } })
        : new Response('unavailable', { status: 503 });
    });
    expect(fields((await extractWeb(PRODUCT)).contributions).type).toBe('book');
    expect(requested).toEqual(['/dp/B00SFZB93Y', '/gp/aw/d/B00SFZB93Y']);
    phone = '<html><head><title>Amazon.com</title></head><body>Continue shopping</body></html>';
    await expect(extractWeb(PRODUCT)).rejects.toMatchObject({
      code: 'source_access_restricted',
      retryable: true,
    });
  });

  it('reads the Kindle app share text', () => {
    expect(
      kindleShare('I think you might like this book: Stand by Me by Ann Lee https://a.co/025bPYw1')
    ).toEqual({ title: 'Stand by Me', author: 'Ann Lee' });
    expect(
      kindleShare('I think you might like this book: Neuromancer by William Gibsonhttps://a.co/1')
    ).toEqual({ title: 'Neuromancer', author: 'William Gibson' });
    expect(kindleShare('Look at this https://a.co/025bPYw1')).toBeUndefined();
  });
});

describe('book pages elsewhere', () => {
  const book = {
    '@type': 'Book',
    name: 'Guns, Germs &amp; Steel',
    author: [{ '@type': 'Person', name: 'Jared Diamond' }],
    image: '/cover.jpg',
    isbn: '9780393317558',
    numberOfPages: 528,
  };
  const page = (data: unknown, head = '') =>
    extractWebDocument(
      html(
        `<html><head><title>Shop</title>${head}<script type="application/ld+json">${JSON.stringify(data)}</script></head><body><article><p>${'Words about it. '.repeat(30)}</p></article></body></html>`
      )
    ).contributions;

  it('reads a page whose structured data is a book', () => {
    for (const data of [book, { '@type': 'WebPage', mainEntity: book }, { '@graph': [book] }])
      expect(fields(page(data))).toMatchObject({
        type: 'book',
        title: 'Guns, Germs & Steel',
        creator: 'Jared Diamond',
        thumbnail: 'https://books.example/cover.jpg',
        structuredData: [{ isbn: '9780393317558', numberOfPages: 528 }],
      });
  });
  it('reads a page that calls itself a book socially', () => {
    expect(
      fields(
        page(
          {},
          '<meta property="og:type" content="book"><meta property="og:title" content="1493"><meta property="book:author" content="Charles C. Mann">'
        )
      )
    ).toMatchObject({ type: 'book', title: '1493', creator: 'Charles C. Mann' });
  });
  it('keeps a review, an article and a list of books as they were', () => {
    for (const data of [
      { '@type': 'Review', itemReviewed: book },
      [{ '@type': 'BlogPosting', headline: 'My year in books' }, book],
      [book, { ...book, name: 'Collapse' }],
    ]) {
      const found = fields(page(data));
      expect(found).not.toHaveProperty('type');
      expect(found).toHaveProperty('article');
    }
  });
});

describe('sharing and saving a book link', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let token: string;
  let blocked = false;
  const outbound = async (request: Request) => {
    const url = new URL(request.url);
    if (url.hostname === 'cloudflare-dns.com') return answer(url);
    if (url.hostname === 'a.co')
      return new Response(null, { status: 301, headers: { location: `${PRODUCT}?ref_=cm_sw` } });
    if (url.hostname === 'www.amazon.com')
      return blocked
        ? new Response('no', { status: 503 })
        : new Response(KINDLE_PAGE, { headers: { 'content-type': 'text/html' } });
    throw new Error(`Unexpected upstream ${url}`);
  };
  const call = async (path: string, body?: unknown) => {
    const response = await runtime.mf.dispatchFetch(`https://api.test/v1${path}`, {
      method: body ? 'POST' : 'GET',
      headers: {
        authorization: `Bearer ${token}`,
        'content-type': 'application/json',
        'idempotency-key': crypto.randomUUID(),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: response.status, body: (await response.json()) as any }; // eslint-disable-line @typescript-eslint/no-explicit-any
  };
  beforeAll(async () => {
    runtime = await runtimeHarness({ outbound, consumeJobs: true });
    token = await runtime.token('book-reader');
  }, 60000);
  afterAll(() => runtime?.close());

  it('previews a short link as its book', async () => {
    const { body } = await call('/saves/preview', { url: 'https://a.co/025bPYw1' });
    expect(body.preview).toMatchObject({
      type: 'book',
      creator: 'David Talbot',
      siteName: 'Amazon',
    });
  });
  it('previews from the Kindle share text when Amazon refuses', async () => {
    blocked = true;
    const { body } = await call('/saves/preview', {
      url: 'https://a.co/025bPYw1',
      sharedText:
        'I think you might like this book: Neuromancer by William Gibson https://a.co/025bPYw1',
    });
    blocked = false;
    expect(body.preview).toMatchObject({
      type: 'book',
      title: 'Neuromancer',
      creator: 'William Gibson',
    });
  });
  it('saves a short link as the book itself, once, under the Books filter', async () => {
    const saved = await call('/saves', { url: 'https://a.co/025bPYw1' });
    expect(saved.status).toBeLessThan(300);
    const books = async () => (await call('/items?type=book')).body.items;
    await vi.waitFor(async () => expect(await books()).toHaveLength(1), {
      timeout: 20000,
      interval: 300,
    });
    const [item] = await books();
    expect(item.content).toMatchObject({
      type: 'book',
      url: PRODUCT,
      creator: 'David Talbot',
      thumbnail: expect.any(String),
    });
    expect(item.content).not.toHaveProperty('readMinutes');
    await call('/saves', { url: `${PRODUCT}?tag=friend-20` });
    expect((await call('/items?limit=50')).body.items).toHaveLength(1);
  }, 30000);
});

describe('one book, whatever the shop', () => {
  it('compares titles without subtitles, and authors by family name', () => {
    const whale = {
      title: 'Billion Dollar Whale: The Man Who Fooled Wall Street',
      author: 'Tom Wright, Bradley Hope',
    };
    expect(
      sameBook(whale, { title: 'Billion Dollar Whale', author: 'Bradley Hope & Tom Wright' })
    ).toBe(true);
    expect(sameBook(whale, { title: 'Billion Dollar Whale' })).toBe(true);
    expect(sameBook(whale, { title: 'Billion Dollar Whale', author: 'Summary Press' })).toBe(false);
    expect(sameBook({ title: '1493' }, { title: '1491' })).toBe(false);
    const waste = { title: 'Wasteland', author: 'Oliver Franklin-Wallis' };
    expect(sameBook(waste, { title: 'Wasteland', author: 'Oli Franklin' })).toBe(true);
    expect(sameBook(waste, { title: 'Wasteland', author: 'Oliver Stone' })).toBe(false);
  });
  it('makes do with Open Library when Apple turns it away', async () => {
    const docs = [
      { key: '/works/OL1W', title: 'Wasteland', author_name: ['Francesca Lia Block'] },
      { key: '/works/OL2W', title: 'Wasteland', author_name: ['Oliver Franklin-Wallis'] },
      {
        key: '/works/OL3W',
        title: 'Billion dollar whale',
        author_name: ['Wright, Tom (Wall Street Journal reporter)', 'Tom Wright', 'Hope, Bradley'],
      },
    ];
    vi.stubGlobal('fetch', async (input: string | URL) => {
      const url = new URL(String(input));
      if (url.hostname === 'cloudflare-dns.com') return answer(url);
      if (url.hostname === 'itunes.apple.com') return new Response('limit', { status: 429 });
      const author = url.searchParams.get('author');
      return Response.json({
        docs: docs.filter((doc) => !author || doc.author_name.includes(author)),
      });
    });
    expect(await findBook({ title: 'Wasteland', author: 'Oli Franklin' })).toMatchObject({
      id: 'openlibrary:OL2W',
    });
    expect(await findBook({ title: 'Wasteland', author: '@olifranklin' })).toMatchObject({
      id: 'openlibrary:OL2W',
    });
    expect(await findBook({ title: 'Nowhere Listed' })).toBeUndefined();
    expect((await searchCatalogue('billion dollar whale')).at(-1)).toMatchObject({
      author: 'Tom Wright, Bradley Hope',
    });
  });
  it('turns a printed ASIN into its ISBN', () => {
    expect(isbn13('0393317552')).toBe('9780393317558');
    expect(isbn13('B079WVJZCH')).toBeUndefined();
  });
  it('keys Apple Books links by the book', () => {
    for (const url of [
      'https://books.apple.com/us/book/life-and-fate/id123?uo=4',
      'https://books.apple.com/gb/book/id123',
    ])
      expect(identify(url)).toMatchObject({ key: 'url:https://books.apple.com/book/id123' });
    expect(catalogueLink('https://openlibrary.org/works/OL12W/Title')?.work).toBe('OL12W');
    expect(catalogueLink('https://books.apple.com/us/author/id123')).toBeUndefined();
  });
  it('reads only text that goes with books, and only titles that are in it', () => {
    expect(bookPassages(['How to fix a bike', 'Turn the wheel.'])).toEqual([]);
    const long = `${'Nothing here to see at all. '.repeat(2000)}The novel Life and Fate is long. ${'More of nothing. '.repeat(2000)}`;
    const [part, ...rest] = bookPassages([long]);
    expect(rest).toEqual([]);
    expect(part).toContain('Life and Fate');
    expect(part.length).toBeLessThan(1000);
    expect(
      namedBooks(
        [
          { title: 'Life and Fate', author: 'Vasily Grossman' },
          { title: 'LIFE AND FATE: A Novel', author: null },
          { title: 'War and Peace', author: 'Leo Tolstoy' },
        ],
        part
      )
    ).toEqual([{ title: 'Life and Fate', author: 'Vasily Grossman' }]);
  });
});

describe('a reading list', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let token: string;
  let agentToken: string;
  const owner = 'list-keeper';
  const apple = (id: number, trackName: string, artistName: string) => ({
    kind: 'ebook',
    trackId: id,
    trackName,
    artistName,
    artworkUrl100: `https://is1-ssl.mzstatic.com/image/thumb/${id}/cover.jpg/100x100bb.jpg`,
    releaseDate: '2011-03-01T08:00:00Z',
    description: '<p>A novel &amp; more.</p>',
  });
  const shelf = [
    apple(3, 'Summary of The Diamond Age', 'Quick Reads'),
    apple(1, 'Life and Fate', 'Vasily Grossman'),
    apple(2, 'The Diamond Age', 'Neal Stephenson'),
  ];
  const spotify = (id: string, name: string, author: string, languages = ['en']) => ({
    name,
    authors: [{ name: author }],
    languages,
    external_urls: { spotify: `https://open.spotify.com/show/${id.repeat(22)}` },
  });
  let audiobooks: unknown[] | undefined;
  const spotifyAsks: URL[] = [];
  let catalogueUp = true;
  const catalogue = (url: URL) => {
    if (!catalogueUp) return new Response('down', { status: 503 });
    if (url.hostname === 'openlibrary.org') return Response.json({ docs: [] });
    const term = (url.searchParams.get('term') ?? '').toLowerCase();
    const id = url.searchParams.get('id');
    return Response.json({
      results: shelf.filter((book) =>
        id ? String(book.trackId) === id : term.includes(book.trackName.toLowerCase())
      ),
    });
  };
  const post = `<html><head><title>How To Read More</title></head><body><article><h1>How To Read More</h1><p>${'Some thoughts on finding the time for books. '.repeat(12)}</p><p>I loved the novels Life and Fate and The Diamond Age, and a book called Nowhere Listed.</p></article></body></html>`;
  const upstream = async (request: Request | URL) => {
    const url = request instanceof URL ? request : new URL(request.url);
    if (url.hostname === 'cloudflare-dns.com') return answer(url);
    if (url.hostname === 'itunes.apple.com' || url.hostname === 'openlibrary.org')
      return catalogue(url);
    if (url.hostname === 'accounts.spotify.com')
      return Response.json({ access_token: 'token', expires_in: 3600 });
    if (url.hostname === 'api.spotify.com') {
      spotifyAsks.push(url);
      return audiobooks
        ? Response.json({ audiobooks: { items: audiobooks } })
        : new Response('down', { status: 503 });
    }
    if (url.hostname === 'blog.example')
      return new Response(post, { headers: { 'content-type': 'text/html' } });
    throw new Error(`Unexpected upstream ${url}`);
  };
  const call = async (path: string, body?: unknown, method = body ? 'POST' : 'GET') => {
    const response = await runtime.mf.dispatchFetch(`https://api.test/v1${path}`, {
      method,
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: response.status, body: (await response.json()) as any }; // eslint-disable-line @typescript-eslint/no-explicit-any
  };
  const asks: string[] = [];
  const books = async (itemId: string) => {
    vi.stubGlobal('fetch', async (input: string | URL) => upstream(new URL(String(input))));
    const AI = {
      run: async (_: string, input: { messages: { content: string }[] }) => {
        asks.push(input.messages[1].content);
        return {
          response: {
            books: [
              { title: 'Life and Fate', author: 'Vasily Grossman' },
              { title: 'The Diamond Age', author: null },
              { title: 'Nowhere Listed', author: null },
              { title: 'Snow Crash', author: 'Neal Stephenson' },
            ],
          },
        };
      },
    };
    return itemBooks(
      {
        DB: runtime.db,
        ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
        AI,
        SPOTIFY_CLIENT_ID: 'synthetic-books',
        SPOTIFY_CLIENT_SECRET: 'synthetic-secret',
      } as unknown as Env,
      owner,
      itemId
    );
  };
  let article: string;
  beforeAll(async () => {
    runtime = await runtimeHarness({ outbound: upstream, consumeJobs: true });
    token = await runtime.token(owner);
    agentToken = await runtime.token('book-agent-owner');
    article = (await call('/saves', { url: 'https://blog.example/read-more' })).body.item.id;
    await vi.waitFor(
      async () =>
        expect((await call(`/items/${article}`)).body.content.title).toBe('How To Read More'),
      { timeout: 20000, interval: 300 }
    );
  }, 60000);
  afterAll(() => runtime?.close());

  it('finds the books a save names, tries again after an outage, and asks once', async () => {
    catalogueUp = false;
    expect((await books(article)).books).toEqual([]);
    catalogueUp = true;
    const found = await books(article);
    expect(found.books.map(({ title, state }) => [title, state])).toEqual([
      ['Life and Fate', null],
      ['The Diamond Age', null],
    ]);
    expect(found.books[0]).toMatchObject({
      id: 'apple:1',
      cover: 'https://is1-ssl.mzstatic.com/image/thumb/1/cover.jpg/600x600bb.jpg',
      url: 'https://books.apple.com/book/id1',
      description: 'A novel & more.',
    });
    const before = asks.length;
    expect((await books(article)).books).toHaveLength(2);
    expect(asks).toHaveLength(before);
    // An answer of "none" is kept for a day, then asked again.
    const forget = (at: string) =>
      runtime.db.prepare("UPDATE item_books SET ids_json='[]',created_at=?").bind(at).run();
    await forget(new Date().toISOString());
    expect((await books(article)).books).toEqual([]);
    await forget('2026-01-01T00:00:00.000Z');
    expect((await books(article)).books).toHaveLength(2);
  });
  it('adds one, moves it through the states and remembers where it came from', async () => {
    const added = await call('/books', { bookId: 'apple:1', fromItemId: article });
    expect(added).toMatchObject({ status: 201, body: { created: true, state: 'want' } });
    const { itemId } = added.body;
    const list = async (query: string) =>
      (await call(`/items?type=book&${query}`)).body.items.map((item: { id: string }) => item.id);
    expect(await list('completed=false&started=false')).toEqual([itemId]);
    expect((await call(`/items/${itemId}`)).body.content).toMatchObject({
      type: 'book',
      title: 'Life and Fate',
      creator: 'Vasily Grossman',
    });
    expect((await call(`/items/${itemId}/books`)).body.from).toMatchObject([
      { itemId: article, title: 'How To Read More' },
    ]);

    const again = await call('/books', { bookId: 'apple:1', state: 'reading' });
    expect(again).toMatchObject({ status: 200, body: { itemId, created: false } });
    expect(await list('completed=false&started=true')).toEqual([itemId]);
    expect(await list('completed=false&started=false')).toEqual([]);
    expect((await call('/library')).body.counts.inProgress).toBe(1);
    const { progress } = (await call(`/items/${itemId}`)).body;
    expect(progress).toMatchObject({ startedAt: expect.any(String), completedAt: null });

    const read = await call(`/items/${itemId}/progress`, { completed: true }, 'PATCH');
    expect(read.body).toMatchObject({ startedAt: progress.startedAt });
    expect((await books(article)).books.map((book) => book.state)).toEqual(['read', null]);
    expect((await books(article)).books[0].itemId).toBe(itemId);
  });
  it('searches the catalogue and refuses a book it never showed', async () => {
    const { body } = await call('/books/search?q=the%20diamond%20age');
    expect(body.books).toMatchObject([{ id: 'apple:2', state: null }]);
    expect((await call('/books', { bookId: 'apple:99' })).status).toBe(404);
  });
  it('makes a book of a link that was saved as an article', async () => {
    const { itemId } = (await call('/books', { bookId: 'apple:2' })).body;
    await vi.waitFor(async () =>
      expect((await call(`/items/${itemId}`)).body.content.title).toBe('The Diamond Age')
    );
    await runtime.db
      .prepare(
        `UPDATE contributions SET value_json='"article"' WHERE field='type' AND content_id=(SELECT content_id FROM personal_items WHERE id=?)`
      )
      .bind(itemId)
      .run();
    await runtime.db
      .prepare("UPDATE personal_items SET content_type='article' WHERE id=?")
      .bind(itemId)
      .run();
    expect((await call('/books', { bookId: 'apple:2', state: 'reading' })).body).toMatchObject({
      itemId,
      state: 'reading',
    });
    expect((await call(`/items/${itemId}`)).body.content.type).toBe('book');
    const { body } = await call('/books/search?q=the%20diamond%20age');
    expect(body.books).toMatchObject([{ id: 'apple:2', itemId, state: 'reading' }]);
  });
  it('finds and moves a book of theirs that no catalogue knows', async () => {
    const { itemId } = (await call('/books', { bookId: 'apple:2', state: 'reading' })).body;
    const find = async (q: string) =>
      (await call(`/books?q=${encodeURIComponent(q)}`)).body.books.map(
        (book: { itemId: string; state: string | null }) => [book.itemId, book.state]
      );
    expect(await find('diamond age by Stephenson')).toEqual([[itemId, 'reading']]);
    expect(await find('diamond age Grossman')).toEqual([]);
    expect((await call('/books', { itemId, state: 'read' })).body).toEqual({
      itemId,
      created: false,
      state: 'read',
    });
    expect(await find('the diamond age')).toEqual([[itemId, 'read']]);
    // Put away, it is still found, and moving it brings it back.
    await call(`/items/${itemId}`, { archived: true }, 'PATCH');
    expect(await find('the diamond age')).toEqual([[itemId, null]]);
    await call('/books', { itemId, state: 'reading' });
    expect(await find('the diamond age')).toEqual([[itemId, 'reading']]);
    expect((await call('/books', { itemId: article, state: 'read' })).status).toBe(404);
    expect((await call('/books', { state: 'read' })).status).toBe(422);
    expect((await call('/books', { itemId, bookId: 'apple:2' })).status).toBe(422);
  });
  it('lets an agent add a book by name, then mark it finished', async () => {
    const client = new Client({ name: 'book-agent', version: '1.0.0' });
    await client.connect(
      new StreamableHTTPClientTransport(new URL('http://localhost/mcp'), {
        requestInit: { headers: { authorization: `Bearer ${agentToken}` } },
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
      })
    );
    const tool = async (name: string, args: Record<string, unknown>) => {
      const { isError, structuredContent } = await client.callTool({ name, arguments: args });
      return { isError, body: structuredContent as any }; // eslint-disable-line @typescript-eslint/no-explicit-any
    };
    try {
      const found = await tool('zine_find_book', { query: 'life and fate' });
      expect(found.body).toEqual({
        yours: [],
        catalogue: [
          { bookId: 'apple:1', title: 'Life and Fate', author: 'Vasily Grossman', year: '2011' },
        ],
        catalogueAvailable: true,
      });
      const added = await tool('zine_set_book', { bookId: 'apple:1', state: 'want' });
      expect(added.body).toMatchObject({ status: 201, result: { created: true, state: 'want' } });
      const { itemId } = added.body.result;
      // The catalogue being away does not keep them from finishing a book they have.
      catalogueUp = false;
      const again = await tool('zine_find_book', { query: 'fate Grossman' });
      expect(again.body).toEqual({
        yours: [{ itemId, title: 'Life and Fate', author: 'Vasily Grossman', state: 'want' }],
        catalogue: [],
        catalogueAvailable: false,
      });
      expect((await tool('zine_find_book', { query: 'never heard of it' })).isError).toBe(true);
      catalogueUp = true;
      const done = await tool('zine_set_book', { itemId, state: 'read' });
      expect(done.body.result).toEqual({ itemId, created: false, state: 'read' });
      expect((await tool('zine_find_book', { query: 'life and fate' })).body).toMatchObject({
        yours: [{ itemId, state: 'read' }],
        catalogue: [],
      });
      expect((await tool('zine_set_book', { bookId: 'apple:1' })).isError).toBe(true);
    } finally {
      catalogueUp = true;
      await client.close();
    }
  });
  it('puts a digest of a book below the book', async () => {
    const { body } = await call('/books/search?q=summary%20of%20the%20diamond%20age');
    expect(body.books.map((book: { id: string }) => book.id)).toEqual(['apple:2', 'apple:3']);
  });
  it('links a book to its audiobook, and only to its own', async () => {
    const { itemId } = (await call('/books', { bookId: 'apple:2', state: 'want' })).body;
    audiobooks = undefined;
    expect((await books(itemId)).audiobook).toBeNull();
    audiobooks = [
      null,
      spotify('a', 'Summary of The Diamond Age', 'Neal Stephenson'),
      spotify('b', 'The Diamond Age', 'Somebody Else'),
    ];
    // The outage was not remembered; "none" is, for a week.
    expect((await books(itemId)).audiobook).toBeNull();
    const asked = spotifyAsks.length;
    audiobooks.push(
      spotify('c', 'The Diamond Age', 'Neal Stephenson', ['de']),
      spotify('d', "The Diamond Age: Or, a Young Lady's Illustrated Primer", 'Neal Stephenson')
    );
    expect((await books(itemId)).audiobook).toBeNull();
    expect(spotifyAsks).toHaveLength(asked);
    await runtime.db
      .prepare("UPDATE book_searches SET checked_at=? WHERE query LIKE 'spotify1:%'")
      .bind('2026-01-01T00:00:00.000Z')
      .run();
    const link = `https://open.spotify.com/show/${'d'.repeat(22)}`;
    expect((await books(itemId)).audiobook).toBe(link);
    expect((await books(itemId)).audiobook).toBe(link);
    expect(spotifyAsks).toHaveLength(asked + 1);
    expect(Object.fromEntries(spotifyAsks.at(-1)!.searchParams)).toEqual({
      market: 'US',
      q: 'The Diamond Age Neal Stephenson',
      type: 'audiobook',
      limit: '10',
    });
  });

  it('leaves nothing behind when the save is deleted', async () => {
    await runtime.mf.dispatchFetch(`https://api.test/v1/items/${article}`, {
      method: 'DELETE',
      headers: { authorization: `Bearer ${token}` },
    });
    const row = await runtime.db
      .prepare('SELECT COUNT(*) AS n FROM item_books')
      .first<{ n: number }>();
    expect(row!.n).toBe(0);
  });
});

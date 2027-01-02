import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { authorPictureOf, bylineOf, ownsSite, pageFactsOf, siteNameOf } from '../src/byline';
import { deleteItem, save, saveSchema } from '../src/items';
import { responseContract } from '../src/openapi';
import { xHandleOf } from '../src/people';
import type { Social } from '../src/people-derive';
import { extractWebDocument } from '../src/providers/web';
import { publicAddress } from '../src/remote';
import type { Env } from '../src/types';

const x = (handle: string): Social => ({
  platform: 'x',
  handle,
  url: `https://x.com/${handle}`,
  source: 'web',
});
const blog = (host: string): Social => ({
  platform: 'blog',
  handle: host,
  url: `https://${host}`,
  source: 'web',
});
const who = (name: string, links: Social[] = [], creator = name) => ({
  name,
  links,
  makes: [{ creator, role: 'maker' as const }],
});
const article = (url: string, creator?: string, more: Record<string, unknown> = {}) => ({
  type: 'article',
  url,
  creator,
  ...more,
});
/** What an article is shown as being by: "person: Name", "site: Name", or null. */
const shown = (content: Record<string, unknown>, ...people: ReturnType<typeof who>[]) => {
  const byline = bylineOf(content, people);
  return byline && `${byline.kind}: ${byline.kind === 'person' ? byline.person.name : byline.name}`;
};

describe('whose site a page is on', () => {
  it.each([
    [
      'their blog link',
      'https://experimental-history.com/p/x',
      who('Adam Mastroianni', [blog('experimental-history.com')]),
    ],
    [
      'a blog under a path',
      'https://smallcultfollowing.com/babysteps/blog/x',
      who('Niko Matsakis', [blog('smallcultfollowing.com/babysteps')]),
    ],
    ['their name', 'https://www.karrisaarinen.com/x', who('Karri Saarinen')],
    ['their name but for an initial', 'https://devonestes.com/x', who('Devon C. Estes')],
    ['their surname', 'https://arslan.io/x', who('Fatih Arslan')],
    ['an initial and the surname', 'https://ghuntley.com/x', who('Geoffrey Huntley')],
    ['their X handle', 'https://mitchellh.com/x', who('Mitchell Hashimoto', [x('mitchellh')])],
    ['their Substack', 'https://thorstenball.substack.com/p/x', who('Thorsten Ball')],
    ['their Medium page', 'https://medium.com/@janeroe/x', who('Jane Roe')],
  ])('knows it by %s', (_, url, person) => {
    expect(ownsSite(person, url)).toBe(true);
  });
  it.each([
    ['another site', 'https://quillette.com/x', who('Steven Pinker', [x('sapinker')])],
    ['a blog elsewhere', 'https://aboard.com/x', who('Paul Ford', [blog('ftrain.com')])],
    ['a guest on a personal site', 'https://martinfowler.com/x', who('Rachel Laycock')],
    ['a first name', 'https://claude.com/x', who('Claude Roe')],
    [
      'a shared host as the blog link',
      'https://medium.com/@other/x',
      who('Jane Roe', [blog('medium.com')]),
    ],
    [
      'another part of the host their blog is on',
      'https://uni.example/news/x',
      who('Jane Roe', [blog('uni.example/~jroe')]),
    ],
  ])('does not take %s for theirs', (_, url, person) => {
    expect(ownsSite(person, url)).toBe(false);
  });
  it('knows a site named after them, however its address reads', () => {
    const armin = who('Armin Ronacher');
    expect(ownsSite(armin, 'https://lucumr.pocoo.org/x', 'Armin Ronacher')).toBe(true);
    expect(ownsSite(armin, 'https://lucumr.pocoo.org/x', "Armin Ronacher's Blog")).toBe(true);
    expect(ownsSite(armin, 'https://lucumr.pocoo.org/x', 'Armin Ronacher Interviews')).toBe(false);
  });
});

describe('who an article is shown as being by', () => {
  const pinker = who('Steven Pinker', [x('sapinker')]);
  it('is the person on their own site, by their real name', () => {
    const larson = who('Will Larson', [blog('lethain.com')], 'Lethain');
    expect(shown(article('https://lethain.com/x', 'Lethain'), larson)).toBe('person: Will Larson');
  });
  it('is the publication someone wrote for', () => {
    const content = article('https://quillette.com/x', 'Steven Pinker', {
      source: { name: 'Quillette' },
      creatorImageUrl: 'https://quillette.com/logo.png',
    });
    expect(bylineOf(content, [pinker])).toEqual({
      kind: 'site',
      name: 'Quillette',
      image: 'https://quillette.com/logo.png',
    });
  });
  it('names a site from its JSON-LD, else by its host', () => {
    const structuredData = [
      { '@type': 'NewsArticle', publisher: { '@type': 'Organization', name: 'The New Yorker' } },
    ];
    expect(
      shown(article('https://www.newyorker.com/x', 'Steven Pinker', { structuredData }), pinker)
    ).toBe('site: The New Yorker');
    expect(shown(article('https://www.newyorker.com/x', 'Steven Pinker'), pinker)).toBe(
      'site: newyorker.com'
    );
    expect(siteNameOf({ name: 'www.newyorker.com' }, pageFactsOf(structuredData))).toBe(
      'The New Yorker'
    );
  });
  it("never shows an author's photo as the site's icon", () => {
    const photo = 'https://quillette.com/pinker.jpg';
    const structuredData = {
      '@graph': [{ '@type': 'Article', author: { name: 'Steven Pinker', image: { url: photo } } }],
    };
    expect(
      bylineOf(
        article('https://quillette.com/x', 'Steven Pinker', {
          structuredData,
          creatorImageUrl: photo,
        }),
        [pinker]
      )
    ).toMatchObject({ kind: 'site', image: null });
  });
  it('leaves the creator line when it is a publication, unknown, or on a shared host', () => {
    const ben = who('Ben Thompson', [x('benthompson')], 'Stratechery by Ben Thompson');
    expect(
      shown(article('https://stratechery.com/x', 'Stratechery by Ben Thompson'), ben)
    ).toBeNull();
    expect(shown(article('https://ampcode.com/x', 'Ampcode'))).toBeNull();
    expect(
      shown(article('https://nothinghuman.substack.com/p/x', 'Ivan Vendrov'), who('Ivan Vendrov'))
    ).toBeNull();
    expect(
      shown({ ...article('https://example.com/x', 'Steven Pinker'), type: 'video' }, pinker)
    ).toBeNull();
  });
  it('keeps every name when several people write on their own site', () => {
    const line = 'Jane Roe, John Doe';
    const jane = who('Jane Roe', [], line);
    const john = who('John Doe', [], line);
    expect(shown(article('https://janeroe.com/x', line), jane, john)).toBeNull();
    expect(shown(article('https://blog.exe.example/x', line), jane, john)).toBe(
      'site: blog.exe.example'
    );
  });
  it('finds the author of a page that names nobody only by their blog or full name', () => {
    const larson = who('Will Larson', [blog('lethain.com')]);
    const forbes = who('Kelly Forbes', [x('forbeskelly')]);
    expect(shown(article('https://lethain.com/x'), larson, forbes)).toBe('person: Will Larson');
    expect(shown(article('https://www.forbes.com/x'), larson, forbes)).toBeNull();
  });
});

describe("the picture beside the author's name in the reader", () => {
  const icon = 'https://weekly.example/apple-touch-icon.png';
  const photo = 'https://weekly.example/jane.jpg';
  const piece = (creator: string, more: Record<string, unknown> = {}) =>
    article('https://weekly.example/x', creator, { creatorImageUrl: icon, ...more });
  const jane = (image: string | null) => ({ ...who('Jane Roe'), image });
  const none = () => undefined;
  it('is their X picture, whoever they wrote it for', () => {
    expect(authorPictureOf(piece('Jane Roe'), [jane(`itm_1\n${icon}`)], () => 'xavatar:j:1')).toBe(
      'xavatar:j:1'
    );
  });
  it("is from the account looked up for them, not one their publisher's pages link to", () => {
    const linked: Social = { ...x('weekly'), source: 'notes' };
    expect(xHandleOf(who('Jane Roe', [linked, x('jr_writes')]))).toBe('jr_writes');
    expect(xHandleOf(who('Jane Roe', [linked, x('jr_writes'), x('janeroe')]))).toBe('janeroe');
    expect(xHandleOf(who('Jane Roe', [linked]))).toBe('weekly');
  });
  it("is never the site's icon, but is a photo of them", () => {
    expect(authorPictureOf(piece('Jane Roe'), [jane(`itm_1\n${icon}`)], none)).toBeNull();
    expect(authorPictureOf(piece('Jane Roe'), [jane('person:k:1')], none)).toBe('person:k:1');
    expect(
      authorPictureOf(
        piece('Jane Roe', {
          creatorImageUrl: photo,
          structuredData: [{ '@type': 'Article', author: { name: 'Jane Roe', image: photo } }],
        }),
        [jane(`itm_1\n${photo}`)],
        none
      )
    ).toBe(`itm_1\n${photo}`);
  });
  it("is a publication's own, and none for several authors", () => {
    expect(authorPictureOf(piece('The Weekly'), [], none)).toBe(icon);
    expect(authorPictureOf(piece('Jane Roe, John Doe'), [jane('person:k:1')], none)).toBeNull();
  });
});

describe('what the byline is worked out from', () => {
  it('stores what a site calls itself', () => {
    const { contributions } = extractWebDocument({
      url: 'https://quillette.example/x',
      headers: new Headers({ 'content-type': 'text/html' }),
      text: '<html><head><title>T</title><meta property="og:site_name" content=" Quillette "></head><body></body></html>',
    });
    expect(contributions.find((value) => value.field === 'source')?.value).toEqual({
      name: 'Quillette',
      kind: 'publication',
    });
  });
  it('reaches Gravatar and WordPress, and still no reserved address', () => {
    for (const address of ['192.0.73.2', '192.0.77.2', '192.0.66.195', '192.1.0.1'])
      expect(publicAddress(address)).toBe(true);
    for (const address of ['192.0.0.8', '192.0.2.1', '192.168.1.1', '10.0.0.1', '127.0.0.1'])
      expect(publicAddress(address)).toBe(false);
  });
});

describe('content.byline', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  const tokens: Record<string, string> = {};
  const OWNER = { userId: 'byline-owner', contributor: 'fixture' };
  async function add(url: string, fields: Record<string, unknown>) {
    const saved = await save(env, OWNER, saveSchema.parse({ url }));
    const at = new Date().toISOString();
    for (const [field, value] of Object.entries({ type: 'article', ...fields }))
      await runtime.db
        .prepare(
          "INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,?,?,NULL,'{}','fixture','source',5,?,?)"
        )
        .bind(
          `enr_${crypto.randomUUID()}`,
          saved.body.item.contentId,
          field,
          JSON.stringify(value),
          at,
          at
        )
        .run();
    return saved.body.item.id as string;
  }
  async function get(path: string, owner = OWNER.userId, headers: Record<string, string> = {}) {
    const response = await runtime.mf.dispatchFetch(`https://api.test${path}`, {
      headers: { authorization: `Bearer ${tokens[owner]}`, ...headers },
    });
    expect(response.status).toBe(200);
    const body = await response.json();
    const route = path.replace(/\?.*/, '').replace(/itm_\w+/, '{itemId}');
    expect(responseContract('GET', route, 200)!.safeParse(body).error?.issues ?? []).toEqual([]);
    return body;
  }
  type Shown = { id: string; content: { byline?: Record<string, unknown> } };
  const bylineOn = async (itemId: string) =>
    ((await get(`/v1/items/${itemId}`)) as Shown).content.byline;
  beforeAll(async () => {
    runtime = await runtimeHarness({ outbound: async () => new Response('', { status: 503 }) });
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    for (const owner of [OWNER.userId, 'byline-other']) tokens[owner] = await runtime.token(owner);
  }, 60000);
  afterAll(() => runtime.mf.dispose());

  it('is on the item, in lists and on Home cards alike, and only where something is known', async () => {
    const image = 'https://images.example/a.png';
    const own = await add('https://imanihart.com/one', {
      creator: 'Imani Hart',
      creatorImageUrl: image,
    });
    const guest = await add('https://weekly.example/two', {
      creator: 'Imani Hart',
      creatorImageUrl: image,
      source: { name: 'The Weekly', kind: 'publication' },
    });
    // Its page names the site; the item itself does not.
    const older = await add('https://older.example/three', { creator: 'Imani Hart' });
    const key = 'private/byline/page.json';
    await env.ARTIFACTS.put(
      key,
      JSON.stringify([{ '@type': 'Article', publisher: { name: 'The Older Weekly' } }])
    );
    await runtime.db
      .prepare(
        "INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) SELECT 'enr_page',content_id,owner_id,'structuredData',NULL,?,'{}','fixture','source',5,'2026-01-01','2026-01-01' FROM personal_items WHERE id=?"
      )
      .bind(key, older)
      .run();
    // Never worked out for a card: until People has been, creator lines stand.
    expect(await bylineOn(own)).toBeUndefined();
    await get('/v1/people');
    await expect
      .poll(() => runtime.db.prepare('SELECT COUNT(*) AS n FROM people_lists').first<number>('n'))
      .toBe(1);

    const person = await bylineOn(own);
    expect(person).toMatchObject({ kind: 'person', name: 'Imani Hart' });
    expect(person?.personId).toMatch(/^per_/);
    const site = await bylineOn(guest);
    expect(site).toEqual({
      kind: 'site',
      name: 'The Weekly',
      personId: null,
      imageUrl: expect.stringContaining(`/v1/img/items/${guest}/creator`),
    });
    expect(await bylineOn(older)).toMatchObject({ kind: 'site', name: 'The Older Weekly' });
    // The page was read once: what it said is kept, and goes with the item.
    await env.ARTIFACTS.delete(key);
    const expected = { [own]: person, [guest]: site, [older]: await bylineOn(older) };
    expect(expected[older]).toMatchObject({ name: 'The Older Weekly' });

    const { items } = (await get('/v1/items?status=saved')) as { items: Shown[] };
    expect(Object.fromEntries(items.map((item) => [item.id, item.content.byline]))).toEqual(
      expected
    );
    const home = (await get('/v1/home')) as { sections: { cards: Shown[] }[] };
    const cards = home.sections.flatMap((section) => section.cards);
    expect(cards.length).toBeGreaterThan(0);
    for (const card of cards) expect(card.content.byline).toEqual(expected[card.id]);
    // Agents and exports get items as stored.
    const raw = (await get(`/v1/items/${own}`, OWNER.userId, {
      'x-zine-raw-images': '1',
    })) as Shown;
    expect(raw.content.byline).toBeUndefined();

    // The reader keeps the writer's name, so it has their picture and not the site's.
    await runtime.db
      .prepare('UPDATE people_lists SET data_json=replace(data_json,?,?)')
      .bind('"links":[]', `"links":[${JSON.stringify(x('imanihart'))}]`)
      .run();
    await runtime.db.exec("UPDATE people_lists SET list_key=list_key||'x'");
    const at = new Date().toISOString();
    await runtime.db
      .prepare('INSERT INTO people_x_avatars(handle,url,seen_at,created_at) VALUES(?,?,?,?)')
      .bind('imanihart', 'https://pbs.twimg.com/profile_images/1/a.jpg', at, at)
      .run();
    const read = await add('https://weekly.example/four', {
      creator: 'Imani Hart',
      creatorImageUrl: image,
      article: { text: 'Words.', blocks: [{ kind: 'paragraph', spans: [{ text: 'Words.' }] }] },
    });
    expect(await get(`/v1/items/${read}/reader`)).toMatchObject({
      creator: 'Imani Hart',
      creatorImageUrl: expect.stringContaining('/v1/img/x/imanihart?v='),
    });
    // A page that names nobody, on their own site: the reader names them as the item does.
    const unnamed = await add('https://imanihart.com/five', {
      article: { text: 'Words.', blocks: [{ kind: 'paragraph', spans: [{ text: 'Words.' }] }] },
    });
    expect(await bylineOn(unnamed)).toMatchObject({ kind: 'person', name: 'Imani Hart' });
    expect(await get(`/v1/items/${unnamed}/reader`)).toMatchObject({
      creator: 'Imani Hart',
      creatorImageUrl: expect.stringContaining('/v1/img/x/imanihart?v='),
    });
    await deleteItem(env, OWNER.userId, unnamed);
    await deleteItem(env, OWNER.userId, read);

    await deleteItem(env, OWNER.userId, older);
    expect(
      await runtime.db
        .prepare('SELECT COUNT(*) AS n FROM item_sites WHERE item_id=?')
        .bind(older)
        .first('n')
    ).toBe(0);
  });
});

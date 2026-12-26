import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { bylineOf, ownsSite, siteNameOf } from '../src/byline';
import { save, saveSchema } from '../src/items';
import { responseContract } from '../src/openapi';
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
    expect(siteNameOf({ name: 'www.newyorker.com' }, structuredData)).toBe('The New Yorker');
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

describe('GET /v1/people?item=', () => {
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
  async function ask(query: string, owner = OWNER.userId) {
    const response = await runtime.mf.dispatchFetch(`https://api.test/v1/people?${query}`, {
      headers: { authorization: `Bearer ${tokens[owner]}` },
    });
    expect(response.status).toBe(200);
    const body = await response.json();
    expect(responseContract('GET', '/v1/people', 200)!.safeParse(body).error?.issues ?? []).toEqual(
      []
    );
    return (body as { byline?: Record<string, unknown> | null }).byline;
  }
  beforeAll(async () => {
    runtime = await runtimeHarness({ outbound: async () => new Response('', { status: 503 }) });
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    for (const owner of [OWNER.userId, 'byline-other']) tokens[owner] = await runtime.token(owner);
  }, 60000);
  afterAll(() => runtime.mf.dispose());

  it('gives the person on their own site, the site elsewhere, and nothing of anyone else', async () => {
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
    const creator = `creator=${encodeURIComponent('Imani Hart')}`;
    const person = await ask(`${creator}&item=${own}`);
    expect(person).toMatchObject({ kind: 'person', name: 'Imani Hart' });
    expect(person?.personId).toMatch(/^per_/);
    expect(await ask(`${creator}&item=${guest}`)).toMatchObject({
      kind: 'site',
      name: 'The Weekly',
      personId: null,
      imageUrl: expect.stringContaining(`/v1/img/items/${guest}/creator`),
    });
    expect(await ask(creator)).toBeUndefined();
    expect(await ask(`item=${own}`, 'byline-other')).toBeNull();
  });
});

import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { save, saveSchema } from '../src/items';
import { responseContract } from '../src/openapi';
import { socialProfile, socialUrl, type Person } from '../src/people-derive';
import {
  blueskyPosts,
  confirmOwnWords,
  discoverFeed,
  feedWriting,
  fetchPeoplePosts,
  mastodonPosts,
  personPosts,
  postedLately,
  stripHtml,
  type FetchedText,
  type PostsFetcher,
} from '../src/people-posts';
import { lookUpPendingProfiles, verifiedSocials } from '../src/people-profiles';
import { parseFeed } from '../src/providers/feed';
import type { Env } from '../src/types';

const DID = 'did:plc:abcdefghijklmnopqrstuvwx';
const LONG =
  'The thing I keep coming back to: prompt injection is still unsolved, and every new agent feature widens the blast radius.';

const bskyFeed = (at: string) => ({
  feed: [
    {
      post: {
        uri: `at://${DID}/app.bsky.feed.post/3kaaa`,
        author: { did: DID, handle: 'simon.example' },
        record: { text: 'New post', createdAt: at },
        embed: {
          $type: 'app.bsky.embed.external#view',
          external: {
            uri: 'https://simon.example/2026/agents',
            title: 'Agents and the lethal trifecta, a year on',
            thumb: 'https://cdn.bsky.app/img/thumb.jpg',
          },
        },
      },
    },
    {
      // A repost of someone else.
      post: {
        uri: 'at://did:plc:other/app.bsky.feed.post/3kbbb',
        author: { did: 'did:plc:other', handle: 'other.example' },
        record: { text: LONG, createdAt: at },
      },
      reason: { $type: 'app.bsky.feed.defs#reasonRepost' },
    },
    {
      // A reply.
      post: {
        uri: `at://${DID}/app.bsky.feed.post/3kccc`,
        author: { did: DID, handle: 'simon.example' },
        record: { text: LONG, createdAt: at, reply: { parent: {} } },
      },
      reply: { parent: {} },
    },
    {
      // Short, no link: dropped.
      post: {
        uri: `at://${DID}/app.bsky.feed.post/3kddd`,
        author: { did: DID, handle: 'simon.example' },
        record: { text: 'lol', createdAt: at },
      },
    },
    {
      // Long enough on its own.
      post: {
        uri: `at://${DID}/app.bsky.feed.post/3keee`,
        author: { did: DID, handle: 'simon.example' },
        record: { text: LONG, createdAt: at },
      },
    },
    {
      // A link in the text only.
      post: {
        uri: `at://${DID}/app.bsky.feed.post/3kfff`,
        author: { did: DID, handle: 'simon.example' },
        record: {
          text: 'Slides are up',
          createdAt: at,
          facets: [
            {
              features: [
                { $type: 'app.bsky.richtext.facet#link', uri: 'https://www.talks.example/llms' },
              ],
            },
          ],
        },
      },
    },
  ],
});

const mastodonStatuses = (at: string) => [
  {
    id: '111',
    url: 'https://hachyderm.example/@simon/111',
    created_at: at,
    visibility: 'public',
    content: `<p>${LONG}</p><p>Second <a href="https://hachyderm.example/tags/ai" class="mention hashtag">#<span>ai</span></a> paragraph<br>new line</p>`,
    reblog: null,
    in_reply_to_id: null,
    media_attachments: [],
  },
  {
    id: '112',
    url: 'https://hachyderm.example/@simon/112',
    created_at: at,
    visibility: 'public',
    content: '<p>Read this</p>',
    card: {
      url: 'https://blog.example/post',
      title: 'A post',
      image: 'https://blog.example/i.png',
    },
    reblog: null,
    in_reply_to_id: null,
  },
  {
    id: '113',
    url: 'https://hachyderm.example/@simon/113',
    created_at: at,
    content: `<p>${LONG}</p>`,
    reblog: { id: '9' },
    in_reply_to_id: null,
  },
  {
    id: '114',
    url: 'https://hachyderm.example/@simon/114',
    created_at: at,
    content: `<p>${LONG}</p>`,
    reblog: null,
    in_reply_to_id: '100',
  },
  {
    id: '115',
    url: 'https://hachyderm.example/@simon/115',
    created_at: at,
    content: '<p>short <a href="https://hachyderm.example/@bo" class="u-url mention">@bo</a></p>',
    reblog: null,
    in_reply_to_id: null,
  },
];

const rss = (items: { title: string; link: string; at: string }[]) => `<?xml version="1.0"?>
<rss version="2.0"><channel><title>Simon's Weblog</title><link>https://simon.example/</link>
${items
  .map(
    (item) =>
      `<item><title>${item.title}</title><link>${item.link}</link><guid>${item.link}</guid><pubDate>${new Date(item.at).toUTCString()}</pubDate></item>`
  )
  .join('\n')}
</channel></rss>`;

/** A fake web: URL → answer. Records what was asked. */
function fakeWeb(pages: Record<string, string | (() => string)>) {
  const asked: string[] = [];
  const fetcher: PostsFetcher = async (url) => {
    asked.push(url);
    const page = pages[url];
    if (page === undefined) throw new Error(`offline ${url}`);
    const text = typeof page === 'function' ? page() : page;
    const answer: FetchedText = {
      url,
      text,
      contentType: text.startsWith('<?xml')
        ? 'application/rss+xml'
        : text.startsWith('<')
          ? 'text/html'
          : 'application/json',
    };
    return answer;
  };
  return { asked, fetcher };
}

describe('own words: finding accounts', () => {
  it('reads Bluesky profiles everywhere, Mastodon and blogs only when claimed', () => {
    expect(socialProfile('https://bsky.app/profile/SimonWillison.net')).toEqual({
      platform: 'bluesky',
      handle: 'simonwillison.net',
      url: 'https://bsky.app/profile/simonwillison.net',
      source: 'notes',
    });
    expect(socialProfile('https://bsky.app/profile/simon.bsky.social/post/3k')).toBeNull();
    expect(socialProfile('https://bsky.app/profile/nodots')).toBeNull();
    // Show notes never turn a `/@name` page or a site into Mastodon or a blog.
    expect(socialProfile('https://hachyderm.io/@simon')).toBeNull();
    expect(socialProfile('https://simonwillison.net/')).toBeNull();
    expect(socialProfile('https://hachyderm.io/@Simon', 'mastodon')).toEqual({
      platform: 'mastodon',
      handle: 'simon@hachyderm.io',
      url: 'https://hachyderm.io/@simon',
      source: 'notes',
    });
    expect(socialProfile('https://www.youtube.com/@simon', 'mastodon')).toBeNull();
    expect(socialProfile('https://medium.com/@simon', 'mastodon')).toBeNull();
    expect(socialProfile('https://hachyderm.io/@simon/111', 'mastodon')).toBeNull();
    expect(socialProfile('https://www.simonwillison.net/', 'blog')).toEqual({
      platform: 'blog',
      handle: 'simonwillison.net',
      url: 'https://simonwillison.net',
      source: 'notes',
    });
    expect(socialProfile('https://example.com/blog/', 'blog')?.handle).toBe('example.com/blog');
    expect(socialProfile('https://simon.substack.com', 'blog')?.handle).toBe('simon.substack.com');
    expect(socialProfile('https://example.com/2026/01/02/a-post', 'blog')).toBeNull();
    expect(socialProfile('https://example.com/?p=3', 'blog')).toBeNull();
    expect(socialProfile('https://github.com/simonw', 'blog')).toBeNull();
    expect(socialProfile('https://10.0.0.1/', 'blog')).toBeNull();
    expect(socialUrl('mastodon', 'simon@hachyderm.io')).toBe('https://hachyderm.io/@simon');
  });

  it('keeps a new-platform account only with a retrieved page behind it', () => {
    const retrieved = new Set(['simonwillison.net/about']);
    const result = verifiedSocials(
      [
        {
          platform: 'bluesky',
          url: 'https://bsky.app/profile/simonwillison.net',
          evidence_url: 'https://simonwillison.net/about/',
        },
        {
          platform: 'mastodon',
          url: 'https://fedi.example/@simon',
          evidence_url: 'https://simonwillison.net/about',
        },
        {
          platform: 'blog',
          url: 'https://simonwillison.net/',
          evidence_url: 'https://simonwillison.net/about',
        },
        // Not backed by anything retrieved.
        {
          platform: 'mastodon',
          url: 'https://other.example/@simon',
          evidence_url: 'https://nowhere.example/',
        },
        // Claimed as Mastodon but is a YouTube channel.
        {
          platform: 'mastodon',
          url: 'https://youtube.com/@simon',
          evidence_url: 'https://simonwillison.net/about',
        },
      ],
      retrieved
    );
    expect(result.socials.map((social) => [social.platform, social.handle])).toEqual([
      ['bluesky', 'simonwillison.net'],
      ['mastodon', 'simon@fedi.example'],
      ['blog', 'simonwillison.net'],
    ]);
    expect(result.dropped).toBe(2);
  });

  it('resolves Bluesky handles and finds blog feeds, dropping what does not check out', async () => {
    const at = new Date().toISOString();
    const { fetcher } = fakeWeb({
      'https://public.api.bsky.app/xrpc/com.atproto.identity.resolveHandle?handle=simonwillison.net':
        JSON.stringify({ did: DID }),
      'https://public.api.bsky.app/xrpc/com.atproto.identity.resolveHandle?handle=ghost.example':
        JSON.stringify({ error: 'InvalidRequest' }),
      'https://simonwillison.net':
        '<html><head><link rel="alternate" type="application/atom+xml" href="/atom/everything/"></head></html>',
      'https://simonwillison.net/atom/everything/': rss([
        { title: 'A post', link: 'https://simonwillison.net/a', at },
      ]),
      'https://simon.substack.com': '<html><head></head><body>substackcdn.com</body></html>',
      'https://simon.substack.com/feed': rss([
        { title: 'Issue 1', link: 'https://simon.substack.com/p/1', at },
      ]),
      'https://nofeed.example': '<html><head></head></html>',
    });
    const social = (platform: 'bluesky' | 'blog' | 'x', handle: string) => ({
      platform,
      handle,
      url: 'u',
      evidence: 'e',
    });
    const result = await confirmOwnWords(
      [
        social('bluesky', 'simonwillison.net'),
        social('bluesky', 'ghost.example'),
        social('blog', 'simonwillison.net'),
        social('blog', 'simon.substack.com'),
        social('blog', 'nofeed.example'),
        social('blog', 'offline.example'),
        social('x', 'simonw'),
      ],
      fetcher
    );
    expect(result.dropped).toBe(3);
    expect(
      result.socials.map(({ platform, handle, did, feed }) => ({ platform, handle, did, feed }))
    ).toEqual([
      { platform: 'bluesky', handle: 'simonwillison.net', did: DID, feed: undefined },
      {
        platform: 'blog',
        handle: 'simonwillison.net',
        did: undefined,
        feed: 'https://simonwillison.net/atom/everything/',
      },
      {
        platform: 'blog',
        handle: 'simon.substack.com',
        did: undefined,
        feed: 'https://simon.substack.com/feed',
      },
      { platform: 'x', handle: 'simonw', did: undefined, feed: undefined },
    ]);
    // A page that is itself a feed is its own feed.
    const direct = fakeWeb({
      'https://feed.example/rss': rss([{ title: 'T', link: 'https://feed.example/t', at }]),
    });
    expect(await discoverFeed('https://feed.example/rss', direct.fetcher)).toBe(
      'https://feed.example/rss'
    );
  });
});

describe('own words: reading posts', () => {
  const at = '2026-12-19T10:00:00.000Z';

  it('keeps Bluesky posts with a link or enough to say, never reposts or replies', () => {
    const posts = blueskyPosts(bskyFeed(at), DID);
    expect(posts.map((post) => post.url)).toEqual([
      'https://bsky.app/profile/simon.example/post/3kaaa',
      'https://bsky.app/profile/simon.example/post/3keee',
      'https://bsky.app/profile/simon.example/post/3kfff',
    ]);
    expect(posts[0]).toMatchObject({
      text: 'New post',
      createdAt: at,
      kind: 'post',
      link: {
        url: 'https://simon.example/2026/agents',
        title: 'Agents and the lethal trifecta, a year on',
        image: 'https://cdn.bsky.app/img/thumb.jpg',
        domain: 'simon.example',
      },
    });
    expect(posts[1].link).toBeNull();
    expect(posts[2].link).toEqual({
      url: 'https://www.talks.example/llms',
      title: null,
      image: null,
      domain: 'talks.example',
    });
  });

  it('strips Mastodon HTML and keeps own public posts only', () => {
    const posts = mastodonPosts(mastodonStatuses(at));
    expect(posts.map((post) => post.postId)).toEqual(['111', '112']);
    expect(posts[0].text).toBe(`${LONG}\n\nSecond #ai paragraph\nnew line`);
    // A hashtag is not a shared link.
    expect(posts[0].link).toBeNull();
    expect(posts[1].link).toEqual({
      url: 'https://blog.example/post',
      title: 'A post',
      image: 'https://blog.example/i.png',
      domain: 'blog.example',
    });
    expect(stripHtml('<p>a &amp; b</p><script>x</script>')).toBe('a & b');
  });

  it('reads a blog feed as writing', () => {
    const feed = parseFeed(
      rss([{ title: 'Things I learned', link: 'https://simon.example/things', at }]),
      'https://simon.example/feed'
    );
    expect(feedWriting(feed)).toEqual([
      {
        postId: 'https://simon.example/things',
        url: 'https://simon.example/things',
        text: 'Things I learned',
        createdAt: at,
        kind: 'writing',
        link: {
          url: 'https://simon.example/things',
          title: 'Things I learned',
          image: null,
          domain: 'simon.example',
        },
      },
    ]);
  });
});

describe('own words: stored, served and in Lately', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;
  const OWNER = { userId: 'words-owner', contributor: 'fixture' };
  let sequence = 0;

  async function sql(query: string, ...params: unknown[]) {
    await runtime.db
      .prepare(query)
      .bind(...params)
      .run();
  }
  async function item(url: string, fields: Record<string, unknown>) {
    const saved = await save(env, OWNER, saveSchema.parse({ url }));
    for (const [field, value] of Object.entries(fields)) {
      const at = new Date(Date.UTC(2026, 0, 1, 0, 0, ++sequence)).toISOString();
      await sql(
        'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,?,?,NULL,?,?,?,0,?,?)',
        `enr_wrd${String(sequence).padStart(4, '0')}`,
        saved.body.item.contentId,
        field,
        JSON.stringify(value),
        JSON.stringify({ method: 'fixture' }),
        'fixture',
        'source',
        at,
        at
      );
    }
  }
  const profile = (socials: Record<string, unknown>[]) =>
    JSON.stringify({ socials: socials.map((s) => ({ evidence: 'https://e.example', ...s })) });
  const bluesky = {
    platform: 'bluesky',
    handle: 'senra.example',
    url: 'https://bsky.app/profile/senra.example',
    did: DID,
  };
  const mastodon = {
    platform: 'mastodon',
    handle: 'senra@social.example',
    url: 'https://social.example/@senra',
  };
  const blog = {
    platform: 'blog',
    handle: 'senra.example',
    url: 'https://senra.example',
    feed: 'https://senra.example/feed',
  };

  beforeAll(async () => {
    runtime = await runtimeHarness({
      outbound: async () => new Response('offline', { status: 503 }),
    });
    env = { DB: runtime.db } as unknown as Env;
    token = await runtime.token(OWNER.userId);
    // David Senra, with his Bluesky, Mastodon, blog and X in his show notes.
    const notes =
      'Notes https://x.com/davidsenra https://bsky.app/profile/senra.example https://www.threads.com/@davidsenra';
    for (const n of [1, 2])
      await item(`https://example.com/senra-${n}`, { creator: 'David Senra', description: notes });
  });
  afterAll(async () => runtime?.close());

  it('reads followed people at most hourly, within budgets, and keeps posts 30 days and writing 180', async () => {
    const now = Date.now();
    const recent = new Date(now - 2 * 86_400_000).toISOString();
    const old = new Date(now - 40 * 86_400_000).toISOString();
    const at = new Date(now).toISOString();
    await sql(
      'INSERT INTO people_profiles(key,name,context_json,profile_json,seen_at,created_at,followed_at) VALUES(?,?,?,?,?,?,?)',
      'davidsenra',
      'David Senra',
      '{"name":"David Senra","sources":[]}',
      profile([
        bluesky,
        mastodon,
        blog,
        { platform: 'x', handle: 'davidsenra', url: 'https://x.com/davidsenra' },
      ]),
      at,
      at,
      at
    );
    // Someone nobody follows is not read.
    await sql(
      'INSERT INTO people_profiles(key,name,context_json,profile_json,seen_at,created_at) VALUES(?,?,?,?,?,?)',
      'annalee',
      'Anna Lee',
      '{"name":"Anna Lee","sources":[]}',
      profile([{ ...bluesky, handle: 'anna.example' }]),
      at,
      at
    );
    const { asked, fetcher } = fakeWeb({
      [`https://public.api.bsky.app/xrpc/app.bsky.feed.getAuthorFeed?actor=${encodeURIComponent(DID)}&filter=posts_no_replies&limit=30`]:
        JSON.stringify(bskyFeed(recent)),
      'https://social.example/api/v1/accounts/lookup?acct=senra': JSON.stringify({ id: '42' }),
      'https://social.example/api/v1/accounts/42/statuses?exclude_replies=true&exclude_reblogs=true&limit=30':
        JSON.stringify(mastodonStatuses(old)),
      'https://senra.example/feed': rss([
        { title: 'Old essay', link: 'https://senra.example/old', at: old },
        {
          title: 'Ancient essay',
          link: 'https://senra.example/ancient',
          at: new Date(now - 200 * 86_400_000).toISOString(),
        },
      ]),
    });
    const result = await fetchPeoplePosts(env, { fetcher });
    expect(result).toMatchObject({ people: 1, read: 3, failed: 0 });
    expect(asked.some((url) => url.includes('anna.example'))).toBe(false);
    const rows = await runtime.db
      .prepare('SELECT platform,kind,url FROM person_posts ORDER BY platform,url')
      .all<{ platform: string; kind: string; url: string }>();
    // Mastodon's are 40 days old: past keeping. The 40-day essay stays, the 200-day one does not.
    expect(rows.results.map((row) => `${row.platform}:${row.kind}`)).toEqual([
      'blog:writing',
      'bluesky:post',
      'bluesky:post',
      'bluesky:post',
    ]);
    expect(JSON.stringify(rows.results)).not.toContain(OWNER.userId);
    // Not again within the hour.
    expect((await fetchPeoplePosts(env, { fetcher })).people).toBe(0);
    // A busy host is left alone.
    await sql("UPDATE people_profiles SET posts_checked_at=NULL WHERE key='davidsenra'");
    await sql(
      "INSERT INTO provider_budgets(scope,not_before) VALUES('host:public.api.bsky.app',?) ON CONFLICT(scope) DO UPDATE SET not_before=excluded.not_before",
      new Date(now + 3_600_000).toISOString()
    );
    asked.length = 0;
    await fetchPeoplePosts(env, { fetcher });
    expect(asked.some((url) => url.includes('bsky'))).toBe(false);
    expect(asked.some((url) => url.includes('senra.example/feed'))).toBe(true);
    // Retention: a post past 30 days goes on the next collection.
    await sql(
      "UPDATE person_posts SET created_at=? WHERE platform='bluesky' AND url LIKE '%3keee'",
      old
    );
    await fetchPeoplePosts(env, { fetcher });
    expect(
      (
        await runtime.db
          .prepare("SELECT COUNT(*) AS n FROM person_posts WHERE platform='bluesky'")
          .first<{ n: number }>()
      )?.n
    ).toBe(2);
    // Someone followed everywhere (person_follows) is read too, with no followed source naming them.
    expect((await fetchPeoplePosts(env, { fetcher })).people).toBe(0);
    await sql(
      "INSERT INTO person_follows(owner_id,follow_key,name,options_json,created_at,updated_at) VALUES(?,'annalee','Anna Lee','{}',?,?)",
      OWNER.userId,
      at,
      at
    );
    expect((await fetchPeoplePosts(env, { fetcher })).people).toBe(1);
    await sql("DELETE FROM person_follows WHERE follow_key='annalee'");
    await sql("UPDATE people_profiles SET posts_checked_at=NULL WHERE key='annalee'");
    // A follow found by a name they were joined from, keyed as profiles key names (`normName`).
    await sql(
      `INSERT INTO person_follows(owner_id,follow_key,name,aliases_json,options_json,created_at,updated_at) VALUES(?,'annaqlee','Anna Q. Lee','["Anna Lee"]','{}',?,?)`,
      OWNER.userId,
      at,
      at
    );
    expect((await fetchPeoplePosts(env, { fetcher })).people).toBe(1);
    await sql("DELETE FROM person_follows WHERE follow_key='annaqlee'");
    await sql("UPDATE people_profiles SET posts_checked_at=NULL WHERE key='annalee'");
  });

  it('looks up people someone follows first, so a new lookup version reaches them first', async () => {
    const later = new Date(Date.now() + 60_000).toISOString();
    await sql(
      'INSERT INTO people_profiles(key,name,context_json,seen_at,created_at) VALUES(?,?,?,?,?)',
      'newcomer',
      'New Comer',
      '{"name":"New Comer","sources":[]}',
      later,
      later
    );
    const asked: string[] = [];
    await lookUpPendingProfiles(
      env,
      async (context) => {
        asked.push(context.name);
        throw new Error('fixture');
      },
      1
    );
    expect(asked).toEqual(['David Senra']);
    await sql('UPDATE people_profiles SET claimed_at=NULL,attempts=0,failed_at=NULL,error=NULL');
  });

  it('serves them on the person page, with sources and what Zine cannot read', async () => {
    const call = async (path: string) => {
      const response = await runtime.mf.dispatchFetch(`https://api.test/v1${path}`, {
        headers: { authorization: `Bearer ${token}` },
      });
      return { status: response.status, body: (await response.json()) as Record<string, any> }; // eslint-disable-line @typescript-eslint/no-explicit-any
    };
    const list = await call('/people?section=network');
    const senra = list.body.people.find(
      (person: { name: string }) => person.name === 'David Senra'
    );
    expect(senra.links.map((link: { platform: string }) => link.platform).sort()).toEqual([
      'bluesky',
      'threads',
      'x',
    ]);
    const answer = await call(`/people/${senra.id}/posts`);
    expect(answer.status).toBe(200);
    expect(
      responseContract('GET', '/v1/people/{personId}/posts', 200)!.safeParse(answer.body).error
        ?.issues ?? []
    ).toEqual([]);
    // Only accounts among their links: the blog and Mastodon the lookup found are not in this
    // person's links (they came from show notes only), so only Bluesky is read here.
    expect(answer.body.sources).toEqual([
      {
        platform: 'bluesky',
        handle: 'senra.example',
        url: 'https://bsky.app/profile/senra.example',
      },
    ]);
    expect(answer.body.unsupported).toEqual(['x', 'threads']);
    expect(answer.body.posts).toHaveLength(2);
    expect(answer.body.posts[0]).toMatchObject({ platform: 'bluesky', kind: 'post' });
    expect((await call(`/people/${senra.id}/posts?kind=writing`)).body.posts).toEqual([]);
    const page = await call(`/people/${senra.id}/posts?limit=1`);
    expect(page.body.posts).toHaveLength(1);
    expect(page.body.nextCursor).toBe('1');
  });

  it('adds writing and linked posts of people you follow to Lately, one per person a day', async () => {
    const now = Date.now();
    const day = (n: number, hour = 12) =>
      new Date(
        Math.floor(now / 86_400_000) * 86_400_000 - n * 86_400_000 + hour * 3_600_000
      ).toISOString();
    await sql('DELETE FROM person_posts');
    const insert = (
      id: string,
      kind: string,
      at: string,
      link: boolean,
      platform = 'bluesky',
      handle = 'senra.example'
    ) =>
      sql(
        'INSERT INTO person_posts(id,person_key,platform,handle,post_id,url,text,created_at,link_json,kind,fetched_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)',
        id,
        'davidsenra',
        platform,
        handle,
        id,
        `https://bsky.app/p/${id}`,
        `Text ${id}`,
        at,
        link
          ? JSON.stringify({
              url: `https://l.example/${id}`,
              title: `Link ${id}`,
              image: null,
              domain: 'l.example',
            })
          : null,
        kind,
        at
      );
    await insert('a', 'post', day(1, 9), true);
    await insert('b', 'post', day(1, 15), true);
    await insert('c', 'writing', day(1, 8), true, 'blog', 'senra.example');
    await insert('d', 'post', day(2), false);
    await insert('e', 'post', day(3), true);
    await insert('f', 'post', day(20), true);
    const senra: Person = {
      key: 'c:David Senra',
      parts: ['c:David Senra'],
      name: 'David Senra',
      image: null,
      makes: [],
      links: [
        {
          platform: 'bluesky',
          handle: 'senra.example',
          url: 'https://bsky.app/profile/senra.example',
          source: 'web',
        },
        { platform: 'blog', handle: 'senra.example', url: 'https://senra.example', source: 'web' },
      ],
      following: true,
      total: 2,
      latestAt: null,
      mentionedIn: [],
      mentioned: 0,
    };
    const entries = await postedLately(env, [senra], new Map(), { at: now });
    expect(entries.map((entry) => entry.contentId).sort()).toEqual(['post:c', 'post:e']);
    const writing = entries.find((entry) => entry.contentId === 'post:c')!;
    expect(writing).toMatchObject({
      kind: 'posted',
      item: { platform: 'blog', type: 'article', creator: 'l.example' },
    });
    // People you do not follow have none.
    expect(
      await postedLately(env, [{ ...senra, following: false }], new Map(), { at: now })
    ).toEqual([]);
    // Nor do accounts no longer among their links.
    expect(
      (
        await postedLately(env, [{ ...senra, links: senra.links.slice(0, 1) }], new Map(), {
          at: now,
        })
      )
        .map((entry) => entry.contentId)
        .sort()
    ).toEqual(['post:b', 'post:e']);
    // personPosts lists them for the page too, writing included.
    const served = await personPosts(env, senra, new Map(), { limit: 20 }, now);
    expect(served.posts.map((post) => post.id)).toEqual(['b', 'a', 'c', 'd', 'e', 'f']);
    expect(served.unsupported).toEqual([]);
  });
});

import { afterEach, describe, expect, it, vi } from 'vitest';
import { parseFeed } from '../src/providers/feed';
import { mediumPost } from '../src/providers/medium';
import { extractWeb } from '../src/providers/web';

const POST =
  'https://copyconstruct.medium.com/how-to-grow-as-an-engineer-when-you-no-longer-write-code-aa3cfb5c1d11';
const AVATAR = 'https://cdn-images-1.medium.com/fit/c/150/150/1*avatar.png';
const COVER = 'https://cdn-images-1.medium.com/max/1016/1*cover.png';
const STORY = `<blockquote>Disclaimer: written by hand.</blockquote><p>Sometime in 2026 I stopped manually writing code. This is how I think about personal growth since then.</p><figure><img alt="" src="https://cdn-images-1.medium.com/max/64/1*icon.png" /><img alt="" src="${COVER}" /></figure><p>Second paragraph.</p><img src="https://medium.com/_/stat?event=post.clientViewed&referrerSource=full_rss&postId=aa3cfb5c1d11" width="1" height="1" alt="">`;
const TEASER = `<div class="medium-feed-item"><p class="medium-feed-snippet">A line about the story, which only members can read in full on Medium itself.</p><p class="medium-feed-link"><a href="${POST}">Continue reading on Medium »</a></p></div>`;

const feed = (title: string, link: string, story = STORY) => `<?xml version="1.0" encoding="UTF-8"?>
<rss xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:content="http://purl.org/rss/1.0/modules/content/" version="2.0">
<channel>
  <title><![CDATA[${title}]]></title>
  <link>https://medium.com/@copyconstruct?source=rss-87c8c84f24b1------2</link>
  <image><url>${AVATAR}</url></image>
  <item>
    <title><![CDATA[How to grow as an engineer when you no longer write code]]></title>
    <link>${link}?source=rss-87c8c84f24b1------2</link>
    <guid isPermaLink="false">https://medium.com/p/aa3cfb5c1d11</guid>
    <dc:creator><![CDATA[Cindy Sridharan]]></dc:creator>
    <pubDate>Wed, 30 Dec 2026 01:34:35 GMT</pubDate>
    <content:encoded><![CDATA[${story}]]></content:encoded>
  </item>
</channel>
</rss>`;

function stub(handler: (url: URL) => Response) {
  const requested: string[] = [];
  vi.stubGlobal('fetch', async (input: string | URL) => {
    const url = new URL(String(input));
    if (url.hostname === 'cloudflare-dns.com')
      return new Response(
        JSON.stringify({ Status: 0, Answer: [{ type: 1, data: '162.159.153.4' }] })
      );
    requested.push(url.toString());
    return handler(url);
  });
  return requested;
}
const blocked = () => new Response('Attention Required!', { status: 403 });
const rss = (body: string) =>
  new Response(body, { headers: { 'content-type': 'text/xml; charset=UTF-8' } });
const field = (result: Awaited<ReturnType<typeof extractWeb>>, name: string) =>
  result.contributions.find((value) => value.field === name)?.value;

afterEach(() => vi.unstubAllGlobals());

describe('Medium links', () => {
  it('finds the feed each kind of link belongs to', () => {
    expect(mediumPost(`${POST}?source=rss-1------2`)).toMatchObject({
      postId: 'aa3cfb5c1d11',
      feedUrl: 'https://copyconstruct.medium.com/feed',
      mediumHost: true,
    });
    expect(mediumPost('https://medium.com/@jane/a-story-4f86b1174e64')?.feedUrl).toBe(
      'https://medium.com/feed/@jane'
    );
    expect(
      mediumPost('https://medium.com/the-writers-room/the-spark-file-8d6e7df7ae58')?.feedUrl
    ).toBe('https://medium.com/feed/the-writers-room');
    expect(mediumPost('https://netflixtechblog.com/ads-graph-68e747e53371')).toMatchObject({
      feedUrl: 'https://netflixtechblog.com/feed',
      mediumHost: false,
    });
    for (const other of [
      'https://medium.com/p/aa3cfb5c1d11',
      'https://medium.com/@jane',
      'https://medium.com/tag/ai',
      'https://example.com/blog/a-story-4f86b1174e64',
      'https://example.com/a-story',
    ])
      expect(mediumPost(other)).toBeUndefined();
  });

  it("reads a story from its author's feed without asking for the blocked page", async () => {
    const requested = stub((url) =>
      url.pathname === '/feed' ? rss(feed('Stories by Cindy Sridharan on Medium', POST)) : blocked()
    );
    const result = await extractWeb(POST);
    expect(requested).toEqual(['https://copyconstruct.medium.com/feed']);
    expect(field(result, 'title')).toBe('How to grow as an engineer when you no longer write code');
    expect(field(result, 'creator')).toBe('Cindy Sridharan');
    expect(field(result, 'creatorImageUrl')).toBe(AVATAR);
    expect(field(result, 'description')).toMatch(/^Sometime in 2026 I stopped/);
    expect(field(result, 'publishedAt')).toBe('2026-12-30T01:34:35.000Z');
    expect(field(result, 'thumbnail')).toBe(COVER);
    expect(field(result, 'source')).toEqual({ name: 'Cindy Sridharan', kind: 'publication' });
    const article = field(result, 'article') as { text: string; blocks: unknown[] };
    expect(article.text).toContain('Second paragraph.');
    expect(JSON.stringify(article.blocks)).not.toContain('_/stat');
    expect(result.incomplete).toBeUndefined();
  });

  it('does not pass a members-only teaser off as the article', async () => {
    stub((url) =>
      url.pathname === '/feed'
        ? rss(feed('Stories by Cindy Sridharan on Medium', POST, TEASER))
        : blocked()
    );
    const result = await extractWeb(POST);
    expect(field(result, 'description')).toMatch(/^A line about the story/);
    expect(field(result, 'article')).toBeUndefined();
    expect(result.components).toContainEqual({
      component: 'article',
      status: 'unavailable',
      reasonCode: 'source_access_restricted',
    });
  });

  it("keeps the link's title for a story its feed no longer lists", async () => {
    stub((url) =>
      url.pathname === '/feed' ? rss(feed('Stories by Cindy Sridharan on Medium', POST)) : blocked()
    );
    const result = await extractWeb('https://copyconstruct.medium.com/an-old-story-3f00b11da4a');
    expect(result.contributions.map((value) => [value.field, value.value])).toEqual([
      ['title', 'An old story'],
    ]);
    expect(result.incomplete).toBeUndefined();
  });

  it("keeps the link's title and asks for another try when the feed is rate limited", async () => {
    stub((url) => (url.pathname === '/feed' ? new Response('', { status: 429 }) : blocked()));
    const result = await extractWeb(POST);
    expect(field(result, 'title')).toBe('How to grow as an engineer when you no longer write code');
    expect(result.incomplete).toMatchObject({ code: 'rate_limited', retryable: true });
  });

  it('uses the feed of a publication on its own domain only when its page is refused', async () => {
    const link = 'https://tech.example.com/how-to-grow-aa3cfb5c1d11';
    stub((url) => (url.pathname === '/feed' ? rss(feed('Tech Blog - Medium', link)) : blocked()));
    expect(field(await extractWeb(link), 'source')).toEqual({
      name: 'Tech Blog',
      kind: 'publication',
    });

    const requested = stub(
      () =>
        new Response('<html><head><title>Readable page</title></head></html>', {
          headers: { 'content-type': 'text/html' },
        })
    );
    expect(field(await extractWeb(link), 'title')).toBe('Readable page');
    expect(requested).toEqual([link]);
  });

  it("keeps another site's own error when its feed is not Medium's", async () => {
    stub((url) => (url.pathname === '/feed' ? new Response('', { status: 404 }) : blocked()));
    await expect(extractWeb('https://example.com/a-story-aa3cfb5c1d11')).rejects.toMatchObject({
      code: 'source_access_restricted',
    });
  });
});

describe('Medium feeds', () => {
  const thumbnail = (story: string) =>
    parseFeed(feed('Stories by Cindy Sridharan on Medium', POST, story), 'https://medium.com/feed')
      .entries[0].thumbnail;
  it("uses a story's first full-size image as its cover, never the author's photo", () => {
    expect(thumbnail(STORY)).toBe(COVER);
    expect(thumbnail('<p>No pictures.</p>')).toBeUndefined();
  });
});

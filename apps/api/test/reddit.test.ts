import { afterEach, describe, expect, it, vi } from 'vitest';
import { identify } from '../src/identity';
import { extractWeb } from '../src/providers/web';
import { genericRedditTitle, redditPost, titleFromSlug } from '../src/providers/reddit';

const POST =
  'https://www.reddit.com/r/MadeMeSmile/comments/1yndz62/tennis_player_mirra_andreeva_gets_her_serve/?share_id=hGZiLt0VH9CooFhdSSgSI';

const dns = () =>
  new Response(JSON.stringify({ Status: 0, Answer: [{ type: 1, data: '151.101.1.140' }] }), {
    headers: { 'content-type': 'application/dns-json' },
  });

/** Routes stubbed fetches: DNS always answers, Reddit pages and oEmbed by the given handlers. */
function stubReddit(page: () => Response, oembed: () => Response) {
  const requested: string[] = [];
  vi.stubGlobal('fetch', async (input: string | URL) => {
    const url = new URL(String(input));
    if (url.hostname === 'cloudflare-dns.com') return dns();
    requested.push(url.toString());
    return url.pathname === '/oembed' ? oembed() : page();
  });
  return requested;
}
const field = (result: Awaited<ReturnType<typeof extractWeb>>, name: string) =>
  result.contributions.find((value) => value.field === name)?.value;

afterEach(() => vi.unstubAllGlobals());

describe('Reddit links', () => {
  it('reads community, post id and slug from the usual link shapes', () => {
    expect(redditPost(POST)).toEqual({
      subreddit: 'MadeMeSmile',
      postId: '1yndz62',
      slug: 'tennis_player_mirra_andreeva_gets_her_serve',
      shareLink: false,
    });
    expect(redditPost('https://old.reddit.com/r/swift/comments/abc123/')).toMatchObject({
      subreddit: 'swift',
      postId: 'abc123',
    });
    expect(redditPost('https://redd.it/abc123')).toMatchObject({ postId: 'abc123' });
    expect(redditPost('https://www.reddit.com/r/swift/s/AbCdEf')).toMatchObject({
      subreddit: 'swift',
      shareLink: true,
    });
    expect(redditPost('https://www.reddit.com/r/swift/')).toBeUndefined();
    expect(redditPost('https://notreddit.com/r/swift/comments/abc/')).toBeUndefined();
  });

  it('turns a slug into a readable title and recognises the generic shell titles', () => {
    expect(titleFromSlug('tennis_player_mirra_andreeva_gets_her_serve')).toBe(
      'Tennis player mirra andreeva gets her serve'
    );
    expect(titleFromSlug(undefined)).toBeUndefined();
    expect(genericRedditTitle('Reddit')).toBe(true);
    expect(genericRedditTitle('Reddit - Dive into anything')).toBe(true);
    expect(genericRedditTitle('Tennis player gets her serve')).toBe(false);
  });

  it('drops per-share tracking so one post is one save', () => {
    expect(identify(POST).url).toBe(
      'https://www.reddit.com/r/MadeMeSmile/comments/1yndz62/tennis_player_mirra_andreeva_gets_her_serve/'
    );
  });

  it('uses oEmbed when Reddit serves its empty shell page', async () => {
    const requested = stubReddit(
      () =>
        new Response('<html><head><title>Reddit</title></head><body></body></html>', {
          headers: { 'content-type': 'text/html' },
        }),
      () =>
        Response.json({
          title: 'Tennis player Mirra Andreeva gets her serve back',
          author_name: 'someone',
        })
    );
    const result = await extractWeb(POST);
    expect(field(result, 'title')).toBe('Tennis player Mirra Andreeva gets her serve back');
    expect(field(result, 'creator')).toBe('r/MadeMeSmile');
    const titles = result.contributions.filter((value) => value.field === 'title');
    expect(titles).toHaveLength(1);
    // Same slot as the page's own title, so it replaces an earlier generic one.
    expect(titles[0].provenance).toMatchObject({ method: 'web-extraction', sourceUrl: POST });
    expect(result.components).toContainEqual({ component: 'metadata', status: 'available' });
    expect(requested.find((url) => url.includes('/oembed'))).toContain(
      encodeURIComponent('/r/MadeMeSmile/comments/1yndz62/')
    );
    expect(requested.find((url) => url.includes('/oembed'))).not.toContain('share_id');
  });

  it('falls back to the link itself when Reddit refuses both requests', async () => {
    stubReddit(
      () => new Response('blocked', { status: 403 }),
      () => new Response('blocked', { status: 403 })
    );
    const result = await extractWeb(POST);
    expect(field(result, 'title')).toBe('Tennis player mirra andreeva gets her serve');
    expect(field(result, 'creator')).toBe('r/MadeMeSmile');
    expect(field(result, 'creatorImageUrl')).toMatch(/^https:\/\/www\.redditstatic\.com\//);
    expect(result.components).toContainEqual({ component: 'metadata', status: 'available' });
  });

  it('keeps a real page title and image when Reddit does serve them', async () => {
    stubReddit(
      () =>
        new Response(
          '<html><head><meta property="og:title" content="Real post title"><meta property="og:image" content="https://preview.redd.it/x.jpg"></head><body></body></html>',
          { headers: { 'content-type': 'text/html' } }
        ),
      () => new Response('nope', { status: 404 })
    );
    const result = await extractWeb(POST);
    expect(field(result, 'title')).toBe('Real post title');
    expect(field(result, 'thumbnail')).toBe('https://preview.redd.it/x.jpg');
  });
});

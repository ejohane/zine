import { afterEach, describe, expect, it, vi } from 'vitest';
import { identify } from '../src/identity';
import { extractWeb } from '../src/providers/web';
import { substackPost } from '../src/providers/substack';
import { substackPostAlias } from '../src/reconciliation';

const SHARE =
  'https://open.substack.com/pub/generativeprogrammer/p/the-code-mode-pattern-explained?r=1abvk&shareImageVariant=template_none';
const POST = 'https://generativeprogrammer.substack.com/p/the-code-mode-pattern-explained';

const dns = () =>
  new Response(JSON.stringify({ Status: 0, Answer: [{ type: 1, data: '151.101.1.140' }] }), {
    headers: { 'content-type': 'application/dns-json' },
  });

function feed(link: string, home: string) {
  return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:content="http://purl.org/rss/1.0/modules/content/">
<channel>
  <title>The Generative Programmer</title>
  <link>${home}</link>
  <description>Patterns for building with AI</description>
  <image><url>https://substackcdn.com/image/fetch/logo.png</url></image>
  <item>
    <title>Another post</title>
    <link>${home}p/another-post</link>
  </item>
  <item>
    <title><![CDATA[The Code Mode Pattern Explained]]></title>
    <description><![CDATA[Why agents write code instead of calling tools]]></description>
    <link>${link}</link>
    <dc:creator><![CDATA[Bilgin Ibryam]]></dc:creator>
    <pubDate>Thu, 18 Dec 2026 14:03:00 GMT</pubDate>
    <enclosure url="https://substack-post-media.s3.amazonaws.com/public/images/cover.png" length="0" type="image/png"/>
    <content:encoded><![CDATA[<p>Code mode lets a model write a short program against an API rather than call one tool per step. This post explains the pattern and when it helps.</p><p>Second paragraph.</p>]]></content:encoded>
  </item>
</channel>
</rss>`;
}

/** DNS always answers; everything else by URL. */
function stub(handler: (url: URL) => Response) {
  const requested: string[] = [];
  vi.stubGlobal('fetch', async (input: string | URL) => {
    const url = new URL(String(input));
    if (url.hostname === 'cloudflare-dns.com') return dns();
    requested.push(url.toString());
    return handler(url);
  });
  return requested;
}
const rateLimited = () => new Response('Too Many Requests', { status: 429 });
const rss = (body: string) =>
  new Response(body, { headers: { 'content-type': 'application/rss+xml' } });
const field = (result: Awaited<ReturnType<typeof extractWeb>>, name: string) =>
  result.contributions.find((value) => value.field === name)?.value;

afterEach(() => vi.unstubAllGlobals());

describe('Substack links', () => {
  it('reads the publication and slug from share links and post links', () => {
    expect(substackPost(SHARE)).toMatchObject({
      publication: 'generativeprogrammer',
      slug: 'the-code-mode-pattern-explained',
      origin: 'https://generativeprogrammer.substack.com',
      shareLink: true,
    });
    expect(substackPost(POST)).toMatchObject({ substackHost: true, shareLink: false });
    expect(substackPost('https://newsletter.example.com/p/a-post')).toMatchObject({
      substackHost: false,
      origin: 'https://newsletter.example.com',
    });
    expect(substackPost('https://open.substack.com/pub/x')).toBeUndefined();
    expect(substackPost('https://www.substack.com/p/x')).toBeUndefined();
    expect(substackPost('https://example.com/blog/a-post')).toBeUndefined();
  });

  it('saves a share link as the post itself, without share tracking', () => {
    expect(identify(SHARE)).toMatchObject({ url: POST, platform: 'substack', key: `url:${POST}` });
    expect(identify(`${POST}?r=abc&utm_medium=ios&triedRedirect=true`).url).toBe(POST);
    // `r` is only Substack's referral code on Substack's own hosts.
    expect(identify('https://example.com/search?r=abc').url).toBe(
      'https://example.com/search?r=abc'
    );
  });

  it('moves a share link to the address the publication feed gives the post', async () => {
    const requested = stub((url) =>
      url.pathname === '/feed'
        ? rss(
            feed(
              'https://generativeprogrammer.com/p/the-code-mode-pattern-explained',
              'https://generativeprogrammer.com/'
            )
          )
        : rateLimited()
    );
    const result = await extractWeb(SHARE);
    expect(result.verifiedIdentity).toEqual({
      url: 'https://generativeprogrammer.com/p/the-code-mode-pattern-explained',
      method: 'platform-identifier',
    });
    expect(requested.some((url) => url.includes('open.substack.com'))).toBe(false);
  });

  it('moves a share link to the Substack address when the feed does not answer', async () => {
    stub(rateLimited);
    const result = await extractWeb(SHARE);
    expect(result.verifiedIdentity?.url).toBe(POST);
  });

  it('fills in a rate-limited post from the publication feed', async () => {
    stub((url) =>
      url.pathname === '/feed'
        ? rss(feed(POST, 'https://generativeprogrammer.substack.com/'))
        : rateLimited()
    );
    const result = await extractWeb(POST);
    expect(result.verifiedIdentity).toBeUndefined();
    expect(field(result, 'title')).toBe('The Code Mode Pattern Explained');
    expect(field(result, 'description')).toBe('Why agents write code instead of calling tools');
    expect(field(result, 'creator')).toBe('Bilgin Ibryam');
    expect(field(result, 'publishedAt')).toBe('2026-12-18T14:03:00.000Z');
    expect(field(result, 'thumbnail')).toBe(
      'https://substack-post-media.s3.amazonaws.com/public/images/cover.png'
    );
    expect(field(result, 'source')).toEqual({
      name: 'The Generative Programmer',
      url: 'https://generativeprogrammer.substack.com/',
      kind: 'publication',
    });
    expect((field(result, 'article') as { text: string }).text).toContain('Code mode lets a model');
    expect(
      result.contributions.every((value) => value.provenance.method === 'web-extraction')
    ).toBe(true);
    expect(result.components).toContainEqual({ component: 'metadata', status: 'available' });
    expect(result.components).toContainEqual({ component: 'article', status: 'available' });
    expect(result.feedUrls).toContain('https://generativeprogrammer.substack.com/feed');
  });

  it('moves a Substack-hosted post to its custom domain from the feed', async () => {
    stub((url) =>
      url.pathname === '/feed'
        ? rss(
            feed(
              'https://generativeprogrammer.com/p/the-code-mode-pattern-explained',
              'https://generativeprogrammer.com/'
            )
          )
        : rateLimited()
    );
    expect((await extractWeb(POST)).verifiedIdentity?.url).toBe(
      'https://generativeprogrammer.com/p/the-code-mode-pattern-explained'
    );
  });

  it('falls back to the link itself when neither page nor feed answers', async () => {
    stub(rateLimited);
    const result = await extractWeb(POST);
    expect(field(result, 'title')).toBe('The code mode pattern explained');
    expect(field(result, 'source')).toMatchObject({ name: 'generativeprogrammer' });
  });

  it('keeps a readable page as it is', async () => {
    const requested = stub(
      () =>
        new Response(
          '<html><head><meta property="og:title" content="The Code Mode Pattern Explained"></head><body></body></html>',
          { headers: { 'content-type': 'text/html' } }
        )
    );
    const result = await extractWeb(POST);
    expect(field(result, 'title')).toBe('The Code Mode Pattern Explained');
    expect(requested.some((url) => url.endsWith('/feed'))).toBe(false);
  });

  it('keeps a custom-domain error when its feed does not have the post', async () => {
    stub((url) =>
      url.pathname === '/feed' ? new Response('nope', { status: 404 }) : rateLimited()
    );
    await expect(extractWeb('https://newsletter.example.com/p/a-post')).rejects.toMatchObject({
      code: 'rate_limited',
    });
  });
});

describe('Substack identity moves', () => {
  it('accepts only the same post slug from a Substack address', () => {
    expect(
      substackPostAlias(SHARE, 'https://generativeprogrammer.com/p/the-code-mode-pattern-explained')
    ).toBe(true);
    expect(
      substackPostAlias(POST, 'https://generativeprogrammer.com/p/the-code-mode-pattern-explained')
    ).toBe(true);
    expect(substackPostAlias(SHARE, POST)).toBe(true);
    expect(substackPostAlias(POST, 'https://generativeprogrammer.com/p/another-post')).toBe(false);
    expect(substackPostAlias(POST, 'https://generativeprogrammer.com/')).toBe(false);
    expect(
      substackPostAlias(POST, 'https://evil.example/p/the-code-mode-pattern-explained?x=1')
    ).toBe(false);
    expect(
      substackPostAlias('https://blog.example/p/a-post', 'https://other.example/p/a-post')
    ).toBe(false);
  });
});

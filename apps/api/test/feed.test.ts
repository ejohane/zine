import { afterEach, describe, expect, it, vi } from 'vitest';
import { completeEntries, parseFeed, newestFirst } from '../src/providers/feed';
import { identify } from '../src/identity';
import { fetchPublic } from '../src/remote';

afterEach(() => vi.unstubAllGlobals());

describe('feed and source identity contracts', () => {
  it('retains RSS podcast enclosures, transcript references and rich text', () => {
    const feed = parseFeed(
      `<?xml version="1.0"?><rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>Example</title><link>https://example.com/</link><itunes:image href="https://example.com/show.jpg"/><item><itunes:image href="https://example.com/episode.jpg"/><guid isPermaLink="false">episode-1</guid><title>Episode &amp; discussion</title><link>https://example.com/episode</link><description><![CDATA[<p>Actual <b>discussion</b></p><script>bad()</script>]]></description><pubDate>Fri, 06 Nov 2026 10:00:00 GMT</pubDate><enclosure url="https://example.com/episode.mp3" type="audio/mpeg"/><itunes:duration>1:02:03</itunes:duration><podcast:transcript url="https://example.com/transcript.vtt" type="text/vtt" language="en"/></item></channel></rss>`,
      'https://example.com/feed'
    );
    expect(feed.entries).toHaveLength(1);
    expect(feed.entries[0]).toMatchObject({
      id: 'episode-1',
      title: 'Episode & discussion',
      kind: 'podcast_episode',
      creatorImageUrl: 'https://example.com/show.jpg',
      thumbnail: 'https://example.com/episode.jpg',
      durationSeconds: 3723,
      text: 'Actual discussion',
      publishedAt: '2026-11-06T10:00:00.000Z',
    });
    expect(feed.entries[0].transcripts[0].language).toBe('en');
  });
  it('handles Atom singleton entries and alternate/enclosure links', () => {
    const feed = parseFeed(
      `<feed xmlns="http://www.w3.org/2005/Atom"><title>Notes</title><link rel="alternate" href="https://example.com/"/><entry><id>urn:uuid:episode</id><title>A note</title><link rel="alternate" href="/note"/><updated>2026-11-07T01:00:00Z</updated><author><name>Author</name></author><content type="html">&lt;p&gt;The text&lt;/p&gt;</content></entry></feed>`,
      'https://example.com/feed'
    );
    expect(feed.entries[0]).toMatchObject({
      url: 'https://example.com/note',
      text: 'The text',
      creator: 'Author',
    });
  });
  it("names a blog's posts after the blog when they are signed with its author's login", () => {
    const creators = (title: string, ...logins: string[]) =>
      parseFeed(
        `<?xml version="1.0"?><rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel><title>${title}</title><link>https://blog.example/</link>${logins
          .map(
            (login, index) =>
              `<item><title>Post</title><link>https://blog.example/${index}</link><dc:creator>${login}</dc:creator></item>`
          )
          .join('')}</channel></rss>`,
        'https://blog.example/feed'
      ).entries.map((entry) => entry.creator);
    expect(creators('Rands in Repose', 'rands', 'Rands', 'Guest Writer', 'guest')).toEqual([
      'Rands in Repose',
      'Rands',
      'Guest Writer',
      'guest',
    ]);
    // Part of a word, such as a domain, is not the blog's name.
    expect(creators('seangoedecke.com RSS feed', 'sean')).toEqual(['sean']);
  });

  it('never treats a blank image or link as the feed URL', () => {
    // YouTube channel feeds publish no icon or logo; `new URL('', base)` is the base itself.
    const youtube = parseFeed(
      `<feed xmlns="http://www.w3.org/2005/Atom" xmlns:yt="http://www.youtube.com/xml/schemas/2015"><title>Channel</title><yt:channelId>UCabcdefghijklmnopqrstuv</yt:channelId><entry><id>yt:video:abc</id><yt:videoId>abcdefghijk</yt:videoId><yt:channelId>UCabcdefghijklmnopqrstuv</yt:channelId><title>Video</title><link rel="alternate" href="https://www.youtube.com/watch?v=abcdefghijk"/><author><name>Channel</name></author><published>2026-11-07T01:00:00Z</published></entry></feed>`,
      'https://www.youtube.com/feeds/videos.xml?channel_id=UCabcdefghijklmnopqrstuv'
    );
    expect(youtube.entries[0].creatorImageUrl).toBeUndefined();
    expect(youtube.entries[0].source).toEqual({
      id: 'UCabcdefghijklmnopqrstuv',
      name: 'Channel',
      url: 'https://www.youtube.com/channel/UCabcdefghijklmnopqrstuv',
      kind: 'channel',
    });
    const rss = parseFeed(
      `<rss version="2.0"><channel><title>Blog</title><link></link><item><title>Post</title><link>https://example.com/post</link></item><item><title>No link</title><link></link></item></channel></rss>`,
      'https://example.com/rss.xml'
    );
    expect(rss.entries).toHaveLength(1);
    expect(rss.entries[0].creatorImageUrl).toBeUndefined();
    expect(rss.entries[0].thumbnail).toBeUndefined();
    expect(rss.homeUrl).toBeUndefined();
    const json = parseFeed(
      JSON.stringify({
        version: 'https://jsonfeed.org/version/1.1',
        title: 'Notes',
        items: [{ id: 'one', url: 'https://example.com/one', content_text: 'Hi' }],
      }),
      'https://example.com/feed.json'
    );
    expect(json.entries[0].creatorImageUrl).toBeUndefined();
    expect(json.entries[0].thumbnail).toBeUndefined();
  });
  it('handles JSON Feed enclosures and pagination', () => {
    const feed = parseFeed(
      JSON.stringify({
        version: 'https://jsonfeed.org/version/1.1',
        title: 'Podcast',
        next_url: 'https://example.com/feed?page=2',
        items: [
          {
            id: 'one',
            url: 'https://example.com/one',
            content_text: 'Episode',
            attachments: [
              {
                url: 'https://example.com/audio.mp3',
                mime_type: 'audio/mpeg',
                duration_in_seconds: 123,
              },
            ],
          },
        ],
      }),
      'https://example.com/feed'
    );
    expect(feed.entries[0].kind).toBe('podcast_episode');
    expect(feed.nextUrl).toContain('page=2');
    expect(feed.entries[0].durationSeconds).toBe(123);
  });
  it('sorts dated entries rather than assuming publisher feed order', () => {
    const feed = parseFeed(
      `<rss><channel><title>Feed</title><item><link>https://example.com/old</link><pubDate>2026-11-01</pubDate></item><item><link>https://example.com/new</link><pubDate>2026-11-07</pubDate></item></channel></rss>`,
      'https://example.com/feed'
    );
    expect(newestFirst(feed.entries)[0].url).toBe('https://example.com/new');
  });
  it('rejects entities and excludes unsafe enclosure targets', () => {
    expect(() =>
      parseFeed('<!DOCTYPE html><html><body>Publication</body></html>', 'https://example.com/')
    ).toThrow('unsupported_feed');
    expect(() =>
      parseFeed(
        '<!DOCTYPE rss [<!ENTITY secret SYSTEM "file:///etc/passwd">]><rss/>',
        'https://example.com/feed'
      )
    ).toThrow();
    const feed = parseFeed(
      '<rss><channel><item><link>https://example.com/a</link><enclosure url="http://127.0.0.1/secret" type="audio/mpeg"/></item></channel></rss>',
      'https://example.com/feed'
    );
    expect(feed.entries[0].enclosures).toEqual([]);
  });
  it('keeps platform editions separate and normalizes platform URL aliases', () => {
    expect(identify('https://twitter.com/person/status/123?s=20').key).toBe(
      identify('https://x.com/i/status/123').key
    );
    expect(identify('https://x.com/i/broadcasts/1yxBePQkRmaJN').kind).toBe('video');
    expect(
      identify('https://open.spotify.com/intl-en/episode/1234567890123456789012?si=abc').url
    ).toBe('https://open.spotify.com/episode/1234567890123456789012');
    expect(identify('https://example.com/a?utm_source=x&chapter=2').url).toBe(
      'https://example.com/a?chapter=2'
    );
    expect(identify('https://example.com/a?chapter=2').key).not.toBe(
      identify('https://example.com/a?chapter=3').key
    );
  });
  it('retains Media RSS descriptions, artwork, duration and source media in Atom entries', () => {
    const feed = parseFeed(
      '<feed xmlns="http://www.w3.org/2005/Atom" xmlns:media="http://search.yahoo.com/mrss/" xmlns:yt="http://www.youtube.com/xml/schemas/2015"><title>Video feed</title><entry><id>yt:video:abcdef12345</id><yt:videoId>abcdef12345</yt:videoId><title>Video title</title><link href="https://www.youtube.com/watch?v=abcdef12345"/><media:group><media:description>Published description with useful context</media:description><media:thumbnail url="https://img.example/thumb.jpg" width="640" height="360"/><media:content url="https://media.example/video.mp4" type="video/mp4" duration="123"/></media:group></entry></feed>',
      'https://example.com/feed'
    );
    expect(feed.entries[0]).toMatchObject({
      kind: 'video',
      description: 'Published description with useful context',
      thumbnail: 'https://img.example/thumb.jpg',
      durationSeconds: 123,
      enclosures: [{ url: 'https://media.example/video.mp4', type: 'video/mp4' }],
    });
  });
  it('keeps the complete entries of a feed cut off at the download limit', () => {
    const item = (n: number) =>
      `<item><guid>e${n}</guid><title>Episode ${n}</title><link>https://example.com/${n}</link></item>`;
    const whole = `<?xml version="1.0"?><rss version="2.0"><channel><title>Long show</title><link>https://example.com/</link>${item(3)}${item(2)}${item(1)}</channel></rss>`;
    const cut = whole.slice(0, whole.indexOf('<title>Episode 1'));
    const kept = parseFeed(completeEntries(cut), 'https://example.com/feed').entries;
    expect(kept.map((entry) => entry.title).sort()).toEqual(['Episode 2', 'Episode 3']);
    const atom = `<feed xmlns="http://www.w3.org/2005/Atom"><title>Notes</title><link rel="alternate" href="https://example.com/"/><entry><id>urn:uuid:two</id><title>Two</title><link rel="alternate" href="/two"/></entry><entry><id>urn:uuid:one</id><title>On`;
    const keptAtom = parseFeed(completeEntries(atom), 'https://example.com/feed').entries;
    expect(keptAtom.map((entry) => entry.title)).toEqual(['Two']);
    const json = '{"version":"https://jsonfeed.org/version/1.1","items":[';
    expect(() => completeEntries(json)).toThrow('source_too_large');
  });
  it('reads a body over the limit up to the limit only when asked to', async () => {
    const url = 'https://example.com/feed';
    const body = 'x'.repeat(3000);
    const dns = JSON.stringify({ Status: 0, Answer: [{ type: 1, data: '151.101.1.140' }] });
    vi.stubGlobal('fetch', async (input: string | URL) => {
      const lookup = new URL(String(input)).hostname === 'cloudflare-dns.com';
      return new Response(lookup ? dns : body);
    });
    const refused = fetchPublic(url, { maxBytes: 1000 });
    await expect(refused).rejects.toMatchObject({ code: 'source_too_large' });
    const cut = await fetchPublic(url, { maxBytes: 1000, truncate: true });
    expect(cut.truncated).toBe(true);
    expect(cut.text.length).toBeLessThanOrEqual(1000);
    const whole = await fetchPublic(url, { maxBytes: 5000, truncate: true });
    expect(whole).toMatchObject({ truncated: false, text: body });
  });
});

import { describe, expect, it } from 'vitest';
import {
  FOLLOW_LIMIT,
  followsOf,
  opmlBatch,
  opmlFeeds,
  sourceCovers,
  summarize,
} from '../src/follow';
import { identify } from '../src/identity';
import { requiredScope } from '../src/permissions';

describe('following many sources', () => {
  it('reads the feeds in an Overcast OPML export once each, http(s) only', () => {
    const opml = `<?xml version="1.0" encoding="utf-8"?>
<opml version="1.0"><head><title>Overcast Podcast Subscriptions</title></head><body>
<outline text="feeds">
  <outline type="rss" text="Dithering" title="Dithering" xmlUrl="https://dithering.passport.online/feed/podcast/abc?x=1&amp;y=2" htmlUrl="https://dithering.fm"/>
  <outline type='rss' text='Acquired' xmlUrl='https://feeds.transistor.fm/acquired'>
    <outline type="podcast-episode" overcastUrl="https://overcast.fm/+AAAA" />
  </outline>
  <outline type="rss" text="Again" xmlUrl="https://feeds.transistor.fm/acquired"/>
  <outline type="rss" text="Bad" xmlUrl="javascript:alert(1)"/>
  <outline type="rss" text="Not a URL" xmlUrl="nope"/>
</outline></body></opml>`;
    expect(opmlFeeds(opml)).toEqual([
      'https://dithering.passport.online/feed/podcast/abc?x=1&y=2',
      'https://feeds.transistor.fm/acquired',
    ]);
    expect(opmlFeeds('<html><body>nothing</body></html>')).toEqual([]);
  });

  it('splits a big reader export into batches the app walks with next', () => {
    const feeds = Array.from({ length: 320 }, (_, i) => `https://blog${i}.example/feed`);
    const first = opmlBatch(feeds);
    expect(first.batch).toHaveLength(FOLLOW_LIMIT);
    expect(first.next).toBe(FOLLOW_LIMIT);
    const second = opmlBatch(feeds, first.next!);
    expect(second.batch[0]).toBe('https://blog150.example/feed');
    const last = opmlBatch(feeds, second.next!);
    expect(last.batch).toHaveLength(20);
    expect(last.next).toBeNull();
    expect(opmlBatch(feeds.slice(0, 3))).toEqual({ batch: feeds.slice(0, 3), next: null });
    expect(opmlBatch(feeds, 999)).toEqual({ batch: [], next: null });
  });

  it('knows a followed site by its address, whatever name its feed uses', () => {
    const blog = { url: 'https://randsinrepose.com/', platform: 'web' };
    expect(sourceCovers(blog, 'https://www.randsinrepose.com/archives/things/', 'web')).toBe(true);
    expect(sourceCovers(blog, 'https://randsinrepose.com.evil.example/', 'web')).toBe(false);
    // A section followed on its own is not the whole site, nor a longer name beside it.
    const section = { url: 'https://site.example/blog', platform: 'rss' };
    expect(sourceCovers(section, 'https://site.example/blog/one', 'web')).toBe(true);
    expect(sourceCovers(section, 'https://site.example/blogroll', 'web')).toBe(false);
    expect(sourceCovers(section, 'https://site.example/', 'web')).toBe(false);
    // A feed with no home page is known by the feed's own address.
    const feed = { url: 'https://bare.example/feed.xml', platform: 'rss' };
    expect(sourceCovers(feed, 'https://bare.example/post', 'web')).toBe(true);
    // A home page on another host: the feed's address says which blog it is.
    const moved = {
      url: 'https://company.example/',
      platform: 'rss',
      feedUrl: 'https://blog.company.example/feed/',
    };
    expect(sourceCovers(moved, 'https://blog.company.example/post', 'web')).toBe(true);
    // Off the open web only the same channel counts.
    const channel = { url: 'https://www.youtube.com/channel/UC1', platform: 'youtube' };
    expect(sourceCovers(channel, 'https://www.youtube.com/channel/UC1', 'youtube')).toBe(true);
    expect(sourceCovers(channel, 'https://www.youtube.com/channel/UC1/x', 'youtube')).toBe(false);
  });

  it('does not count a guest post on a followed site as following its writer', () => {
    const follows = [{ url: 'https://magazine.example/', platform: 'web' }];
    const posts = ['https://writer.example/one', 'https://magazine.example/guest'];
    const writer = { url: 'https://writer.example/', platform: 'web', posts };
    expect(followsOf(follows, writer)).toEqual([]);
    expect(followsOf(follows, { url: null, platform: 'web', posts: [posts[1]] })).toEqual(follows);
    expect(followsOf(follows, { url: null, platform: null, posts: [] })).toEqual([]);
  });

  it('counts outcomes', () => {
    expect(
      summarize([
        { url: 'a', status: 'followed' },
        { url: 'b', status: 'already' },
        { url: 'c', status: 'failed', code: 'no_delivery_route' },
        { url: 'd', status: 'followed' },
      ])
    ).toMatchObject({ followed: 2, already: 1, failed: 1 });
  });

  it('needs subscription and library scopes', () => {
    expect(requiredScope('POST', '/v1/sources/follow')).toBe('subscriptions:write');
    expect(requiredScope('POST', '/v1/sources/opml')).toBe('subscriptions:write');
    expect(requiredScope('GET', '/v1/youtube/subscriptions')).toBe('library:read');
    expect(requiredScope('GET', '/v1/zines-received')).toBe('library:read');
    expect(requiredScope('GET', '/v1/following')).toBe('subscriptions:read');
    expect(requiredScope('GET', '/v1/following/site')).toBe('subscriptions:read');
    expect(requiredScope('POST', '/v1/zine-links/abc/follow')).toBe('library:write');
  });

  it('saves an Overcast share link as one podcast episode, without the timestamp', () => {
    expect(identify('https://overcast.fm/+AbCd12_x/12:34')).toEqual({
      key: 'overcast:episode:AbCd12_x',
      url: 'https://overcast.fm/+AbCd12_x',
      platform: 'overcast',
      kind: 'podcast_episode',
      externalId: 'AbCd12_x',
    });
    expect(identify('https://overcast.fm/itunes1234').platform).toBe('web');
  });

  it('saves a Castro share link as one podcast episode', () => {
    expect(identify('https://castro.fm/episode/of4VGY?ref=share')).toEqual({
      key: 'castro:episode:of4VGY',
      url: 'https://castro.fm/episode/of4VGY',
      platform: 'castro',
      kind: 'podcast_episode',
      externalId: 'of4VGY',
    });
    expect(identify('https://castro.fm/podcast/a3ed0063-5231').platform).toBe('web');
  });
});

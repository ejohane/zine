import { describe, expect, it } from 'vitest';
import { blogOwner, extractWebDocument, feedLinks } from '../src/providers/web';
const page = (html: string, mime = 'text/html') => ({
  url: 'https://publisher.example/article',
  headers: new Headers({ 'content-type': mime }),
  text: html,
});
describe('web material access and extraction', () => {
  it('preserves publisher metadata, article text and original links while declaring a paywall preview', () => {
    const text =
      'This is a visible introductory paragraph about databases and reliable systems. '.repeat(12);
    const result = extractWebDocument(
      page(
        `<html lang="en"><head><title>Publisher title</title><meta property="og:title" content="Article title"><link rel="alternate" type="application/rss+xml" href="/feed"><script type="application/ld+json">{"@type":"NewsArticle","isAccessibleForFree":false,"author":{"name":"Writer"},"datePublished":"2025-01-01"}</script></head><body><main><article><h1>Article title</h1><p>${text}</p><p><a href="/background">Background</a></p></article></main></body></html>`
      )
    );
    expect(result.contributions.find((value) => value.field === 'title')?.value).toBe(
      'Article title'
    );
    expect(result.contributions.find((value) => value.field === 'creator')?.value).toBe('Writer');
    expect(result.contributions.find((value) => value.field === 'article')?.value).toMatchObject({
      coverage: 'partial',
    });
    expect(result.contributions.find((value) => value.field === 'links')?.value).toContainEqual({
      url: 'https://publisher.example/background',
      text: 'Background',
    });
    expect(result.feedUrls).toEqual(['https://publisher.example/feed']);
    expect(result.components).toContainEqual({
      component: 'article',
      status: 'available',
      reasonCode: 'source_preview_only',
    });
  });
  it('finds a feed a blog only links as "RSS", after its declared feeds', () => {
    const text = 'A long enough paragraph about engineering strategy and writing. '.repeat(12);
    const result = extractWebDocument(
      page(
        `<html><head><title>2026 in review</title></head><body><nav><a href="/">Home</a><a href="/feeds.xml">RSS</a><a href="https://elsewhere.example/feed">Their feed</a></nav><article><h1>2026 in review</h1><p>${text}</p></article></body></html>`
      )
    );
    expect(result.feedUrls).toEqual(['https://publisher.example/feeds.xml']);
  });
  it('reads feed-shaped links on the same site only', () => {
    expect(
      feedLinks(
        [
          { url: 'https://www.blog.example/index.xml', text: 'Subscribe' },
          { url: 'https://blog.example/posts/feed-me-seymour', text: 'Feed me' },
          { url: 'https://blog.example/syndicate', text: 'RSS' },
          { url: 'https://other.example/rss.xml', text: 'RSS' },
          { url: 'https://blog.example/atom.xml', text: 'Atom' },
        ],
        'https://blog.example/2026/post'
      )
    ).toEqual([
      'https://www.blog.example/index.xml',
      'https://blog.example/syndicate',
      'https://blog.example/atom.xml',
    ]);
  });
  it('does not interpret a challenge or unsupported binary format as an article', () => {
    expect(() =>
      extractWebDocument(
        page(
          '<html><head><title>Just a moment</title></head><body><form id="challenge-form">Checking your browser</form></body></html>'
        )
      )
    ).toThrow();
    const binary = extractWebDocument(page('%PDF-1.7 binary content', 'application/pdf'));
    expect(binary.contributions).toEqual([]);
    expect(
      binary.components.every((value) => value.reasonCode === 'unsupported_content_type')
    ).toBe(true);
  });
  it("reads a Castro episode's own title, show, date and length instead of its social title", () => {
    const result = extractWebDocument({
      url: 'https://castro.fm/episode/of4VGY',
      headers: new Headers({ 'content-type': 'text/html; charset=utf-8' }),
      text: `<html><head><meta property="og:type" content="website"><meta property="og:title" content="Business Success Japan: Catching Up as a Late Bloomer (46m)"></head><body id="episode">
<div class="podcast-data episode-data">
  <div class="episode-overtitle">
    <a class="episode-podcast-link" href="https://castro.fm/share/podcast/d8897d8f">
      Business Success Japan
    </a>
    <span class="dot">•</span><span>Season 5</span>
  </div>
  <div class="title episode-title">Catching Up as a Late Bloomer</div>
  <div class="episode-submeta">
    <span>December 12, 2021</span>
    <span class="dot">•</span>
    <span>1 hour 6 minutes</span>
  </div>
</div>
<audio><source src="https://traffic.megaphone.fm/APO5693880350.mp3" type="audio/mp3"></audio>
</body></html>`,
    });
    const first = (field: string) => result.contributions.find((c) => c.field === field)?.value;
    expect(first('title')).toBe('Catching Up as a Late Bloomer');
    expect(first('creator')).toBe('Business Success Japan');
    expect(first('publishedAt')).toBe('2021-12-12T00:00:00.000Z');
    expect(first('durationSeconds')).toBe(3960);
  });
  it("names a personal blog's author from the blog's name, with their X account", () => {
    const text = 'A long enough paragraph about software and how it is written. '.repeat(12);
    const blog = (head: string, header = "Boris Cherny's Blog") =>
      extractWebDocument(
        page(
          `<html><head><title>The software singularity</title>${head}<script type="application/ld+json">{"@type":"BlogPosting","headline":"The software singularity"}</script></head><body><header><a href="/">${header}</a><a href="/about">About</a></header><article><h2>The software singularity</h2><p>${text}</p></article></body></html>`
        )
      );
    const value = (result: ReturnType<typeof blog>, field: string) =>
      result.contributions.find((c) => c.field === field)?.value;
    const x = { url: 'https://x.com/bcherny', text: '@bcherny' };

    const own = blog('<meta name="twitter:site" content="@bcherny">');
    expect(value(own, 'creator')).toBe('Boris Cherny');
    expect(value(own, 'links')).toContainEqual(x);

    // A stated author wins, and a publication's account is not the author's.
    const stated = blog(
      '<meta name="author" content="Ada Lovelace"><meta name="twitter:site" content="@bcherny">'
    );
    expect(value(stated, 'creator')).toBe('Ada Lovelace');
    expect(value(stated, 'links')).not.toContainEqual(x);

    expect(value(blog('', 'Hacker News'), 'creator')).toBeUndefined();
  });
  it('takes only a possessive full name for a blog owner', () => {
    expect(blogOwner([undefined, 'Home', 'Martin Fowler’s website'])).toBe('Martin Fowler');
    expect(blogOwner(["Evan Jones' Blog"])).toBe('Evan Jones');
    expect(blogOwner(["Jean-Luc O'Brien's personal site"])).toBe("Jean-Luc O'Brien");
    for (const name of [
      "Lenny's Newsletter",
      "Dan's Blog",
      "The Economist's Blog",
      "Trader Joe's",
      'Simon Willison',
      'Engineering Blog',
    ])
      expect(blogOwner([name])).toBeUndefined();
  });
});

import type { ContributionInput } from '../enrichment';
import { fetchPublic } from '../remote';
import { safeReaderBlocks, readerText } from '../reader';
import { parseFeed, type Feed, type FeedEntry } from './feed';
import { titleFromSlug } from './reddit';
import type { Extraction } from './web';

/**
 * Substack answers requests from cloud networks on its own hosts (`open.substack.com`,
 * `{publication}.substack.com`) with 429s, so post pages often can't be read from the API Worker.
 * The publication's RSS feed is still served, and carries the post's title, subtitle, author,
 * date, cover image and (for free posts) its full text. A Substack link also names its
 * publication and the post's slug, which are kept when nothing else answers.
 */
export interface SubstackPost {
  /** The `{publication}` in `{publication}.substack.com`, when the link names it. */
  publication?: string;
  slug: string;
  /** Where the post's own page and feed live: the Substack subdomain, or a custom domain. */
  origin: string;
  /** The link is on a Substack host (not a custom domain that only looks like a post). */
  substackHost: boolean;
  /** An `open.substack.com/pub/{publication}/p/{slug}` share link. */
  shareLink: boolean;
}

const SLUG = /^[a-z0-9][a-z0-9-]{0,300}$/i;
const PUBLICATION = /^[a-z0-9][a-z0-9-]{0,62}$/i;
const NOT_A_PUBLICATION = new Set(['www', 'open', 'api', 'cdn', 'substackcdn', 'support', 'on']);

export function substackPost(input: string): SubstackPost | undefined {
  let url: URL;
  try {
    url = new URL(input);
  } catch {
    return undefined;
  }
  const host = url.hostname.toLowerCase();
  const parts = url.pathname.split('/').filter(Boolean);
  if (host === 'open.substack.com') {
    if (parts[0] !== 'pub' || parts[2] !== 'p') return undefined;
    const [, publication, , slug] = parts;
    if (!PUBLICATION.test(publication ?? '') || !SLUG.test(slug ?? '')) return undefined;
    return {
      publication: publication.toLowerCase(),
      slug,
      origin: `https://${publication.toLowerCase()}.substack.com`,
      substackHost: true,
      shareLink: true,
    };
  }
  if (parts.length !== 2 || parts[0] !== 'p' || !SLUG.test(parts[1])) return undefined;
  if (host.endsWith('.substack.com')) {
    const publication = host.slice(0, -'.substack.com'.length);
    if (!PUBLICATION.test(publication) || NOT_A_PUBLICATION.has(publication)) return undefined;
    return {
      publication,
      slug: parts[1],
      origin: `https://${host}`,
      substackHost: true,
      shareLink: false,
    };
  }
  // Custom domains (`newsletter.example.com/p/{slug}`) can be Substack too; only tried as a
  // fallback when their page can't be read.
  return { slug: parts[1], origin: url.origin, substackHost: false, shareLink: false };
}

/** The post's address on its Substack subdomain, without share tracking. */
export function canonicalSubstackUrl(post: SubstackPost) {
  return `${post.origin}/p/${post.slug}`;
}

/** Titles a failed or unrendered Substack page leaves behind. */
export function genericSubstackTitle(value: unknown, post: SubstackPost) {
  if (typeof value !== 'string' || !value.trim()) return true;
  const title = value.trim().toLowerCase();
  return (
    title === 'substack' ||
    title.endsWith('substack.com') ||
    title === new URL(post.origin).hostname ||
    /too many requests|just a moment|access denied|attention required/.test(title)
  );
}

function postEntry(feed: Feed, slug: string) {
  return feed.entries.find((entry) => {
    try {
      return new URL(entry.url).pathname.replace(/\/$/, '') === `/p/${slug}`;
    } catch {
      return false;
    }
  });
}

async function publicationFeed(post: SubstackPost) {
  try {
    const response = await fetchPublic(`${post.origin}/feed`, {
      accept: 'application/rss+xml,application/xml;q=0.9,*/*;q=0.5',
    });
    return parseFeed(response.text, response.url);
  } catch {
    return undefined;
  }
}

/** The post's cover: Substack lists it as an image enclosure; the feed's own image is the logo. */
function coverImage(entry: FeedEntry) {
  const enclosure = entry.enclosures.find(
    (value) => value.type?.startsWith('image/') && value.url.startsWith('https://')
  );
  return enclosure?.url ?? entry.thumbnail;
}

/**
 * Fills in a Substack post from its publication's feed (and, failing that, from the link) where
 * the page itself said nothing useful. Fields the page did provide are kept.
 *
 * Contributions are recorded as web extraction for the saved link, the same slot an earlier
 * run's generic values sit in, so a later run replaces them (equal-priority keeps the oldest).
 */
export async function improveSubstackExtraction(
  url: string,
  post: SubstackPost,
  page: Extraction | undefined
): Promise<Extraction> {
  const feed = await publicationFeed(post);
  const entry = feed && postEntry(feed, post.slug);
  const canonical = entry ? new URL(entry.url) : undefined;
  if (canonical) canonical.search = '';
  // A share link, or a publication on its own domain: the post's real address is another
  // item. Reconciling moves the save there, and that page is read in its own run.
  const moved =
    canonical && canonical.origin !== new URL(url).origin
      ? canonical.toString()
      : post.shareLink
        ? canonicalSubstackUrl(post)
        : undefined;
  if (moved)
    return {
      verifiedIdentity: { url: moved, method: 'platform-identifier' },
      contributions: [],
      components: [],
      feedUrls: feed ? [feed.url] : [],
    };
  const contributions = (page?.contributions ?? []).filter(
    (value) => !(value.field === 'title' && genericSubstackTitle(value.value, post))
  );
  const has = (field: ContributionInput['field']) => contributions.some((c) => c.field === field);
  const add = (field: ContributionInput['field'], value: unknown, fromFeed: boolean) => {
    if (value === undefined || value === null || value === '' || has(field)) return;
    contributions.push({
      field,
      value,
      category: 'source',
      provenance: {
        sourceUrl: page?.resolvedUrl ?? url,
        method: 'web-extraction',
        description: fromFeed ? "The publication's feed" : 'The Substack link itself',
        inputContributionIds: [],
      },
    });
  };
  if (entry && feed) {
    add('title', entry.title !== 'Untitled' ? entry.title : undefined, true);
    add('description', entry.description, true);
    add('creator', entry.creator, true);
    add('publishedAt', entry.publishedAt, true);
    add('thumbnail', coverImage(entry), true);
    add('creatorImageUrl', entry.creatorImageUrl, true);
    if (feed.homeUrl)
      add('source', { name: feed.title, url: feed.homeUrl, kind: 'publication' }, true);
    const blocks = entry.html ? safeReaderBlocks(entry.html, entry.url, entry.title) : [];
    const text = (blocks.length ? readerText(blocks) : '') || entry.text;
    // Paid posts carry only a teaser in the feed.
    if (text && text.length > 80)
      add('article', { text, ...(blocks.length ? { blocks } : {}), coverage: 'unknown' }, true);
  }
  add('title', titleFromSlug(post.slug), false);
  if (post.publication)
    add('source', { name: post.publication, url: `${post.origin}/`, kind: 'publication' }, false);
  const components = (page?.components ?? []).filter(
    (value) => value.component !== 'metadata' && !(entry && value.component === 'article')
  );
  components.unshift({ component: 'metadata', status: 'available' });
  if (!components.some((value) => value.component === 'article'))
    components.push(
      has('article')
        ? { component: 'article', status: 'available' }
        : { component: 'article', status: 'unavailable', reasonCode: 'source_access_restricted' }
    );
  return {
    resolvedUrl: page?.resolvedUrl,
    contributions,
    components,
    feedUrls: [...new Set([...(page?.feedUrls ?? []), ...(feed ? [feed.url] : [])])],
  };
}

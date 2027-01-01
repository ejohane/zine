import { Readability } from '@mozilla/readability';
import { parseHTML } from 'linkedom';
import { handleMatches } from '../people-derive';
import { creatorImageReference, publicUrl, strongRedirect, unrelatedRedirect } from '../identity';
import { authorLine, creatorNameOf, jointAuthors, uninverted } from '../authors';
import { fetchPublic, ProviderError } from '../remote';
import { amazonProduct } from '../amazon';
import { catalogueLink } from '../book-links';
import { extractCatalogueLink } from './book-catalogue';
import { bookExtraction, bookPage, extractAmazonProduct, resolveAmazonShortLink } from './books';
import { parseFeed } from './feed';
import { extractMedium, mediumPost } from './medium';
import { improveRedditExtraction, redditPost } from './reddit';
import { genericSubstackTitle, improveSubstackExtraction, substackPost } from './substack';
import type { ContributionInput } from '../enrichment';
import { safeReaderBlocks, readerText } from '../reader';

export interface Extraction {
  resolvedUrl?: string;
  verifiedIdentity?: { url: string; method: 'platform-identifier' };
  contributions: ContributionInput[];
  components: { component: string; status: 'available' | 'unavailable'; reasonCode?: string }[];
  feedUrls: string[];
  /** What was read is worth keeping, but the source failed in a way worth trying again. */
  incomplete?: unknown;
}
type FeedLink = { url: string; text?: string };

/**
 * The page's own links that look like its feed: on the same site, and named RSS, Atom or Feed, or
 * at a feed-shaped address (`/feed`, `/rss.xml`, `/feeds.xml`, `/index.xml`, `.rss`, `.atom`).
 */
export function feedLinks(links: readonly FeedLink[], pageUrl: string): string[] {
  const host = new URL(pageUrl).hostname.replace(/^www\./, '');
  const found: string[] = [];
  for (const link of links) {
    let url: URL;
    try {
      url = new URL(link.url);
    } catch {
      continue;
    }
    if (url.protocol !== 'https:' && url.protocol !== 'http:') continue;
    if (url.hostname.replace(/^www\./, '') !== host) continue;
    const named = /^(rss|atom|feed|rss feed|atom feed|subscribe via rss)$/i.test(
      (link.text ?? '').trim()
    );
    const shaped =
      /\/(feeds?|rss|atom)(\.xml|\.rss|\.atom|\.json)?\/?$/i.test(url.pathname) ||
      /\/(index|rss|atom|feeds?)\.xml$/i.test(url.pathname) ||
      /\.(rss|atom)$/i.test(url.pathname);
    if ((named || shaped) && !found.includes(url.toString())) found.push(url.toString());
  }
  return found.slice(0, 5);
}

export async function extractWeb(url: string): Promise<Extraction> {
  const reddit = redditPost(url);
  if (reddit) {
    let page: Extraction | undefined;
    try {
      page = await extractPage(url);
    } catch {
      // Reddit refuses cloud networks; the link and oEmbed still say what the post is.
    }
    return improveRedditExtraction(url, reddit, page);
  }
  // A share link's product is another identity: it is read once the save has moved there.
  const shared = await resolveAmazonShortLink(url);
  if (shared) return { resolvedUrl: shared.url, contributions: [], components: [], feedUrls: [] };
  const product = amazonProduct(url);
  if (product) return extractAmazonProduct(product, extractWebDocument);
  const catalogue = catalogueLink(url);
  if (catalogue) {
    const book = await extractCatalogueLink(catalogue);
    if (book) return book;
  }
  const substack = substackPost(url);
  if (substack) {
    // Share links only redirect to the post; the post's own address is read instead.
    if (substack.shareLink) return improveSubstackExtraction(url, substack, undefined);
    let page: Extraction | undefined;
    try {
      page = await extractPage(url);
    } catch (error) {
      // Substack rate-limits cloud networks on its own hosts; its feed still answers. A custom
      // domain's error stands unless its feed has the post.
      const improved = await improveSubstackExtraction(url, substack, undefined);
      if (substack.substackHost || feedFound(improved)) return improved;
      throw error;
    }
    const title = page.contributions.find((value) => value.field === 'title')?.value;
    if (substack.substackHost && genericSubstackTitle(title, substack))
      return improveSubstackExtraction(url, substack, page);
    return page;
  }
  const medium = mediumPost(url);
  if (medium) return extractMedium(url, medium, () => extractPage(url));
  return extractPage(url);
}
function feedFound(extraction: Extraction) {
  return (
    !!extraction.verifiedIdentity ||
    extraction.contributions.some(
      (value) => value.provenance.description === "The publication's feed"
    )
  );
}
async function extractPage(url: string): Promise<Extraction> {
  const response = await fetchPublic(url);
  if (response.redirectChain.length && unrelatedRedirect(url, response.url))
    throw new ProviderError('source_redirect_unrelated', false);
  const extraction = extractWebDocument(response);
  extraction.resolvedUrl = strongRedirect(url, response.url, response.redirectChain)
    ? response.url
    : undefined;
  return extraction;
}
export function extractWebDocument(response: {
  url: string;
  headers: Headers;
  text: string;
}): Extraction {
  const method = 'web-extraction';
  const provenance = { sourceUrl: response.url, method, inputContributionIds: [] };
  const contributions: ContributionInput[] = [];
  const add = (field: ContributionInput['field'], value: unknown) => {
    // One value per field: a second would replace the first, more exact one when it is stored.
    if (value === undefined || value === null || value === '') return;
    if (!contributions.some((c) => c.field === field))
      contributions.push({ field, value, category: 'source', provenance });
  };
  if (
    /(?:application\/(?:rss\+xml|atom\+xml|feed\+json)|text\/xml)/i.test(
      response.headers.get('content-type') ?? ''
    ) ||
    /^\s*<\?xml/.test(response.text) ||
    /^\s*<(rss|feed)[\s>]/.test(response.text) ||
    response.text.trimStart().startsWith('{')
  ) {
    const feed = parseFeed(response.text, response.url);
    add('title', feed.title);
    add('type', 'feed');
    add('description', feed.description);
    add('members', feed.entries);
    return {
      resolvedUrl: response.url,
      contributions,
      components: [{ component: 'metadata', status: 'available' }],
      feedUrls: [response.url],
    };
  }
  const mime = (response.headers.get('content-type') ?? 'text/html')
    .split(';')[0]
    .trim()
    .toLowerCase();
  if (mime === 'text/plain') {
    add(
      'title',
      response.text
        .split('\n')
        .map((line) => line.trim())
        .find((line) => line.length > 5)
        ?.slice(0, 200) ?? new URL(response.url).pathname
    );
    add('article', { text: response.text, coverage: 'unknown' });
    return {
      resolvedUrl: response.url,
      contributions,
      components: [
        { component: 'metadata', status: 'available' },
        { component: 'article', status: 'available' },
      ],
      feedUrls: [],
    };
  }
  if (!['text/html', 'application/xhtml+xml'].includes(mime))
    return {
      resolvedUrl: response.url,
      contributions,
      components: [
        { component: 'metadata', status: 'unavailable', reasonCode: 'unsupported_content_type' },
        { component: 'article', status: 'unavailable', reasonCode: 'unsupported_content_type' },
      ],
      feedUrls: [],
    };
  const { document } = parseHTML(response.text);
  if (document.querySelector('#challenge-form,#cf-challenge-running'))
    throw new ProviderError('source_access_restricted', false);
  const book = bookPage(document, response.url);
  if (book) return bookExtraction(book, response.url);
  const meta = (...names: string[]) => {
    for (const name of names) {
      const node = document.querySelector(`meta[property="${name}"],meta[name="${name}"]`);
      const value = node?.getAttribute('content');
      if (value) return value;
    }
    return undefined;
  };
  const resolve = (value: string | undefined) => {
    try {
      return value ? publicUrl(new URL(value, response.url).toString()).toString() : undefined;
    } catch {
      return undefined;
    }
  };
  // Castro's share page titles itself "Show: Episode (46m)"; its own markup states each part.
  const castro = castroEpisode(document, response.url);
  if (castro) {
    add('title', castro.title);
    add('creator', castro.show);
    add('publishedAt', castro.publishedAt);
    add('durationSeconds', castro.durationSeconds);
  }
  add(
    'title',
    meta('og:title', 'twitter:title') || document.querySelector('title')?.textContent?.trim()
  );
  add('description', meta('og:description', 'description', 'twitter:description'));
  // A page may state each author in a tag of its own; papers do, family name first.
  const authors = (name: string) =>
    [...document.querySelectorAll(`meta[property="${name}"],meta[name="${name}"]`)].map(
      (node) => node.getAttribute('content') ?? undefined
    );
  add(
    'creator',
    authorLine(authors('author')) ??
      authorLine(authors('citation_author').map((name) => name && uninverted(name))) ??
      authorLine(authors('article:author'))
  );
  // Exactly one thumbnail contribution: social-card metadata first, structured data and
  // in-article fallbacks further down once the rest of the document has been read.
  const socialImage = resolve(meta('og:image', 'twitter:image'));
  add('thumbnail', socialImage);
  const date = meta('article:published_time', 'date', 'datePublished');
  if (date && Number.isFinite(Date.parse(date))) add('publishedAt', new Date(date).toISOString());
  const language = document.documentElement.lang || meta('og:locale');
  if (language) add('language', language);
  const structured = [];
  for (const script of document.querySelectorAll('script[type="application/ld+json"]')) {
    try {
      structured.push(JSON.parse(script.textContent ?? ''));
    } catch {
      /* Invalid publisher JSON is ignored; other metadata remains useful. */
    }
  }
  if (structured.length) add('structuredData', structured);
  const objects: Record<string, unknown>[] = [];
  const visit = (value: unknown) => {
    if (!value || typeof value !== 'object') return;
    if (!Array.isArray(value)) objects.push(value as Record<string, unknown>);
    for (const child of Object.values(value)) visit(child);
  };
  for (const value of structured) visit(value);
  const paywalled = objects.some(
    (value) => value.isAccessibleForFree === false || value.isAccessibleForFree === 'false'
  );
  const articleData = objects.find((value) =>
    ['Article', 'NewsArticle', 'BlogPosting'].includes(String(value['@type']))
  );
  if (articleData) {
    const stated = Array.isArray(articleData.author) ? articleData.author : [articleData.author];
    const line = authorLine(stated.map(creatorNameOf));
    const creator = contributions.find((value) => value.field === 'creator');
    if (!creator) add('creator', line);
    // The author tag often names only the first of the authors the article states.
    else if (!castro && jointAuthors(line).includes(String(creator.value))) creator.value = line;
    if (
      !contributions.some((value) => value.field === 'publishedAt') &&
      typeof articleData.datePublished === 'string' &&
      Number.isFinite(Date.parse(articleData.datePublished))
    )
      add('publishedAt', new Date(articleData.datePublished).toISOString());
  }
  const linkImage = resolve(
    [...document.querySelectorAll('link[rel][href]')]
      .find((link) => relTokens(link).includes('image_src'))
      ?.getAttribute('href') ?? undefined
  );
  const structuredImage = [articleData, ...structured.flatMap(topLevelObjects)]
    .map((value) => resolve(imageReference(value?.image)))
    .find(Boolean);
  // Readability drops classes, so in-article cover candidates are chosen and marked first.
  if (!socialImage && !structuredImage && !linkImage)
    for (const image of document.querySelectorAll('img')) {
      const cover = resolve(articleImage(image));
      if (cover) image.setAttribute(COVER_ATTRIBUTE, cover);
    }
  // Capture links before Readability mutates the document.
  const originalLinks = [...document.querySelectorAll('a[href]')]
    .map((node) => ({
      url: resolve(node.getAttribute('href') ?? undefined),
      text: node.textContent?.trim().slice(0, 500),
    }))
    .filter((link) => link.url)
    .slice(0, 200);

  const alternates = [...document.querySelectorAll('link[rel="alternate"]')]
    .filter((link) => /rss|atom|feed\+json/i.test(link.getAttribute('type') ?? ''))
    .map((link) => resolve(link.getAttribute('href') ?? undefined))
    .filter((value): value is string => !!value);
  // Many blogs (lethain.com) only link their feed from the page as "RSS", with no
  // `<link rel="alternate">`; those links come after any declared feeds.
  const feedUrls = [
    ...new Set([...alternates, ...feedLinks(originalLinks as FeedLink[], response.url)]),
  ];
  const publisher =
    articleData?.publisher && typeof articleData.publisher === 'object'
      ? (articleData.publisher as Record<string, unknown>)
      : null;
  const publicationUrl = resolve(typeof publisher?.url === 'string' ? publisher.url : undefined);
  if (publicationUrl && new URL(publicationUrl).hostname === new URL(response.url).hostname)
    add('source', {
      name:
        typeof publisher?.name === 'string'
          ? publisher.name
          : (meta('og:site_name') ?? new URL(response.url).hostname),
      url: publicationUrl,
      kind: 'publication',
    });
  else if (new URL(response.url).hostname.endsWith('.substack.com'))
    add('source', {
      name: meta('og:site_name') ?? new URL(response.url).hostname,
      url: new URL('/', response.url).toString(),
      kind: 'publication',
    });
  // What the site calls itself, so a piece written for it can be shown as its (`byline.ts`).
  else if (meta('og:site_name')?.trim())
    add('source', { name: meta('og:site_name')!.trim().slice(0, 300), kind: 'publication' });
  const author = Array.isArray(articleData?.author) ? articleData.author[0] : articleData?.author;
  const creatorImage = [
    () => imageReference((author as Record<string, unknown> | null | undefined)?.image),
    () => imageReference(publisher?.logo),
    () => siteIcon(document, ['apple-touch-icon', 'apple-touch-icon-precomposed'], false),
    () => siteIcon(document, ['icon'], true),
    () => '/favicon.ico',
  ]
    .map((candidate) => {
      const value = candidate();
      try {
        return value ? creatorImageReference(new URL(value, response.url).toString()) : undefined;
      } catch {
        return undefined;
      }
    })
    .find(Boolean);
  add('creatorImageUrl', creatorImage);
  // HTML is never returned as trusted executable markup. Readers get typed blocks
  // (`readerBlocks`): text, emphasis, http(s) links and https images only.
  const article = new Readability(document as unknown as Document, { charThreshold: 100 }).parse();
  const blocks = article?.content
    ? safeReaderBlocks(article.content, response.url, article.title ?? undefined)
    : [];
  // Paragraphs stay apart in the text when the structure is known.
  const text = (blocks.length ? readerText(blocks) : '') || article?.textContent?.trim();
  if (text && text.length > 80) {
    add('article', {
      text,
      ...(blocks.length ? { blocks } : {}),
      coverage: paywalled ? 'partial' : 'unknown',
    });
    if (article?.byline && !contributions.some((c) => c.field === 'creator'))
      add('creator', article.byline);
  }
  // A personal blog often names its author only in its own name ("Boris Cherny's Blog").
  if (!contributions.some((c) => c.field === 'creator'))
    add(
      'creator',
      blogOwner([meta('og:site_name'), ...homeLinkTexts(originalLinks, response.url)])
    );
  // The author's X account, when the page's card metadata names one that is plainly theirs.
  const creator = contributions.find((c) => c.field === 'creator')?.value;
  const handle = [meta('twitter:creator'), meta('twitter:site')]
    .map((value) => /^@?([A-Za-z0-9_]{2,15})$/.exec(value?.trim() ?? '')?.[1])
    .find((value) => value && typeof creator === 'string' && handleMatches(value, creator));
  if (handle) originalLinks.push({ url: `https://x.com/${handle}`, text: `@${handle}` });
  if (!socialImage)
    add(
      'thumbnail',
      structuredImage ??
        linkImage ??
        (article?.content
          ? (parseHTML(`<html><body>${article.content}</body></html>`)
              .document.querySelector(`img[${COVER_ATTRIBUTE}]`)
              ?.getAttribute(COVER_ATTRIBUTE) ?? undefined)
          : undefined)
    );
  if (originalLinks.length) add('links', originalLinks);
  return {
    resolvedUrl: response.url,
    contributions,
    components: [
      {
        component: 'metadata',
        status: contributions.some((c) => c.field === 'title') ? 'available' : 'unavailable',
        reasonCode: contributions.some((c) => c.field === 'title')
          ? undefined
          : 'metadata_not_found',
      },
      {
        component: 'article',
        status: text && text.length > 80 ? 'available' : 'unavailable',
        reasonCode:
          text && text.length > 80
            ? paywalled
              ? 'source_preview_only'
              : undefined
            : paywalled
              ? 'source_access_restricted'
              : 'readable_text_not_available',
      },
    ],
    feedUrls,
  };
}

/** The texts of a page's links to its own site's home, such as the site's name in the header. */
function homeLinkTexts(links: { url?: string; text?: string }[], pageUrl: string) {
  const home = new URL('/', pageUrl).toString();
  return links.filter((link) => link.url === home).map((link) => link.text);
}
/**
 * The person a site is named after, from names such as "Boris Cherny's Blog". Only a possessive
 * full name counts: "Lenny's Newsletter" or "Hacker News" does not say who wrote the page.
 */
export function blogOwner(siteNames: (string | undefined)[]): string | undefined {
  for (const siteName of siteNames) {
    const name =
      /^(.+?)(?:['’]s|(?<=s)['’])\s+(?:(?:personal|tech|engineering|dev)\s+)?(?:blog|weblog|site|website|web\s?site|home\s?page|notes|journal|writing)$/i.exec(
        siteName?.replace(/\s+/g, ' ').trim() ?? ''
      )?.[1];
    const words = name?.split(' ') ?? [];
    if (
      words.length >= 2 &&
      words.length <= 4 &&
      !/^(the|a|an|my|our)$/i.test(words[0]) &&
      words.every((word) => /^\p{L}[\p{L}.'’-]*$/u.test(word)) &&
      [words[0], words[words.length - 1]].every((word) => /^\p{Lu}/u.test(word))
    )
      return name;
  }
  return undefined;
}

const COVER_ATTRIBUTE = 'data-zine-cover';
const NOT_A_COVER = /pixel|track|beacon|spacer|1x1|avatar|gravatar|icon|logo|emoji|badge|sprite/i;

interface Attributes {
  getAttribute(name: string): string | null;
}
function relTokens(node: Attributes) {
  return (node.getAttribute('rel') ?? '').toLowerCase().split(/\s+/).filter(Boolean);
}
/** Schema.org images arrive as a URL, an ImageObject, or an array of either. */
function imageReference(value: unknown): string | undefined {
  if (typeof value === 'string') return value.trim() || undefined;
  if (Array.isArray(value)) {
    for (const entry of value) {
      const found = imageReference(entry);
      if (found) return found;
    }
    return undefined;
  }
  if (value && typeof value === 'object') {
    const image = value as Record<string, unknown>;
    return imageReference(image.url) ?? imageReference(image.contentUrl);
  }
  return undefined;
}
/** The objects a JSON-LD script states directly, including the members of its `@graph`. */
function topLevelObjects(value: unknown): Record<string, unknown>[] {
  if (Array.isArray(value)) return value.flatMap(topLevelObjects);
  if (!value || typeof value !== 'object') return [];
  const object = value as Record<string, unknown>;
  return [object, ...(Array.isArray(object['@graph']) ? topLevelObjects(object['@graph']) : [])];
}
function largestSrcsetCandidate(srcset: string | null): string | undefined {
  let best: { url: string; size: number } | undefined;
  // Candidates are separated by a comma plus whitespace; CDN URLs may contain bare commas.
  for (const candidate of (srcset ?? '').split(/,\s+/)) {
    const [url, descriptor] = candidate.trim().split(/\s+/);
    if (!url) continue;
    const size = parseFloat(descriptor ?? '1') || 1;
    if (!best || size > best.size) best = { url, size };
  }
  return best?.url;
}
/** An in-article image worth using as a cover: not tiny, not inline data, not site chrome. */
function articleImage(image: Attributes): string | undefined {
  for (const side of ['width', 'height']) {
    const size = image.getAttribute(side);
    if (size && /^\d+(\.\d+)?(px)?$/i.test(size.trim()) && parseFloat(size) < 200) return undefined;
  }
  const src =
    largestSrcsetCandidate(image.getAttribute('srcset') ?? image.getAttribute('data-srcset')) ??
    image.getAttribute('src') ??
    image.getAttribute('data-src') ??
    undefined;
  if (!src || /^data:/i.test(src) || /\.svg(?:[?#]|$)/i.test(src)) return undefined;
  if (
    NOT_A_COVER.test(src) ||
    NOT_A_COVER.test(image.getAttribute('class') ?? '') ||
    NOT_A_COVER.test(image.getAttribute('alt') ?? '')
  )
    return undefined;
  return src;
}
/** The largest declared icon, optionally preferring PNG/SVG over legacy ICO files. */
function siteIcon(
  document: { querySelectorAll(selector: string): Iterable<Attributes> },
  rels: string[],
  preferModernFormats: boolean
): string | undefined {
  let best: { href: string; score: number } | undefined;
  for (const link of document.querySelectorAll('link[rel][href]')) {
    const href = link.getAttribute('href');
    if (!href || !relTokens(link).some((token) => rels.includes(token))) continue;
    const sizes = (link.getAttribute('sizes') ?? '').toLowerCase();
    const area = Math.max(
      0,
      ...[...sizes.matchAll(/(\d+)x(\d+)/g)].map((size) => Number(size[1]) * Number(size[2]))
    );
    const modern =
      /png|svg/i.test(link.getAttribute('type') ?? '') || /\.(?:png|svg)(?:[?#]|$)/i.test(href);
    const score = (preferModernFormats && modern ? 1e12 : 0) + (sizes === 'any' ? 1e11 : area);
    if (!best || score > best.score) best = { href, score };
  }
  return best?.href;
}

interface CastroDocument {
  querySelector(selector: string): { textContent: string | null } | null;
}
/** Castro's episode share page (`castro.fm/episode/{id}`): its title, show, date and length. */
export function castroEpisode(document: CastroDocument, url: string) {
  const page = new URL(url);
  if (page.hostname.replace(/^www\./, '') !== 'castro.fm' || !page.pathname.startsWith('/episode/'))
    return undefined;
  const text = (selector: string) =>
    document.querySelector(selector)?.textContent?.replace(/\s+/g, ' ').trim() || undefined;
  const title = text('.episode-data .episode-title');
  const show = text('.episode-overtitle .episode-podcast-link');
  if (!title && !show) return undefined;
  let publishedAt: string | undefined;
  let durationSeconds: number | undefined;
  for (const part of (text('.episode-submeta') ?? '').split('•').map((value) => value.trim())) {
    const length = castroDuration(part);
    if (length !== undefined) durationSeconds = length;
    else if (/\d{4}/.test(part) && Number.isFinite(Date.parse(`${part} UTC`)))
      publishedAt = new Date(`${part} UTC`).toISOString();
  }
  return { title, show, publishedAt, durationSeconds };
}
/** "46 minutes", "1 hour 5 minutes", "2 hours", "45 seconds" as seconds. */
function castroDuration(value: string): number | undefined {
  const units = [...value.matchAll(/(\d+)\s*(hours?|hrs?|minutes?|mins?|seconds?|secs?)\b/gi)];
  if (!units.length || value.replace(/(\d+)\s*[a-z]+/gi, '').trim()) return undefined;
  return units.reduce((total, [, amount, unit]) => {
    const scale = /^h/i.test(unit) ? 3600 : /^m/i.test(unit) ? 60 : 1;
    return total + Number(amount) * scale;
  }, 0);
}

import type { ContributionInput } from '../enrichment';
import { fetchPublic, ProviderError } from '../remote';
import { readerText, safeReaderBlocks } from '../reader';
import { FEED_ACCEPT, isMediumEntry, parseFeed, type Feed } from './feed';
import { titleFromSlug } from './reddit';
import type { Extraction } from './web';

/**
 * Medium answers requests for its story pages from cloud networks with a Cloudflare block (403),
 * so they can't be read from the API Worker. The RSS feed of the story's author or publication is
 * still served, and carries its title, author, date, images and (unless it is members-only) its
 * full text, for the ten latest stories. A Medium link also ends in the story's title and id,
 * which are kept when the feed doesn't have it.
 */
export interface MediumPost {
  /** The hex id that ends every Medium story's address. */
  postId: string;
  slug?: string;
  feedUrl: string;
  /** On a Medium address, not a custom domain whose links only look like Medium's. */
  mediumHost: boolean;
}

const STORY = /^(?:(.+)-)?([0-9a-f]{8,12})$/;
const NOT_AN_AUTHOR = new Set(['www', 'link', 'help', 'policy', 'blog', 'api', 'cdn', 'miro']);
/** Sections of medium.com itself, where a publication's name would be. */
const NOT_A_PUBLICATION = new Set(['p', 'm', 'me', 'tag', 'topic', 'feed', 'search', 's', '_']);

export function mediumPost(input: string): MediumPost | undefined {
  let url: URL;
  try {
    url = new URL(input);
  } catch {
    return undefined;
  }
  const host = url.hostname.toLowerCase();
  const parts = url.pathname.split('/').filter(Boolean);
  const story = STORY.exec(parts[parts.length - 1] ?? '');
  if (!story) return undefined;
  const [, slug, postId] = story;
  if (host === 'medium.com' || host === 'www.medium.com') {
    // `medium.com/@{author}/{story}` or `medium.com/{publication}/{story}`.
    if (parts.length !== 2 || NOT_A_PUBLICATION.has(parts[0])) return undefined;
    return { postId, slug, feedUrl: `https://medium.com/feed/${parts[0]}`, mediumHost: true };
  }
  if (host.endsWith('.medium.com')) {
    const author = host.slice(0, -'.medium.com'.length);
    if (parts.length !== 1 || NOT_AN_AUTHOR.has(author)) return undefined;
    return { postId, slug, feedUrl: `https://${host}/feed`, mediumHost: true };
  }
  // Publications on their own domain (`netflixtechblog.com/{story}`) can only be told by the
  // address; tried as a fallback when their page can't be read.
  if (parts.length !== 1 || !slug) return undefined;
  return { postId, slug, feedUrl: `${url.origin}/feed`, mediumHost: false };
}

const retryable = (error: unknown) => !(error instanceof ProviderError) || error.retryable;

/** Medium titles its feeds "Stories by {author} on Medium" and "{publication} - Medium". */
function siteName(feed: Feed) {
  return (
    /^Stories by (.+) on Medium$/.exec(feed.title)?.[1] ?? feed.title.replace(/ [-–—] Medium$/, '')
  );
}

/** The story's opening, in place of the summary its feed doesn't have. */
function opening(text: string) {
  if (text.length <= 300) return text;
  return `${text.slice(0, 300).replace(/\s+\S*$/, '')}…`;
}

/**
 * Reads a Medium story from its feed, or from `readPage` when the feed doesn't have it, keeping at
 * least the title in the link. When a source may answer later, `incomplete` says so.
 *
 * Contributions are recorded as web extraction for the saved link, so a later run's real title
 * replaces the one made from the link (equal-priority keeps the oldest).
 */
export async function extractMedium(
  url: string,
  post: MediumPost,
  readPage: () => Promise<Extraction>
): Promise<Extraction> {
  let page: Extraction | undefined;
  let pageError: unknown;
  const read = async () => {
    try {
      page = await readPage();
    } catch (error) {
      pageError = error;
    }
  };
  // Medium's own pages are refused, so the feed goes first; other sites' pages usually answer.
  if (!post.mediumHost) {
    await read();
    if (page) return page;
  }
  let feed: Feed | undefined;
  let feedError: unknown;
  try {
    const response = await fetchPublic(post.feedUrl, { accept: FEED_ACCEPT });
    feed = parseFeed(response.text, response.url);
  } catch (error) {
    feedError = error;
  }
  const entry = feed?.entries.find(
    (value) => isMediumEntry(value.id) && value.id.endsWith(`/${post.postId}`)
  );
  if (!entry) {
    if (post.mediumHost) await read();
    if (page) return page;
    // Not known to be a Medium story: the page's own error stands, unless the feed may yet answer.
    if (!post.mediumHost && !feed?.entries.some((value) => isMediumEntry(value.id)))
      throw feedError instanceof ProviderError && feedError.retryable ? feedError : pageError;
  }

  const contributions: ContributionInput[] = [];
  const add = (field: ContributionInput['field'], value: unknown) => {
    if (value === undefined || value === null || value === '') return;
    contributions.push({
      field,
      value,
      category: 'source',
      provenance: {
        sourceUrl: url,
        method: 'web-extraction',
        description: entry ? "The author's or publication's feed" : 'The Medium link itself',
        inputContributionIds: [],
      },
    });
  };
  let article = false;
  if (entry && feed) {
    const html = (entry.html ?? '').replace(/<img\b[^>]*medium\.com\/_\/stat[^>]*>/gi, '');
    const blocks = safeReaderBlocks(html, url, entry.title);
    const text = readerText(blocks);
    // Members-only stories carry a line or two and a link to the rest.
    const teaser = /Continue reading on .{1,200}»\s*$/.test(text);
    const firstParagraph = blocks
      .filter((block) => block.kind === 'paragraph')
      .map((block) => readerText([block]).trim())
      .find((value) => value && !/^Continue reading on /.test(value));
    add('title', entry.title !== 'Untitled' ? entry.title : titleFromSlug(post.slug));
    add('description', firstParagraph && opening(firstParagraph));
    add('creator', entry.creator);
    add('publishedAt', entry.publishedAt);
    add('thumbnail', entry.thumbnail);
    add('creatorImageUrl', entry.creatorImageUrl);
    add('source', { name: siteName(feed), kind: 'publication' });
    article = !teaser && text.length > 80;
    if (article) add('article', { text, blocks, coverage: 'unknown' });
  } else add('title', titleFromSlug(post.slug));
  if (!contributions.length) throw feedError ?? pageError;

  const later = entry
    ? undefined
    : [feedError, pageError].find((error) => error && retryable(error));
  return {
    contributions,
    components: [
      { component: 'metadata', status: 'available' },
      article
        ? { component: 'article', status: 'available' }
        : { component: 'article', status: 'unavailable', reasonCode: 'source_access_restricted' },
    ],
    feedUrls: feed ? [feed.url] : [],
    ...(later ? { incomplete: later } : {}),
  };
}

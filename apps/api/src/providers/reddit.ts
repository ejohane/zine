import type { ContributionInput } from '../enrichment';
import { fetchPublic } from '../remote';
import type { Extraction } from './web';

/**
 * Reddit refuses most requests from cloud networks: the post page comes back as a bare
 * "Reddit" shell (or a 403), so ordinary web extraction finds nothing. A Reddit link still
 * names its community, post id and a slug of its title, so those are always kept, and
 * Reddit's public oEmbed endpoint is tried for the real title and author.
 */
export interface RedditPost {
  subreddit?: string;
  user?: string;
  postId?: string;
  slug?: string;
  /** A share link (`/r/{sub}/s/{code}`), which only Reddit can expand. */
  shareLink: boolean;
}

const REDDIT_HOST = /^(?:(?:www|old|new|np|m|i|amp)\.)?reddit\.com$/;

export function redditPost(input: string): RedditPost | undefined {
  let url: URL;
  try {
    url = new URL(input);
  } catch {
    return undefined;
  }
  const host = url.hostname.toLowerCase();
  const parts = url.pathname.split('/').filter(Boolean);
  if (host === 'redd.it' && /^[a-z0-9]+$/i.test(parts[0] ?? ''))
    return { postId: parts[0].toLowerCase(), shareLink: false };
  if (!REDDIT_HOST.test(host)) return undefined;
  const owner =
    parts[0]?.toLowerCase() === 'r'
      ? { subreddit: parts[1] }
      : ['u', 'user'].includes(parts[0]?.toLowerCase() ?? '')
        ? { user: parts[1] }
        : undefined;
  if (!owner || !(owner.subreddit ?? owner.user)) return undefined;
  if (parts[2] === 'comments' && /^[a-z0-9]+$/i.test(parts[3] ?? ''))
    return { ...owner, postId: parts[3].toLowerCase(), slug: parts[4], shareLink: false };
  if (parts[2] === 's' && parts[3]) return { ...owner, shareLink: true };
  return undefined;
}

/** The post's own address, without share tracking, for oEmbed. */
function canonicalPostUrl(post: RedditPost) {
  if (!post.postId) return undefined;
  const base = post.subreddit
    ? `https://www.reddit.com/r/${post.subreddit}`
    : post.user
      ? `https://www.reddit.com/user/${post.user}`
      : 'https://www.reddit.com';
  return `${base}/comments/${post.postId}/${post.slug ? `${post.slug}/` : ''}`;
}

/** "tennis_player_gets_her_serve" -> "Tennis player gets her serve". */
export function titleFromSlug(slug: string | undefined) {
  if (!slug) return undefined;
  let text: string;
  try {
    text = decodeURIComponent(slug);
  } catch {
    text = slug;
  }
  text = text.replace(/[_-]+/g, ' ').replace(/\s+/g, ' ').trim();
  if (text.length < 3) return undefined;
  return text[0].toUpperCase() + text.slice(1);
}

/** Titles Reddit gives its blocked or unrendered shell, which say nothing about the post. */
export function genericRedditTitle(value: unknown) {
  return (
    typeof value !== 'string' ||
    !value.trim() ||
    /^reddit(?:\s*[-:–—|]\s*(?:dive into anything|the front page of the internet))?$/i.test(
      value.trim()
    ) ||
    /blocked|whoa there|please wait for verification/i.test(value)
  );
}

interface OEmbed {
  title?: unknown;
  author_name?: unknown;
  thumbnail_url?: unknown;
}

async function redditOEmbed(post: RedditPost): Promise<OEmbed | undefined> {
  const target = canonicalPostUrl(post);
  if (!target) return undefined;
  try {
    const response = await fetchPublic(
      `https://www.reddit.com/oembed?url=${encodeURIComponent(target)}`,
      { accept: 'application/json', maxBytes: 256 * 1024 }
    );
    const body = JSON.parse(response.text) as OEmbed;
    return body && typeof body === 'object' ? body : undefined;
  } catch {
    return undefined;
  }
}

/**
 * Replaces the generic fields of a Reddit page extraction (or a failed one) with what the
 * link and oEmbed say. Fields the page did provide, such as a real og:title, are kept.
 */
export async function improveRedditExtraction(
  url: string,
  post: RedditPost,
  page: Extraction | undefined
): Promise<Extraction> {
  const oembed = await redditOEmbed(post);
  const sourceUrl = page?.resolvedUrl ?? url;
  const contributions = (page?.contributions ?? []).filter(
    (value) => !(value.field === 'title' && genericRedditTitle(value.value))
  );
  const has = (field: ContributionInput['field']) => contributions.some((c) => c.field === field);
  const add = (
    field: ContributionInput['field'],
    value: unknown,
    method: 'reddit-oembed' | 'reddit-url'
  ) => {
    if (value === undefined || value === null || value === '' || has(field)) return;
    contributions.push({
      field,
      value,
      category: 'source',
      // Recorded as web extraction so a later run replaces an earlier run's generic "Reddit"
      // title rather than sitting behind it (equal-priority contributions keep the oldest).
      provenance: {
        sourceUrl,
        method: 'web-extraction',
        description: method === 'reddit-oembed' ? "Reddit's oEmbed" : 'The Reddit link itself',
        inputContributionIds: [],
      },
    });
  };
  if (!genericRedditTitle(oembed?.title))
    add('title', String(oembed?.title).trim(), 'reddit-oembed');
  add('title', titleFromSlug(post.slug), 'reddit-url');
  const author =
    typeof oembed?.author_name === 'string' && oembed.author_name.trim()
      ? `u/${oembed.author_name.trim().replace(/^u\//, '')}`
      : undefined;
  // The community is who most people know a Reddit post by.
  add(
    'creator',
    post.subreddit ? `r/${post.subreddit}` : (author ?? (post.user && `u/${post.user}`)),
    post.subreddit ? 'reddit-url' : 'reddit-oembed'
  );
  if (typeof oembed?.thumbnail_url === 'string' && oembed.thumbnail_url.startsWith('https://'))
    add('thumbnail', oembed.thumbnail_url, 'reddit-oembed');
  add(
    'creatorImageUrl',
    'https://www.redditstatic.com/shreddit/assets/favicon/192x192.png',
    'reddit-url'
  );
  const titled = has('title');
  const components = (
    page?.components ?? [
      { component: 'article', status: 'unavailable', reasonCode: 'source_access_restricted' },
    ]
  ).filter((value) => value.component !== 'metadata');
  components.unshift(
    titled
      ? { component: 'metadata', status: 'available' }
      : { component: 'metadata', status: 'unavailable', reasonCode: 'source_access_restricted' }
  );
  return {
    resolvedUrl: page?.resolvedUrl,
    contributions,
    components,
    feedUrls: page?.feedUrls ?? [],
  };
}

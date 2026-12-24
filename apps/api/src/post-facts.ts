import type { Item } from './items';

/**
 * What a list draws a post from: its author's handle, its own words with short links written
 * out, the headline of an article it is or carries, and what its picture is. Derived from the
 * retained conversation when there is one, else from what the save itself stored. The picture
 * stays `content.thumbnail`, so it goes through the image proxy like every other.
 */
export interface PostFacts {
  /** Without the "@". */
  handle?: string;
  /** The saved post's own words; absent for a post that is only a link. */
  text?: string;
  /** The post is a long-form article: its title. */
  headline?: string;
  /** The post has words of its own and links to its author's long-form article: its title. */
  article?: string;
  /** What `content.thumbnail` shows of this post; absent when it shows nothing of it. */
  media?: { kind: 'video' | 'photo'; durationSeconds?: number; width?: number; height?: number };
}

/** Large fields the facts are read from. */
export const POST_FIELDS = ['thread', 'structuredData'];

type Link = {
  url?: string;
  expanded_url?: string;
  unwound_url?: string;
  display_url?: string;
  media_key?: string;
};
type Post = {
  id?: string;
  text?: string;
  author_id?: string;
  article?: { title?: string };
  attachments?: { media_keys?: string[] };
  entities?: { urls?: Link[] };
  note_tweet?: { entities?: { urls?: Link[] } };
};
type Media = {
  media_key?: string;
  type?: string;
  duration_ms?: number;
  width?: number;
  height?: number;
};
type Thread = {
  selectedId?: string;
  posts?: Post[];
  users?: { id?: string; username?: string }[];
  media?: Media[];
};

const HANDLE = /^[A-Za-z0-9_]{1,15}$/;
const ARTICLE = /^https?:\/\/(?:www\.)?(?:x|twitter)\.com\/(?:i|[A-Za-z0-9_]{1,15})\/article\//;
const str = (value: unknown) =>
  typeof value === 'string' && value.trim() ? value.trim() : undefined;
/** Contributed threads are any JSON, so a list may be anything; one bad save must not fail Home. */
const objects = <T extends object>(value: T[] | undefined): T[] =>
  Array.isArray(value) ? value.filter((entry) => entry && typeof entry === 'object') : [];
const positive = (value: unknown) => (typeof value === 'number' && value > 0 ? value : undefined);

/** The handle in an X address; `i` is X's own placeholder, not a person. */
function handleIn(url: unknown) {
  const found = str(url)?.match(
    /^https?:\/\/(?:www\.)?(?:x|twitter)\.com\/([A-Za-z0-9_]{1,15})(?:\/status\/\d+)?\/?$/
  )?.[1];
  return found && found.toLowerCase() !== 'i' ? found : undefined;
}

/** Drops links that only point at the post's own media or article and writes the rest out. */
function writtenOut(text: string, links: Link[], ownArticle: boolean) {
  let out = text;
  for (const link of links) {
    if (!str(link.url)) continue;
    const target = str(link.unwound_url) ?? str(link.expanded_url);
    // X can unwind an article's address to its own front page, so either address may name it.
    const isArticle = [link.expanded_url, link.unwound_url].some((to) => to && ARTICLE.test(to));
    const own = link.media_key || (ownArticle && isArticle);
    out = out.replaceAll(
      link.url!,
      own ? '' : (str(link.display_url) ?? target?.replace(/^https?:\/\/(www\.)?/, '') ?? link.url!)
    );
  }
  // Short links nothing explains say nothing to a reader; X puts them last.
  return (
    out
      .replace(/(?:\s*https?:\/\/t\.co\/\w+)+\s*$/, '')
      .replace(/ {2,}/g, ' ')
      .trim() || undefined
  );
}

const flat = (value: string) =>
  value
    .replace(/\s+/g, ' ')
    .replace(/[….]+$/, '')
    .trim()
    .toLowerCase();

export function postFacts(content: Record<string, unknown>): PostFacts {
  const thread = content.thread as Thread | undefined;
  const entry = (content.structuredData as { feedEntry?: Record<string, unknown> } | undefined)
    ?.feedEntry;
  const creator = content.creator as string | { name?: string; url?: string } | undefined;
  const creatorName = str(typeof creator === 'string' ? creator : creator?.name);
  const post = objects(thread?.posts).find((candidate) => candidate.id === thread?.selectedId);
  const username = str(
    objects(thread?.users).find((user) => user.id && user.id === post?.author_id)?.username
  );
  const handle =
    (username && HANDLE.test(username) ? username : undefined) ??
    (typeof creator === 'object' ? handleIn(creator?.url) : undefined) ??
    creatorName?.match(/\(@([A-Za-z0-9_]{1,15})\)\s*$/)?.[1] ??
    handleIn(entry?.url) ??
    handleIn(content.url);

  const title = str(content.title);
  const articleTitle = str(post?.article?.title);
  const words = str(post?.text);
  const text = words
    ? writtenOut(
        words,
        [...objects(post?.entities?.urls), ...objects(post?.note_tweet?.entities?.urls)],
        !!articleTitle
      )
    : writtenOut(str(entry?.text) ?? str(content.description) ?? title ?? '', [], false);
  // A title that is not how the words start is a long-form post's headline; one that is an
  // address, or only a short link, is not a title at all.
  const storedHeadline =
    title && !/^https?:\/\/\S+$/.test(title) && !post && text
      ? flat(text).startsWith(flat(title).slice(0, 40))
        ? undefined
        : title
      : undefined;
  const headline = storedHeadline ?? (text ? undefined : articleTitle);

  const thumbnail = str(content.thumbnail);
  const pictured =
    thumbnail && thumbnail !== content.creatorImageUrl && !thumbnail.includes('/profile_images/');
  const keys = post?.attachments?.media_keys;
  const media = objects(thread?.media).find(
    (value) => value.media_key && Array.isArray(keys) && keys.includes(value.media_key)
  );
  const seconds = positive(content.durationSeconds);
  const shown: PostFacts['media'] = !pictured
    ? undefined
    : post
      ? media && {
          kind: media.type === 'photo' ? 'photo' : 'video',
          ...(media.type !== 'photo' && positive(media.duration_ms)
            ? { durationSeconds: Math.round(media.duration_ms! / 1000) }
            : {}),
          ...(positive(media.width) && positive(media.height)
            ? { width: media.width, height: media.height }
            : {}),
        }
      : seconds
        ? { kind: 'video', durationSeconds: seconds }
        : // An article's cover repeats its headline.
          headline
          ? undefined
          : { kind: 'photo' };
  return {
    ...(handle ? { handle } : {}),
    ...(text ? { text } : {}),
    ...(headline ? { headline } : {}),
    ...(articleTitle && !headline ? { article: articleTitle } : {}),
    ...(shown ? { media: shown } : {}),
  };
}

const isPost = (type: unknown) => type === 'post' || type === 'thread';

/** Items read with `POST_FIELDS`, as a list returns them: facts in, large fields out. */
export function withPostFacts(item: Item): Item {
  const { thread, structuredData, ...rest } = item.content as Record<string, unknown>;
  const content = isPost(rest.type)
    ? { ...rest, post: postFacts({ ...rest, thread, structuredData }) }
    : rest;
  return { ...item, content: content as Item['content'] };
}

export { isPost };

import type { RemoteItem } from './live-api';

export type BookmarkKind = 'video' | 'podcast' | 'article' | 'post' | 'book';

export function kindOf(type: string): BookmarkKind {
  if (type === 'video') return 'video';
  if (type === 'podcast_episode' || type === 'show') return 'podcast';
  if (['post', 'thread', 'account'].includes(type)) return 'post';
  if (type === 'book') return 'book';
  return 'article';
}

export function hostOf(url: string) {
  try {
    return new URL(url).hostname.replace(/^www\./, '');
  } catch {
    return '';
  }
}

/** The page colour when a picture has no colour of its own, or cannot be read. */
export const NEUTRAL_TINT = '#141416';

function hslToHex(h: number, s: number, l: number) {
  const a = s * Math.min(l, 1 - l);
  const channel = (n: number) => {
    const k = (n + h * 12) % 12;
    const value = l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1));
    return Math.round(value * 255)
      .toString(16)
      .padStart(2, '0');
  };
  return `#${channel(0)}${channel(8)}${channel(4)}`.toUpperCase();
}

/**
 * The page colour for a picture, from its RGBA pixels: the commonest hue among the pixels that
 * have one, darkened so white text reads on it. A picture that is mostly black, white or grey
 * (under 8% coloured pixels) gives the neutral near-black instead.
 */
export function tintFromPixels(data: ArrayLike<number>): string {
  const buckets = new Map<number, { count: number; x: number; y: number; s: number }>();
  let coloured = 0;
  const total = Math.floor(data.length / 4);
  for (let i = 0; i < total * 4; i += 4) {
    if (data[i + 3]! < 128) continue;
    const r = data[i]! / 255,
      g = data[i + 1]! / 255,
      b = data[i + 2]! / 255;
    const max = Math.max(r, g, b),
      min = Math.min(r, g, b);
    const l = (max + min) / 2;
    const d = max - min;
    if (d === 0) continue;
    const s = d / (1 - Math.abs(2 * l - 1));
    if (s <= 0.25 || l <= 0.12 || l >= 0.9) continue;
    let h = max === r ? ((g - b) / d) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
    h = (h / 6 + 1) % 1;
    coloured++;
    const key = Math.round(h * 24) % 24;
    const bucket = buckets.get(key) ?? { count: 0, x: 0, y: 0, s: 0 };
    bucket.count++;
    // Hues are averaged as angles so reds either side of zero do not cancel out.
    bucket.x += Math.cos(h * 2 * Math.PI);
    bucket.y += Math.sin(h * 2 * Math.PI);
    bucket.s += s;
    buckets.set(key, bucket);
  }
  if (!total || coloured < total * 0.08) return NEUTRAL_TINT;
  const best = [...buckets.values()].sort((a, b) => b.count - a.count)[0]!;
  const hue = (Math.atan2(best.y, best.x) / (2 * Math.PI) + 1) % 1;
  return hslToHex(hue, Math.min(0.55, best.s / best.count), 0.22);
}

/** "1 hr 14 min", "57 min". */
export function lengthLabel(seconds?: number) {
  if (!seconds || seconds <= 0) return undefined;
  const minutes = Math.max(1, Math.round(seconds / 60));
  const hours = Math.floor(minutes / 60);
  return hours ? `${hours} hr${minutes % 60 ? ` ${minutes % 60} min` : ''}` : `${minutes} min`;
}

/** "4:04", "1:01:40". */
export function chapterStamp(seconds: number) {
  const s = Math.max(0, Math.floor(seconds));
  const h = Math.floor(s / 3600),
    m = Math.floor((s % 3600) / 60),
    rest = String(s % 60).padStart(2, '0');
  return h ? `${h}:${String(m).padStart(2, '0')}:${rest}` : `${m}:${rest}`;
}

/** A YouTube link that starts at the chapter; other services cannot be opened part-way. */
export function chapterUrl(url: string, platform: string, seconds: number) {
  if (platform !== 'youtube') return undefined;
  try {
    const link = new URL(url);
    link.searchParams.set('t', `${Math.max(0, Math.floor(seconds))}s`);
    return link.toString();
  } catch {
    return undefined;
  }
}

export function dayLabel(iso?: string | null, now = new Date()) {
  if (!iso) return undefined;
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return undefined;
  return date.toLocaleDateString('en-GB', {
    day: 'numeric',
    month: 'short',
    ...(date.getFullYear() === now.getFullYear() ? {} : { year: 'numeric' }),
  });
}

const services: Record<string, string> = {
  youtube: 'YouTube',
  spotify: 'Spotify',
  x: 'X',
  substack: 'Substack',
};

/**
 * Where the main button opens, for screen readers: "Open in YouTube" for a service with a name,
 * "Open example.com" for any other site. The button itself reads only "Open" beside the
 * platform's mark (`sourceMark`), as the native page does since 2026-12-04.
 */
export function actionLabel(platform: string, url: string) {
  const service = services[platform];
  if (service) return `Open in ${service}`;
  const host = hostOf(url);
  return host ? `Open ${host}` : 'Open';
}

/** The main button's one word; its mark says where it opens. */
export const OPEN_TITLE = 'Open';

export type SourceMark =
  | 'youtube'
  | 'spotify'
  | 'x'
  | 'substack'
  | 'apple-podcasts'
  | 'overcast'
  | 'pocket-casts'
  | 'web';

/**
 * The platform's mark beside the main button's "Open": YouTube, Spotify, X and Substack have
 * their own marks; Apple Podcasts, Overcast and Pocket Casts get a symbol; any other site a
 * compass. Known by the item's platform, else by its link's host (as the native page).
 */
export function sourceMark(platform: string, url: string): SourceMark {
  if (platform === 'youtube' || platform === 'spotify' || platform === 'x') return platform;
  if (platform === 'substack') return 'substack';
  const host = hostOf(url).toLowerCase();
  const on = (domain: string) => host === domain || host.endsWith('.' + domain);
  if (on('youtube.com') || host === 'youtu.be') return 'youtube';
  if (on('spotify.com')) return 'spotify';
  if (['x.com', 'twitter.com', 'mobile.twitter.com'].includes(host)) return 'x';
  if (on('substack.com')) return 'substack';
  if (host === 'podcasts.apple.com') return 'apple-podcasts';
  if (host === 'overcast.fm') return 'overcast';
  if (host === 'pca.st' || host === 'pocketcasts.com') return 'pocket-casts';
  return 'web';
}

/** The hero's description: `short` cut to two lines, `full` (when longer) shown on MORE. */
export type HeroDescription = { short: string; full?: string; isSummary: boolean };

/**
 * The description under the hero's buttons, from one source so the page never says the same
 * thing twice: the creator's description prose when there is some, else Zine's summary.
 */
export function heroDescription(about: string, fullDescription?: string, summary?: string) {
  if (about) return { short: about, full: fullDescription, isSummary: false } as HeroDescription;
  if (summary) return { short: summary, isSummary: true } as HeroDescription;
  return undefined;
}

export type PageSection =
  | 'chapters'
  | 'siblings'
  | 'links'
  | 'glance'
  | 'topics'
  | 'people'
  | 'siblingCards'
  | 'books'
  | 'cameFrom'
  | 'booksBeside'
  | 'notes';

/**
 * Which parts sit beside the hero (below it on a narrow page) and which on the full-width band
 * below, in order. Beside: chapters when the item has them, else more from the creator; with
 * neither list, the glance and topics move up beside the hero, and with none of those the side
 * is empty. Band: people, "More from" as cards when chapters took the list, the description's
 * links (never beside the hero: Erik asked for them underneath, 2026-12-04), the glance, topics,
 * and your notes last. There are no small facts (how it arrived, when it was saved): Erik had
 * them taken off the page the same day.
 */
export function pageSections(page: {
  chapters: boolean;
  siblings: boolean;
  links: boolean;
  glance: boolean;
  topics: boolean;
  mentions: boolean;
  /** The save names books: beside an article or a post they lead, elsewhere the band does. */
  books?: 'side' | 'band' | false;
  /** On a book: the saves it came up in, and the others named there. */
  cameFrom?: boolean;
  booksBeside?: boolean;
}) {
  const side: PageSection[] = [];
  if (page.cameFrom) side.push('cameFrom');
  if (page.books === 'side') side.push('books');
  if (page.chapters) side.push('chapters');
  else if (page.siblings) side.push('siblings');
  if (!page.chapters && !page.siblings) {
    if (page.glance) side.push('glance');
    if (page.topics) side.push('topics');
  }
  const band: PageSection[] = [];
  if (page.booksBeside) band.push('booksBeside');
  if (page.books === 'band') band.push('books');
  if (page.mentions) band.push('people');
  if (page.chapters && page.siblings) band.push('siblingCards');
  if (page.links) band.push('links');
  if (page.glance && !side.includes('glance')) band.push('glance');
  if (page.topics && !side.includes('topics')) band.push('topics');
  band.push('notes');
  return { side, band };
}

/** Someone from the People tab, as `GET /v1/people?creator=&name=` gives them. */
export type KnownPerson = {
  id: string;
  name: string;
  imageUrl?: string | null;
  makes: { creator: string; role: string }[];
  links?: { handle: string }[];
};
/** Who an item is shown as being by, when that is not its creator line (`content.byline`). */
export type Byline = { kind: 'person' | 'site'; name: string; imageUrl?: string | null };
/** The name and picture under the title: the byline, else the item's own creator. */
export function shownByline(
  byline: Byline | null | undefined,
  creator: string | undefined,
  avatar: string | undefined
): { name: string; imageUrl?: string; isIcon?: boolean } | undefined {
  if (!byline) return creator ? { name: creator, imageUrl: avatar } : undefined;
  return {
    name: byline.name,
    imageUrl: byline.imageUrl ?? undefined,
    isIcon: byline.kind === 'site',
  };
}
export type Mention = {
  name: string;
  initials: string;
  role: string;
  isCreator: boolean;
  /** Known from the People tab: their photo, and what opens when they are tapped. */
  personId?: string;
  imageUrl?: string;
  /** The show or channel the person makes, which opens their saves. */
  opens?: string;
};

const sameName = (a: string, b: string) =>
  a.localeCompare(b, undefined, { sensitivity: 'base' }) === 0;

/**
 * A name as the API joins people by it: letters and digits only, case, accents and titles
 * ("Dr.") ignored (`normName` in `apps/api/src/people-derive.ts`).
 */
export function nameKey(name: string) {
  return name
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/\b(dr|prof|mr|mrs|ms|sir)\b\.?/g, ' ')
    .replace(/[^a-z0-9]/g, '');
}

/** `nameKey` with middle initials and quoted nicknames set aside: "Robert C. Martin" is "Robert Martin". */
export function joinKey(name: string) {
  const unquoted = name.replace(/["“”][^"“”]+["“”]|(^|\s)['‘’][^'‘’]+['‘’](?=\s|$)/g, ' ');
  const words = unquoted.split(/\s+/).map(nameKey).filter(Boolean);
  const kept = words.filter((word, i) => i === 0 || i === words.length - 1 || word.length > 1);
  return kept.length >= 2 ? kept.join('') : nameKey(name);
}

const handleSuffixes = ['tweets', 'gram', 'official', 'ig', 'hq', 'tv', 'yt', 'pod', 'x'];

/**
 * The People tab's person a name stands for, matched as the API joins people: the same name, the
 * same name but for middle initials and nicknames, or their social handle run together.
 */
export function knownPerson(known: KnownPerson[], name: string) {
  const key = nameKey(name);
  if (!key) return undefined;
  const exact = known.find((person) => nameKey(person.name) === key);
  if (exact) return exact;
  const joined = joinKey(name);
  const loose = known.find((person) => joinKey(person.name) === joined);
  if (loose || key.length < 6) return loose;
  const forms = new Set([
    key,
    'real' + key,
    'the' + key,
    'its' + key,
    ...handleSuffixes.map((suffix) => key + suffix),
  ]);
  return known.find((person) =>
    (person.links ?? []).some((link) =>
      forms.has(link.handle.toLowerCase().replace(/[^a-z0-9]/g, ''))
    )
  );
}

const creatorRole = (kind: BookmarkKind) =>
  ({ podcast: 'Host', video: 'Creator', article: 'Author', post: 'Author', book: 'Author' })[kind];
const https = (url: string | null | undefined) =>
  url && url.startsWith('https://') ? url : undefined;

/**
 * The people and things mentioned, as on the iPhone (14 Dec 2026). The item's hosts and owners
 * lead: the people who make the creator when the item does not name them, then anyone the item
 * names who is its creator or makes it, then everyone else, people before things. Anyone known
 * from the People tab shows their photo and opens their saves; one person shows once, however
 * many spellings the item gives them. Each has the line under its circle: Host, Creator or
 * Author for those who make it, "Mentioned" for other people, a thing by its kind ("Company").
 */
export function mentions(
  entities: { name: string; kind?: string }[],
  creator: string | undefined,
  kind: BookmarkKind,
  known: KnownPerson[] = [],
  /** The people the creator line names, when it names several. */
  authors: string[] = []
): Mention[] {
  const isPerson = (entity: { kind?: string }) => entity.kind?.trim().toLowerCase() === 'person';
  const ordered = [...entities.filter(isPerson), ...entities.filter((entity) => !isPerson(entity))];
  const makes = (person: KnownPerson) =>
    creator ? person.makes.find((make) => make.creator === creator) : undefined;
  const named = new Set(
    entities
      .filter(isPerson)
      .map((entity) => knownPerson(known, entity.name)?.id)
      .filter(Boolean)
  );
  const leading = known
    .filter((person) => makes(person) && !named.has(person.id))
    .map((person) => {
      const make = makes(person)!;
      return {
        key: person.id,
        mention: {
          name: person.name,
          initials: initials(person.name),
          role: make.role === 'host' ? 'Host' : creatorRole(kind),
          // The item's one picture is none of several authors' in particular.
          isCreator: make.role !== 'host' && !authors.length,
          personId: person.id,
          imageUrl: https(person.imageUrl),
          opens: make.creator,
        },
      };
    });
  // Several authors have a circle each, also before the People tab answers, in the line's order.
  const authorAt = (name: string) => {
    const at = authors.findIndex((author) => !!joinKey(name) && joinKey(author) === joinKey(name));
    return at < 0 ? authors.length : at;
  };
  const shown = new Set(
    [...leading.map(({ mention }) => mention.name), ...ordered.filter(isPerson).map((e) => e.name)]
      .map(joinKey)
      .filter(Boolean)
  );
  const unnamed = authors
    .filter((name) => !shown.has(joinKey(name)))
    .map((name) => {
      const person = knownPerson(known, name);
      return {
        key: person?.id ?? `person:${nameKey(name)}`,
        mention: {
          name,
          initials: initials(name),
          role: creatorRole(kind),
          isCreator: false,
          personId: person?.id,
          imageUrl: https(person?.imageUrl),
          opens: person?.makes[0]?.creator,
        },
      };
    });
  const makers = [...leading, ...unnamed].sort(
    (a, b) => authorAt(a.mention.name) - authorAt(b.mention.name)
  );
  const first: { key: string; mention: Mention }[] = [];
  const rest: { key: string; mention: Mention }[] = [];
  for (const entity of ordered) {
    const person = isPerson(entity) ? knownPerson(known, entity.name) : undefined;
    const isCreator = isPerson(entity) && !!creator && sameName(creator, entity.name);
    const entityKind = entity.kind?.trim().toLowerCase();
    const words = entityKind?.replaceAll('_', ' ');
    let role = isPerson(entity)
      ? isCreator
        ? creatorRole(kind)
        : 'Mentioned'
      : words
        ? words[0]!.toUpperCase() + words.slice(1)
        : 'Mentioned';
    const make = !isCreator && person ? makes(person) : undefined;
    const isAuthor = isPerson(entity) && authorAt(entity.name) < authors.length;
    if (make) role = make.role === 'host' ? 'Host' : creatorRole(kind);
    else if (isAuthor) role = creatorRole(kind);
    const mention: Mention = {
      name: entity.name,
      initials: initials(entity.name),
      role,
      isCreator,
      personId: person?.id,
      imageUrl: https(person?.imageUrl),
      opens: make?.creator ?? person?.makes[0]?.creator,
    };
    const key =
      person?.id ??
      `${isPerson(entity) ? 'person' : role}:${nameKey(entity.name) || entity.name.toLowerCase()}`;
    (isCreator || make || isAuthor ? first : rest).push({ key, mention });
  }
  const seen = new Set<string>();
  return [...makers, ...first, ...rest]
    .filter((entry) => !seen.has(entry.key) && !!seen.add(entry.key))
    .map((entry) => entry.mention);
}

/** As on the iPhone: a podcast's people are its hosts and guests. */
export function mentionsHeading(people: number, things: number, kind?: BookmarkKind) {
  if (people && !things) return kind === 'podcast' ? 'Hosts & Guests' : 'People';
  if (things && !people) return 'Mentioned';
  return 'People & Mentions';
}

export function initials(name: string) {
  const words = name.trim().split(/\s+/).filter(Boolean);
  return ((words[0]?.[0] ?? '') + (words.length > 1 ? words.at(-1)![0] : '')).toUpperCase();
}

const urlPattern = /https?:\/\/[^\s<>"')\]]+/g;
const stampLine = /^\(?\d{1,2}:\d{2}(?::\d{2})?\)?\s/;
const sectionLine = /^(chapters?|timestamps?|links?\b|subscribe\b|follow\b|hosts?\b|sponsors?\b)/i;

/**
 * The part of a description that reads as prose: everything before the first chapter list,
 * heading such as "CHAPTERS" or "LINKS", or line that is only a link.
 */
export function aboutText(description?: string) {
  if (!description) return '';
  const kept: string[] = [];
  for (const line of description.split('\n')) {
    const text = line.trim();
    if (stampLine.test(text) || sectionLine.test(text) || /^https?:\/\/\S+$/.test(text)) break;
    kept.push(line);
  }
  return kept.join('\n').trim() || description.trim();
}

export type EpisodeLink = { label: string; url: string; host: string };

/**
 * Links a description names, one per line ("Replit https://replit.com"), in order. A line with
 * several links, or with no words before its link, is somebody's social list rather than
 * something from the episode, so it is skipped.
 */
export function episodeLinks(description?: string): EpisodeLink[] {
  if (!description) return [];
  const seen = new Set<string>();
  const links: EpisodeLink[] = [];
  for (const line of description.split('\n')) {
    const found = line.match(urlPattern);
    if (found?.length !== 1) continue;
    const url = found[0].replace(/[.,;:!?]+$/, '');
    const label = line
      .slice(0, line.indexOf(found[0]))
      .replace(/[\s:–—|-]+$/, '')
      .replace(/^[\s•*–—-]+/, '')
      .trim();
    const host = hostOf(url);
    if (!label || label.length > 80 || !host || seen.has(url)) continue;
    seen.add(url);
    links.push({ label, url, host });
  }
  return links;
}

export type SiblingGroup = { key: 'saved' | 'feed' | 'finished'; items: RemoteItem[] };

/**
 * "More from this show", in order: saves you have not finished, then what is waiting in your
 * feed, then what you have finished. `cap` limits the first group so the feed shows without
 * expanding; `total` is how many rows the short list holds. Without limits it returns everything.
 */
export function orderSiblings(
  lists: { saved: RemoteItem[]; feed: RemoteItem[]; finished: RemoteItem[] },
  currentId: string,
  limits?: { cap: number; total: number }
): SiblingGroup[] {
  const used = new Set<string>([currentId]);
  const urls = new Set<string>();
  const take = (items: RemoteItem[], max: number) => {
    const taken: RemoteItem[] = [];
    for (const item of items) {
      if (taken.length >= max) break;
      if (used.has(item.id) || urls.has(item.content.url)) continue;
      used.add(item.id);
      urls.add(item.content.url);
      taken.push(item);
    }
    return taken;
  };
  let room = limits?.total ?? Infinity;
  const groups: SiblingGroup[] = [];
  for (const key of ['saved', 'feed', 'finished'] as const) {
    const max = key === 'saved' ? Math.min(room, limits?.cap ?? Infinity) : room;
    const items = take(lists[key], max);
    room -= items.length;
    if (items.length) groups.push({ key, items });
  }
  return groups;
}

export type PostPicture = { url: string; width?: number; height?: number };
export type PostView = {
  id: string;
  name?: string;
  handle?: string;
  avatar?: string;
  at?: string;
  /** Set when the post is a long-form article: its headline, with `text` as its opening lines. */
  headline?: string;
  text: string;
  pictures: PostPicture[];
};

const decode = (text: string) =>
  text.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');

/**
 * A post's words as written, with the escapes X stores undone. Short links are kept: without
 * the post's stored entities there is no telling a link to its own media from one that leads
 * somewhere, and dropping the second kind loses where the post points.
 */
export function postText(text: string) {
  return decode(text).trim();
}

/** "Addy Osmani (@addyosmani)" → name and handle; a profile address also gives the handle. */
export function splitCreator(creator?: string, profileUrl?: string) {
  const match = /^(.*?)\s*\(@(\w{1,15})\)\s*$/.exec(creator ?? '');
  const fromUrl = /^https:\/\/(?:www\.)?(?:x|twitter)\.com\/(\w{1,15})\/?$/.exec(
    profileUrl ?? ''
  )?.[1];
  const handle = match?.[2] ?? fromUrl;
  return { name: (match?.[1] ?? creator)?.trim() || undefined, handle: handle && '@' + handle };
}

/**
 * The post Zine stored with the item itself. A plain post's title is only its first words again,
 * so it shows as text alone; a title that is not how the text starts is a long-form post's
 * headline, and the stored text is its opening lines.
 */
export function storedPost(content: RemoteItem['content'], id: string): PostView {
  const creator = typeof content.creator === 'string' ? content.creator : content.creator?.name;
  const profile =
    typeof content.creator === 'object' ? (content.creator as { url?: string }).url : undefined;
  const { name, handle } = splitCreator(creator, profile ?? content.source?.url);
  const title = content.title?.trim() ?? '';
  const text = postText(content.description ?? '');
  const flat = (value: string) =>
    value
      .replace(/\s+/g, ' ')
      .replace(/[….]+$/, '')
      .toLowerCase();
  const repeats = !title || !text || flat(text).startsWith(flat(title).slice(0, 40));
  return {
    id,
    name,
    handle,
    avatar: content.creatorImageUrl?.startsWith('https://') ? content.creatorImageUrl : undefined,
    at: content.publishedAt,
    headline: repeats ? undefined : title,
    text: text || title,
    // Some posts were stored with the author's avatar as their picture; that is not the post's.
    pictures:
      content.thumbnail?.startsWith('https://') &&
      content.thumbnail !== content.creatorImageUrl &&
      !content.thumbnail.includes('/profile_images/')
        ? [{ url: content.thumbnail }]
        : [],
  };
}

type RawPost = {
  id: string;
  text?: string;
  author_id?: string;
  created_at?: string;
  attachments?: { media_keys?: string[] };
  entities?: { urls?: { url: string; expanded_url?: string; media_key?: string }[] };
  referenced_tweets?: { id: string; type: string }[];
};
export type RawThread = {
  selectedId?: string;
  posts?: RawPost[];
  users?: { id: string; name?: string; username?: string; profile_image_url?: string }[];
  media?: {
    media_key: string;
    type?: string;
    url?: string;
    preview_image_url?: string;
    width?: number;
    height?: number;
  }[];
};

/**
 * The saved post and the posts it replies to, oldest first, from the conversation Zine keeps
 * for some posts. Short links are written out in full, except the one to a post's own media.
 * Returns nothing when the conversation does not hold the saved post.
 */
export function threadPosts(thread: RawThread | undefined): PostView[] {
  const posts = new Map((thread?.posts ?? []).map((post) => [post.id, post]));
  const users = new Map((thread?.users ?? []).map((user) => [user.id, user]));
  const media = new Map((thread?.media ?? []).map((entry) => [entry.media_key, entry]));
  const chain: RawPost[] = [];
  const seen = new Set<string>();
  let next = thread?.selectedId ? posts.get(thread.selectedId) : undefined;
  while (next && !seen.has(next.id)) {
    seen.add(next.id);
    chain.unshift(next);
    const parent = next.referenced_tweets?.find((entry) => entry.type === 'replied_to')?.id;
    next = parent ? posts.get(parent) : undefined;
  }
  return chain.map((post) => {
    const user = post.author_id ? users.get(post.author_id) : undefined;
    let text = post.text ?? '';
    for (const link of post.entities?.urls ?? [])
      text = text.replaceAll(link.url, link.media_key ? '' : (link.expanded_url ?? link.url));
    return {
      id: post.id,
      name: user?.name,
      handle: user?.username && '@' + user.username,
      // The stored avatar is the 48px one; the same address without the suffix is full size.
      avatar: user?.profile_image_url?.startsWith('https://')
        ? user.profile_image_url.replace('_normal.', '_200x200.')
        : undefined,
      at: post.created_at,
      text: postText(text),
      pictures: (post.attachments?.media_keys ?? []).flatMap((key) => {
        const entry = media.get(key);
        const url = entry?.url ?? entry?.preview_image_url;
        return url?.startsWith('https://')
          ? [{ url, width: entry?.width, height: entry?.height }]
          : [];
      }),
    };
  });
}

export type TextPart = { text: string; href?: string };

/** A post's text split so its links and @mentions can be drawn as links. */
export function linkParts(text: string): TextPart[] {
  const parts: TextPart[] = [];
  const pattern = /https?:\/\/[^\s<>"')\]]+|(?<![\w@])@\w{1,15}/g;
  let last = 0;
  for (const match of text.matchAll(pattern)) {
    let found = match[0];
    if (!found.startsWith('@')) found = found.replace(/[.,;:!?]+$/, '');
    if (match.index > last) parts.push({ text: text.slice(last, match.index) });
    parts.push(
      found.startsWith('@')
        ? { text: found, href: 'https://x.com/' + found.slice(1) }
        : { text: found.replace(/^https?:\/\/(www\.)?/, '').replace(/\/$/, ''), href: found }
    );
    last = match.index + found.length;
  }
  if (last < text.length) parts.push({ text: text.slice(last) });
  return parts;
}

/** Where the choice to colour bookmark pages from the creator's avatar is kept. */
export const pageColourKey = 'zine-next-web-page-colour';

/** Off unless it has been turned on: Erik is trying the page without its colour (2026-12-02). */
export function readPageColour(storage?: Pick<Storage, 'getItem'>): boolean {
  try {
    return (storage ?? localStorage).getItem(pageColourKey) === 'on';
  } catch {
    return false;
  }
}

export function writePageColour(on: boolean, storage?: Pick<Storage, 'setItem'>) {
  try {
    (storage ?? localStorage).setItem(pageColourKey, on ? 'on' : 'off');
  } catch {
    // Best effort: the choice still holds for this visit.
  }
}

/** Whether an item's bookmark shows filled: saved, and not put away in the archive. */
export const isBookmarked = (item: Pick<RemoteItem, 'status' | 'archived'>) =>
  item.status === 'saved' && !item.archived;

/**
 * The change that turns an item's bookmark on or off, or null when it is already there. On saves
 * an inbox item, or brings a save back from the archive. Off archives a save: the API has no way
 * to un-save one, and archiving is the step that can be undone.
 */
export function bookmarkChange(
  item: Pick<RemoteItem, 'status' | 'archived'>,
  on: boolean
): { status: 'saved' } | { archived: boolean } | null {
  if (on === isBookmarked(item)) return null;
  if (on) return item.status === 'saved' ? { archived: false } : { status: 'saved' };
  return item.status === 'saved' ? { archived: true } : null;
}

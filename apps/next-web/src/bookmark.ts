import type { RemoteItem } from './live-api';

export type BookmarkKind = 'video' | 'podcast' | 'article' | 'post';

export function kindOf(type: string): BookmarkKind {
  if (type === 'video') return 'video';
  if (type === 'podcast_episode' || type === 'show') return 'podcast';
  if (['post', 'thread', 'account'].includes(type)) return 'post';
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

/** What the main button says: the verb for the kind, and where it opens. */
export function actionLabel(kind: BookmarkKind, platform: string, url: string) {
  const verb = { video: 'Watch', podcast: 'Listen', article: 'Read', post: 'Open' }[kind];
  const place = services[platform] ?? hostOf(url);
  return place ? `${verb} on ${place}` : verb;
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

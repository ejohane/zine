import { itemImageUrl } from './image-proxy';

/**
 * `zine_recently_opened`: what a Home Screen widget draws, in one small call. Every key is
 * always present (null when unknown), titles are whole, and links stay on two fixed Zine
 * hosts: the item permalink is the app's universal link (`/item/*` in the web worker's
 * apple-app-site-association) and the thumbnail is the record-scoped image proxy, which
 * needs no token and serves the bytes itself instead of redirecting to the source.
 */
export const ITEM_LINK_ORIGIN = 'https://myzine.app';
export const IMAGE_ORIGIN = 'https://api-next.myzine.app';

const PLATFORM_NAMES: Record<string, string> = {
  youtube: 'YouTube',
  spotify: 'Spotify',
  overcast: 'Overcast',
  castro: 'Castro',
  x: 'X',
  substack: 'Substack',
};

type OpenedItem = {
  id: string;
  archived: boolean;
  savedAt: string | null;
  createdAt: string;
  openedAt: string;
  content: Record<string, unknown> & { url: string; platform: string; type: string };
  progress: {
    position: number | null;
    unit: string | null;
    completedAt: string | null;
  };
};

export type RecentlyOpenedRow = {
  id: string;
  title: string;
  creator: string | null;
  type: string;
  source: string | null;
  url: string;
  sourceUrl: string | null;
  imageUrl: string | null;
  lastOpenedAt: string;
  savedAt: string | null;
  progress: number | null;
  durationSeconds: number | null;
  readingMinutes: number | null;
  finished: boolean;
};

const text = (value: unknown) =>
  typeof value === 'string' && value.trim() ? value.replace(/\s+/g, ' ').trim() : null;

function creatorName(content: OpenedItem['content']) {
  const { creator, source } = content;
  if (creator && typeof creator === 'object' && 'name' in creator)
    return text((creator as { name: unknown }).name);
  return (
    text(creator) ??
    (source && typeof source === 'object' && 'name' in source
      ? text((source as { name: unknown }).name)
      : null)
  );
}

function hostName(url: unknown) {
  try {
    return typeof url === 'string' ? new URL(url).hostname.replace(/^www\./, '') || null : null;
  } catch {
    return null;
  }
}

function webUrl(url: unknown) {
  try {
    return typeof url === 'string' && ['http:', 'https:'].includes(new URL(url).protocol)
      ? url
      : null;
  } catch {
    return null;
  }
}

const positive = (value: unknown) =>
  typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : null;

function share(item: OpenedItem, duration: number | null) {
  const { position, unit, completedAt } = item.progress;
  if (completedAt) return 1;
  if (typeof position !== 'number' || !Number.isFinite(position)) return null;
  const fraction =
    unit === 'fraction' ? position : unit === 'seconds' && duration ? position / duration : null;
  return fraction === null ? null : Math.round(Math.min(1, Math.max(0, fraction)) * 1000) / 1000;
}

export async function recentlyOpenedRow(item: OpenedItem): Promise<RecentlyOpenedRow> {
  const { content } = item;
  const durationSeconds = positive(content.durationSeconds);
  const thumbnail = webUrl(content.thumbnail);
  return {
    id: item.id,
    title: text(content.title) ?? hostName(content.url) ?? item.id,
    creator: creatorName(content),
    type: content.type,
    source: PLATFORM_NAMES[content.platform] ?? hostName(content.url),
    url: `${ITEM_LINK_ORIGIN}/item/${item.id}`,
    sourceUrl: webUrl(content.url),
    imageUrl: thumbnail ? await itemImageUrl(IMAGE_ORIGIN, item.id, 'thumbnail', thumbnail) : null,
    lastOpenedAt: item.openedAt,
    savedAt: item.savedAt ?? item.createdAt,
    progress: share(item, durationSeconds),
    durationSeconds: durationSeconds === null ? null : Math.round(durationSeconds),
    readingMinutes: positive(content.readMinutes),
    finished: !!item.progress.completedAt,
  };
}

/** Asks for one more than `limit` so `more` is exact. */
export async function recentlyOpenedResult(items: OpenedItem[], limit: number, at = new Date()) {
  return {
    at: at.toISOString(),
    items: await Promise.all(items.slice(0, limit).map(recentlyOpenedRow)),
    more: items.length > limit,
  };
}

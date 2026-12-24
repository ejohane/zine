// Books, as on the iPhone (`Core/NextAPI/NextBooks.swift`, `apps/api/docs/books.md`): an ordinary
// save whose bookmark and progress together say where it is on the way to being read.
import { isBookmarked } from './bookmark';
import type { API, Page, RemoteItem } from './live-api';

export const readingStates = ['want', 'reading', 'read'] as const;
export type ReadingState = (typeof readingStates)[number];
export const readingTitle: Record<ReadingState, string> = {
  want: 'Want to read',
  reading: 'Reading',
  read: 'Read',
};

/** A book of the catalogue, and where it is in your library. */
export type Book = {
  id: string;
  title: string;
  author?: string | null;
  cover?: string | null;
  itemId: string | null;
  state: ReadingState | null;
};
export type BookSource = {
  itemId: string;
  title: string | null;
  creator: string | null;
  type: string;
  platform: string | null;
};
export type ItemBooks = {
  status: string;
  books: Book[];
  from: BookSource[];
  /** A book's audiobook on Spotify, when there is one. */
  audiobook?: string | null;
};

type Progress = RemoteItem['progress'];
export const isStarted = (progress: Progress) =>
  !!progress.startedAt || (progress.position ?? 0) > 0;
export const progressState = (progress: Progress): ReadingState =>
  progress.completedAt ? 'read' : isStarted(progress) ? 'reading' : 'want';
/** A kept book's state; null for one that is not saved, or was put away. */
export const readingState = (
  item: Pick<RemoteItem, 'status' | 'archived' | 'progress'>
): ReadingState | null => (isBookmarked(item) ? progressState(item.progress) : null);

/** Where a tap on one stop goes: there, or from the stop it is at one step back. */
export function tapState(
  current: ReadingState | null,
  stop: ReadingState,
  wasStarted: boolean
): ReadingState | null {
  if (current !== stop) return stop;
  if (stop === 'want') return null;
  return stop === 'read' && wasStarted ? 'reading' : 'want';
}
/** The progress change that puts a saved book in a state. */
export const progressChange = (state: ReadingState) =>
  state === 'read' ? { completed: true } : { started: state === 'reading', completed: false };

const day = (iso?: string | null) => {
  if (!iso) return undefined;
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return undefined;
  return date.toLocaleDateString('en-GB', {
    day: 'numeric',
    month: 'short',
    ...(date.getFullYear() === new Date().getFullYear() ? {} : { year: 'numeric' }),
  });
};
/** "Reading since 2 Dec", "Read 14 Aug"; nothing for one waiting to be read. */
export function when(state: ReadingState | null, progress: Progress) {
  const at =
    state === 'reading'
      ? day(progress.startedAt)
      : state === 'read'
        ? day(progress.completedAt)
        : undefined;
  return at && (state === 'reading' ? `Reading since ${at}` : `Read ${at}`);
}
/** A title without its subtitle, for under a cover. */
export function shortTitle(title: string) {
  const head = title.split(': ')[0]!.trim();
  return head.length >= 3 ? head : title;
}

export type BookLists = {
  reading: RemoteItem[];
  want: RemoteItem[];
  read: RemoteItem[];
  years: { year: number; items: RemoteItem[] }[];
};
/** Your books in their three lists, each by its own date, newest first. */
export function bookLists(items: RemoteItem[]): BookLists {
  const books = [...new Map(items.map((item) => [item.id, item])).values()];
  const list = (state: ReadingState, at: (item: RemoteItem) => string | null | undefined) =>
    books
      .filter((item) => item.content.type === 'book' && readingState(item) === state)
      .sort((a, b) => (at(b) ?? '').localeCompare(at(a) ?? ''));
  const read = list('read', (item) => item.progress.completedAt);
  const years: BookLists['years'] = [];
  for (const item of read) {
    const year = new Date(item.progress.completedAt!).getFullYear();
    if (years.at(-1)?.year === year) years.at(-1)!.items.push(item);
    else years.push({ year, items: [item] });
  }
  return {
    reading: list('reading', (item) => item.progress.startedAt ?? item.savedAt),
    want: list('want', (item) => item.savedAt),
    read,
    years,
  };
}

/** Every book not put away. */
export async function readBooks(api: API): Promise<RemoteItem[]> {
  const items: RemoteItem[] = [];
  for (const completed of ['false', 'true']) {
    let cursor: string | null = null;
    do {
      const params = new URLSearchParams({
        type: 'book',
        archived: 'false',
        completed,
        limit: '100',
      });
      if (cursor) params.set('cursor', cursor);
      const page: Page = await api.request<Page>('GET', '/v1/items?' + params);
      items.push(...page.items);
      cursor = page.nextCursor;
    } while (cursor && items.length < 1000);
  }
  return items;
}
export const itemBooks = (api: API, id: string) =>
  api.request<ItemBooks>('GET', '/v1/items/' + encodeURIComponent(id) + '/books');
export const saveBook = (api: API, bookId: string, state: ReadingState, fromItemId?: string) =>
  api.request<{ itemId: string; state: ReadingState }>('POST', '/v1/books', {
    bookId,
    state,
    ...(fromItemId ? { fromItemId } : {}),
  });

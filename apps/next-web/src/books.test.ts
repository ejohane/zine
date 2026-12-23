import { describe, expect, test } from 'bun:test';
import { pageSections } from './bookmark';
import {
  bookLists,
  progressChange,
  readingState,
  shortTitle,
  tapState,
  type ReadingState,
} from './books';
import type { RemoteItem } from './live-api';

const book = (
  id: string,
  over: Partial<RemoteItem> & { at?: Partial<RemoteItem['progress']> } = {}
) =>
  ({
    id,
    status: 'saved',
    archived: false,
    savedAt: '2026-12-01T00:00:00Z',
    content: { type: 'book', url: 'https://books.example/' + id },
    ...over,
    progress: { position: null, unit: null, completedAt: null, startedAt: null, ...over.at },
  }) as RemoteItem;

describe('books', () => {
  test('a state is the bookmark and progress read together', () => {
    expect(readingState(book('a'))).toBe('want');
    expect(readingState(book('a', { at: { startedAt: '2026-12-02T00:00:00Z' } }))).toBe('reading');
    expect(readingState(book('a', { at: { completedAt: '2026-12-02T00:00:00Z' } }))).toBe('read');
    expect(readingState(book('a', { archived: true }))).toBeNull();
  });
  test('a tap moves to a stop, or one step back from it', () => {
    const cases: [ReadingState | null, ReadingState, boolean, ReadingState | null][] = [
      [null, 'want', false, 'want'],
      ['want', 'read', false, 'read'],
      ['want', 'want', false, null],
      ['reading', 'reading', true, 'want'],
      ['read', 'read', true, 'reading'],
      ['read', 'read', false, 'want'],
    ];
    for (const [from, stop, started, to] of cases) expect(tapState(from, stop, started)).toBe(to);
    expect(progressChange('read')).toEqual({ completed: true });
    expect(progressChange('want')).toEqual({ started: false, completed: false });
  });
  test('each list is in the order of its own dates, read ones by year', () => {
    const lists = bookLists([
      book('w1', { savedAt: '2026-11-01T00:00:00Z' }),
      book('w2'),
      book('w2'),
      book('r1', { at: { startedAt: '2026-11-14T00:00:00Z' } }),
      book('r2', { at: { startedAt: '2026-12-02T00:00:00Z' } }),
      book('d1', { at: { completedAt: '2025-06-05T00:00:00Z' } }),
      book('d2', { at: { completedAt: '2026-06-05T00:00:00Z' } }),
      book('gone', { archived: true }),
    ]);
    expect(lists.want.map((item) => item.id)).toEqual(['w2', 'w1']);
    expect(lists.reading.map((item) => item.id)).toEqual(['r2', 'r1']);
    expect(lists.years.map(({ year, items }) => [year, items.length])).toEqual([
      [2026, 1],
      [2025, 1],
    ]);
  });
  test('titles lose their subtitle under a cover', () => {
    expect(shortTitle('Billion Dollar Whale: The Man Who Fooled Wall Street')).toBe(
      'Billion Dollar Whale'
    );
    expect(shortTitle('It: A Novel')).toBe('It: A Novel');
  });
  test('books lead beside an article, go below a video, and a book says where it came up', () => {
    const none = {
      chapters: false,
      siblings: false,
      links: false,
      glance: false,
      topics: false,
      mentions: false,
    };
    expect(pageSections({ ...none, siblings: true, books: 'side' }).side).toEqual([
      'books',
      'siblings',
    ]);
    expect(pageSections({ ...none, chapters: true, books: 'band' })).toEqual({
      side: ['chapters'],
      band: ['books', 'notes'],
    });
    expect(pageSections({ ...none, topics: true, cameFrom: true, booksBeside: true })).toEqual({
      side: ['cameFrom', 'topics'],
      band: ['booksBeside', 'notes'],
    });
  });
});

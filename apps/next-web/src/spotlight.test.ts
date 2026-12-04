import { describe, expect, test } from 'bun:test';
import type { CardItem } from '@zine/next-ui';
import { inboxCards, missedCards, missedTitle, spotlightItems, toSpreads } from './spotlight';
import type { Home, HomeCard, RemoteItem } from './live-api';

const content = (thumbnail?: string) => ({
  url: 'https://example.test/a',
  platform: 'web',
  type: 'article',
  title: 'A title',
  ...(thumbnail ? { thumbnail } : {}),
});
const picture = 'https://example.test/p.jpg';

const saved = (id: string, more: Partial<RemoteItem> = {}, thumbnail?: string) =>
  ({
    id,
    status: 'saved',
    archived: false,
    savedAt: '2026-11-20T10:00:00Z',
    progress: { position: null, unit: null, completedAt: null },
    content: content(thumbnail),
    ...more,
  }) as unknown as RemoteItem;

const started = (id: string, thumbnail?: string): HomeCard => ({
  id,
  savedAt: '2026-11-20T10:00:00Z',
  progress: { position: 0.4, unit: 'fraction', completedAt: null },
  content: content(thumbnail),
});

const home = (cards: HomeCard[]): Home => ({
  editionId: null,
  generatedAt: null,
  sections: [
    { id: 'resume', kind: 'resume', title: 'Recently opened', cards },
    { id: 'recent', kind: 'recent', title: 'Just saved', cards: [started('z')] },
  ],
});

const ids = (items: CardItem[]) => items.map((item) => item.id);

describe('what Home shows', () => {
  test('started things lead, pictures first, then the open library without repeats', () => {
    const items = spotlightItems(
      home([started('a'), started('b', picture)]),
      [
        saved('c'),
        saved('a'),
        saved('d', { archived: true }),
        saved('e', { progress: { position: 1, unit: 'fraction', completedAt: '2026-11-21' } }),
        saved('f', { status: 'received' }),
      ],
      'Home'
    );
    expect(ids(items)).toEqual(['b', 'a', 'c']);
  });

  test('a format filter shows only the library; without Home the library stands alone', () => {
    const library = [saved('c'), saved('d')];
    expect(ids(spotlightItems(home([started('a')]), library, 'Articles'))).toEqual(['c', 'd']);
    expect(ids(spotlightItems(undefined, library, 'Home'))).toEqual(['c', 'd']);
  });

  test('the inbox rail takes only what is still waiting', () => {
    const waiting = inboxCards([
      saved('a', { status: 'received' }),
      saved('b'),
      saved('c', { status: 'received', archived: true }),
    ]);
    expect(ids(waiting)).toEqual(['a']);
  });

  test('something saved from the rail this visit keeps its place', () => {
    const inbox = [saved('a', { status: 'received' }), saved('b'), saved('c')];
    expect(ids(inboxCards(inbox, new Set(['b'])))).toEqual(['a', 'b']);
    const archived = [saved('a', { status: 'received' }), saved('b', { archived: true })];
    expect(ids(inboxCards(archived, new Map([['b', false]])))).toEqual(['a', 'b']);
  });
});

describe('the missed rail', () => {
  const old = (id: string): HomeCard => ({
    id,
    savedAt: '2026-05-01T10:00:00Z',
    progress: { position: null, unit: null, completedAt: null },
    content: content(),
  });
  const withMissed = (title: string, cards: HomeCard[]): Home => ({
    ...home([started('a')]),
    sections: [...home([started('a')]).sections, { id: 'missed', kind: 'missed', title, cards }],
  });

  test("takes the API's missed section in its order, with its title", () => {
    const value = withMissed('The ones that got away', [old('m3'), old('m1'), old('m2')]);
    expect(ids(missedCards(value))).toEqual(['m3', 'm1', 'm2']);
    expect(missedTitle(value)).toBe('The ones that got away');
  });

  test('is empty without the section, and the heading falls back when the title is blank', () => {
    expect(missedCards(home([started('a')]))).toEqual([]);
    expect(missedCards(undefined)).toEqual([]);
    expect(missedTitle(undefined)).toBe('The ones that got away');
    expect(missedTitle(withMissed('  ', [old('m1')]))).toBe('The ones that got away');
    expect(missedTitle(withMissed('Forgotten gems', [old('m1')]))).toBe('Forgotten gems');
  });

  test('does not change what the main feed shows', () => {
    const value = withMissed('The ones that got away', [old('m1'), old('m2'), old('m3')]);
    const library = [saved('c'), saved('m1')];
    expect(ids(spotlightItems(value, library, 'Home'))).toEqual(['a', 'c', 'm1']);
  });
});

describe('spreads', () => {
  const item = (id: string, pictured = false) =>
    ({ id, picture: pictured ? { url: picture, width: 16, height: 9 } : undefined }) as CardItem;

  test('each group of four leads with its first picture', () => {
    const spreads = toSpreads([
      item('a'),
      item('b', true),
      item('c', true),
      item('d'),
      item('e'),
      item('f'),
    ]);
    expect(spreads.map((s) => [s.hero.id, s.rows.map((row) => row.id)])).toEqual([
      ['b', ['a', 'c', 'd']],
      ['e', ['f']],
    ]);
  });

  test('nothing in, nothing out', () => {
    expect(toSpreads([])).toEqual([]);
  });
});

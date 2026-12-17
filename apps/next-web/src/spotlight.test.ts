import { describe, expect, test } from 'bun:test';
import type { CardItem } from '@zine/next-ui';
import { toCardItem } from './bentoSections';
import {
  elementCards,
  homePage,
  inboxCards,
  missedCards,
  missedTitle,
  sectionBlocks,
  spotlightItems,
  toSpreads,
} from './spotlight';
import type { HomeElement } from './spotlight';
import type { Home, HomeCard, HomeSection, RemoteItem } from './live-api';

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

describe('the Home page with an edition', () => {
  const card = (id: string, pictured = true): HomeCard => ({
    id,
    savedAt: '2026-12-01T10:00:00Z',
    progress: { position: null, unit: null, completedAt: null },
    content: { ...content(pictured ? picture : undefined), url: `https://example.test/${id}` },
  });
  const section = (id: string, kind: string, title: string, cardIds: string[]): HomeSection => ({
    id,
    kind,
    title,
    cards: cardIds.map((cardId) => card(cardId)),
  });
  const edition = (sections: HomeSection[]): Home => ({
    editionId: 'hed',
    generatedAt: null,
    sections,
  });
  const many = (count: number, prefix: string) =>
    Array.from({ length: count }, (_, index) => `${prefix}${index}`);
  const library = (cardIds: string[]) => cardIds.map((id) => saved(id, {}, picture));
  const waiting = (cardIds: string[]) =>
    inboxCards(cardIds.map((id) => saved(id, { status: 'received' }, picture)));

  /** A short label per element, to compare whole pages. */
  const outline = (page: HomeElement[]) =>
    page.map((element) =>
      element.type === 'rail'
        ? `rail ${element.title} ${ids(element.cards).join(',')}`
        : element.type === 'grid'
          ? `grid ${element.title} ${ids(element.cards).join(',')}`
          : element.type === 'section'
            ? `section ${element.title} ${element.blocks.map((b) => b.spread.rows.length + 1).join(',')}`
            : `block ${element.heading ?? '-'} ${element.block.spread.hero.id}`
    );

  const editionHome = edition([
    section('resume', 'resume', 'Jump back in', ['r0']),
    section('hed-c0', 'collection', 'Lead', ['c0', 'c1', 'c2']),
    section('recent', 'recent', 'Just saved', ['n0', 'n1', 'n2', 'n3', 'n4']),
    section('hed-d0', 'collection', 'Second', many(7, 'd')),
    section('missed', 'missed', 'Ones you missed', ['m0', 'm1', 'm2']),
  ]);
  const saves = library(['n0', 's0', 'c1', 'r0', 's1', 'd3', 's2', 's3', 's4', 'm1']);

  test('a grid collection shows twelve cards as a grid; the rest wait as its backlog', () => {
    const grid = { ...section('hed-g0', 'collection', 'Grid', many(14, 'g')), layout: 'grid' };
    const page = homePage(edition([grid]), library([...many(14, 'g'), 's0']), [], 'Home');
    expect(outline(page)).toEqual([
      `grid Grid ${many(12, 'g').join(',')}`,
      'block Everything else s0',
    ]);
  });

  test('Just saved leads, even ahead of a lead collection, then rails frame the rest', () => {
    const page = homePage(editionHome, saves, waiting(many(3, 'i')), 'Home');
    expect(outline(page)).toEqual([
      'section Just saved 4',
      'rail Inbox i0,i1,i2',
      'section Lead 3',
      'rail Jump back in r0',
      'section Second 4',
      'rail Ones you missed m0,m1,m2',
      'block Everything else s0',
      'block - s4',
    ]);
  });

  test('the first run takes the larger half and absent rails leave no gap', () => {
    const spotlight = [0, 1, 2, 3, 4].map((n) =>
      section(`hed-${n}`, n ? 'collection' : 'recent', `S${n}`, [`x${n}a`, `x${n}b`])
    );
    const resume = section('resume', 'resume', 'Recently opened', ['r0']);
    const missed = section('missed', 'missed', 'The ones that got away', ['m0', 'm1', 'm2']);
    const titles = (sections: HomeSection[]) =>
      homePage(edition(sections), [], [], 'Home').map((element) =>
        element.type === 'block' ? 'block' : element.title
      );
    const got = 'The ones that got away';
    expect(titles([resume, ...spotlight, missed])).toEqual([
      'S0',
      'S1',
      'S2',
      'Recently opened',
      'S3',
      'S4',
      got,
    ]);
    expect(titles([resume, ...spotlight.slice(0, 4), missed])).toEqual([
      'S0',
      'S1',
      'Recently opened',
      'S2',
      'S3',
      got,
    ]);
    expect(titles([resume, ...spotlight.slice(0, 3)])).toEqual([
      'S0',
      'S1',
      'Recently opened',
      'S2',
    ]);
    expect(titles([resume, spotlight[1]!])).toEqual(['S1', 'Recently opened']);
    expect(titles(spotlight.slice(0, 4))).toEqual(['S0', 'S1', 'S2', 'S3']);
    expect(titles([spotlight[1]!, missed])).toEqual(['S1', got]);
  });

  test('rails without a title use their own names', () => {
    const page = homePage(
      edition([
        section('resume', 'resume', ' ', ['r0']),
        section('c', 'collection', 'C', ['c0', 'c1']),
        section('missed', 'missed', '', ['m0', 'm1', 'm2']),
      ]),
      [],
      [],
      'Home'
    );
    expect(outline(page)).toEqual([
      'section C 2',
      'rail Recently opened r0',
      'rail The ones that got away m0,m1,m2',
    ]);
  });

  test('short rails and one-card collections are left out; their cards fall to the tail', () => {
    const page = homePage(
      edition([
        section('c', 'collection', 'C', ['c0', 'c1']),
        section('lonely', 'collection', 'Lonely', ['l0']),
        section('missed', 'missed', 'Missed', ['m0', 'm1']),
      ]),
      library(['l0', 'm0', 'm1']),
      waiting(['i0', 'i1']),
      'Home'
    );
    expect(outline(page)).toEqual(['section C 2', 'block Everything else l0']);
    expect(ids(page.flatMap(elementCards))).toEqual(['c0', 'c1', 'l0', 'm0', 'm1']);
  });

  test('a section is one big card and at most three rows, however many cards it has', () => {
    const items = (count: number) => many(count, 'x').map((id) => toCardItem(card(id))!);
    const sizes = (count: number) => sectionBlocks(items(count)).map((b) => b.rows.length + 1);
    expect(sizes(1)).toEqual([1]);
    expect(sizes(2)).toEqual([2]);
    expect(sizes(3)).toEqual([3]);
    expect(sizes(4)).toEqual([4]);
    expect(sizes(5)).toEqual([4]);
    expect(sizes(8)).toEqual([4]);
    expect(sectionBlocks([])).toEqual([]);
    const late = sectionBlocks(many(6, 'x').map((id) => toCardItem(card(id, id === 'x5'))!));
    // The big card comes from the shown four, not the backlog.
    expect(late[0]!.hero.id).toBe('x0');
    expect(ids(late[0]!.rows)).toEqual(['x1', 'x2', 'x3']);
    const mixed = sectionBlocks(['a', 'b', 'c'].map((id) => toCardItem(card(id, id === 'b'))!));
    expect(mixed[0]!.hero.id).toBe('b');
    expect(ids(mixed[0]!.rows)).toEqual(['a', 'c']);
  });

  test("a section's later cards wait as its backlog and move up in place", () => {
    const backlog = library([...many(7, 'd'), 's0']);
    const full = edition([section('hed-d0', 'collection', 'Second', many(7, 'd'))]);
    const page = homePage(full, backlog, [], 'Home');
    expect(ids(page.flatMap(elementCards))).toEqual(['d0', 'd1', 'd2', 'd3', 's0']);
    // d1 is finished: Home drops it at once, and d4 takes the last row in the same section.
    const after = homePage(
      edition([section('hed-d0', 'collection', 'Second', ['d0', 'd2', 'd3', 'd4', 'd5', 'd6'])]),
      backlog.filter((save) => save.id !== 'd1'),
      [],
      'Home'
    );
    expect(after.map((element) => element.key)).toEqual(page.map((element) => element.key));
    const blockKeys = (elements: HomeElement[]) =>
      elements.flatMap((e) => (e.type === 'section' ? e.blocks.map((b) => b.key) : []));
    expect(blockKeys(after)).toEqual(blockKeys(page));
    expect(ids(after.flatMap(elementCards))).toEqual(['d0', 'd2', 'd3', 'd4', 's0']);
    // Finishing the section's first card does not make it a new section either.
    const lead = homePage(
      edition([section('hed-d0', 'collection', 'Second', many(7, 'd').slice(1))]),
      backlog.filter((save) => save.id !== 'd0'),
      [],
      'Home'
    );
    expect(lead[0]!.key).toBe(page[0]!.key);
  });

  test('the tail keeps the saves order without anything shown above, sides alternating on', () => {
    const page = homePage(editionHome, saves, [], 'Home');
    const tail = page.flatMap((element) => (element.type === 'block' ? [element.block] : []));
    expect(tail.flatMap((b) => [b.spread.hero.id, ...ids(b.spread.rows)])).toEqual([
      's0',
      's1',
      's2',
      's3',
      's4',
    ]);
    expect(tail.map((b) => b.index)).toEqual([3, 4]);
    const placed = page.flatMap((e) => (e.type === 'section' ? e.blocks : []));
    expect(placed.map((b) => b.index)).toEqual([0, 1, 2]);
    const nothingLeft = homePage(editionHome, library(['n0', 'c1']), [], 'Home');
    expect(nothingLeft.some((element) => element.type === 'block')).toBe(false);
  });

  test('without an edition the page is exactly the feed as before', () => {
    const library13 = library(many(13, 's'));
    const inbox = waiting(many(3, 'i'));
    const plain = edition([
      section('resume', 'resume', 'Jump back in', ['r0']),
      section('recent', 'recent', 'Just saved', ['s0']),
      section('missed', 'missed', 'Ones you missed', ['m0', 'm1', 'm2']),
    ]);
    for (const value of [plain, undefined]) {
      const page = homePage(value, library13, inbox, 'Home');
      const spreads = toSpreads(spotlightItems(value, library13, 'Home'));
      const expected = spreads.map((spread) => `block - ${spread.hero.id}`);
      if (value) expected.splice(3, 0, 'rail Ones you missed m0,m1,m2');
      expected.splice(1, 0, 'rail Inbox i0,i1,i2');
      expect(outline(page)).toEqual(expected);
      expect(page.flatMap((e) => (e.type === 'block' ? [e.block.spread] : []))).toEqual(spreads);
      expect(page.flatMap((e) => (e.type === 'block' ? [e.block.index] : []))).toEqual(
        spreads.map((_, index) => index)
      );
    }
    expect(outline(homePage(plain, library(many(3, 's')), inbox, 'Home'))).toEqual([
      'block - r0',
      'rail Inbox i0,i1,i2',
      'rail Ones you missed m0,m1,m2',
    ]);
    expect(homePage(plain, [], inbox, 'Home')).toEqual([
      expect.objectContaining({ type: 'block', key: 'feed-r0' }),
      expect.objectContaining({ type: 'rail', key: 'inbox' }),
      expect.objectContaining({ type: 'rail', key: 'missed' }),
    ]);
    expect(homePage(undefined, [], inbox, 'Home')).toEqual([]);
  });

  test('format filters are unaffected by an edition', () => {
    for (const filter of ['Podcasts', 'Articles', 'Videos', 'Posts'] as const) {
      const page = homePage(editionHome, saves, [], filter);
      expect(outline(page)).toEqual(
        toSpreads(spotlightItems(undefined, saves, filter)).map((s) => `block - ${s.hero.id}`)
      );
    }
  });

  test('without Just saved the inbox rail leads', () => {
    const sections = editionHome.sections.filter((s) => s.kind !== 'recent');
    expect(outline(homePage(edition(sections), saves, waiting(many(3, 'i')), 'Home'))[0]).toBe(
      'rail Inbox i0,i1,i2'
    );
  });

  test('no card appears twice, even when sections repeat or the inbox overlaps', () => {
    const sections = [...editionHome.sections];
    sections.splice(3, 0, section('hed-n0', 'collection', 'Repeat', ['n0', 'c1', 'z0']));
    sections.splice(4, 0, section('hed-n0', 'collection', 'Same id', ['z1', 'z2']));
    // n1 was bookmarked from the rail this visit, and Home already lists it under Just saved.
    const rail = inboxCards(
      [
        saved('i0', { status: 'received' }, picture),
        saved('i1', { status: 'received' }, picture),
        saved('n1', {}, picture),
      ],
      new Set(['n1'])
    );
    const page = homePage(edition(sections), [...saves, ...library(['z0'])], rail, 'Home');
    const shown = ids(page.flatMap(elementCards));
    expect(new Set(shown).size).toBe(shown.length);
    const keys = page.map((element) => element.key);
    expect(new Set(keys).size).toBe(keys.length);
    expect(outline(page).slice(0, 2)).toEqual(['section Just saved 4', 'rail Inbox i0,i1,n1']);
    expect(outline(page).some((line) => line.startsWith('section Repeat'))).toBe(false);
    expect(outline(page)).toContain('section Same id 2');
    expect(shown).toContain('z0');
  });

  test('a kind the app does not know shows as a section of blocks', () => {
    const sections = [...editionHome.sections];
    sections.splice(4, 0, section('future', 'spotlight', 'Something new', many(6, 'f')));
    expect(outline(homePage(edition(sections), [], [], 'Home'))).toContain(
      'section Something new 4'
    );
  });

  test('the same input gives the same page, with keys from the data', () => {
    const first = homePage(editionHome, saves, waiting(many(3, 'i')), 'Home');
    const again = homePage(editionHome, saves, waiting(many(3, 'i')), 'Home');
    expect(again).toEqual(first);
    expect(first.map((element) => element.key)).toEqual([
      'recent-recent',
      'inbox',
      'collection-hed-c0',
      'resume-resume',
      'collection-hed-d0',
      'missed-missed',
      'tail-s0',
      'tail-s4',
    ]);
  });

  test('a long collection title is kept whole', () => {
    const title = 'A very long editorial title that will certainly need to wrap onto two lines';
    const page = homePage(edition([section('c', 'collection', title, ['a', 'b'])]), [], [], 'Home');
    expect(page[0]).toMatchObject({ type: 'section', title });
  });
});

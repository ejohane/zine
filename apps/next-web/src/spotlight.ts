import type { CardItem } from '@zine/next-ui';
import { toCardItem } from './bentoSections';
import type { Home, RemoteItem } from './live-api';
import type { Section } from './model';

/** One block of Home: a big card and the short list beside it. */
export interface Spread {
  hero: CardItem;
  rows: CardItem[];
}

const cards = (items: Parameters<typeof toCardItem>[0][]) =>
  items.map(toCardItem).filter((item): item is CardItem => item !== null);

const isOpen = (item: RemoteItem) =>
  item.status === 'saved' && !item.archived && !item.progress.completedAt;

/**
 * What Home shows, in order. Under "All", up to four things you have started lead (those with a
 * picture first), then the open saves of the loaded library as the API ordered them. A format
 * filter shows only the library, which the API has already narrowed.
 */
export function spotlightItems(
  home: Home | undefined,
  library: RemoteItem[],
  section: Section
): CardItem[] {
  const open = cards(library.filter(isOpen));
  if (section !== 'Home') return open;
  const resume = cards(home?.sections.find((s) => s.kind === 'resume')?.cards ?? []).slice(0, 4);
  const opening = [...resume.filter((item) => item.picture), ...resume.filter((i) => !i.picture)];
  const used = new Set(opening.map((item) => item.id));
  return [...opening, ...open.filter((item) => !used.has(item.id))];
}

/**
 * Inbox items as cards for the sideways rail. Something whose bookmark was tapped in the rail
 * this visit (`kept`) stays where it was, whatever became of it, so the bookmark can be undone.
 */
export const inboxCards = (items: RemoteItem[], kept?: { has(id: string): boolean }) =>
  cards(
    items.filter((item) => kept?.has(item.id) || (item.status === 'received' && !item.archived))
  );

const missedSection = (home: Home | undefined) =>
  home?.sections.find((section) => section.kind === 'missed');

/**
 * Old saves never started, which the API resurfaces in its `missed` section, as cards for a
 * sideways rail, in the API's order. Empty when Home has no such section.
 */
export const missedCards = (home: Home | undefined) => cards(missedSection(home)?.cards ?? []);

/** The missed rail's heading when the API sends no title. */
export const MISSED_TITLE = 'The ones that got away';

/** The missed rail's heading: the API's title, or "The ones that got away" without one. */
export const missedTitle = (home: Home | undefined) =>
  missedSection(home)?.title.trim() || MISSED_TITLE;

/** The first item with a picture is the big card; the rest are its rows. */
const spreadOf = (group: readonly CardItem[]): Spread => {
  const hero = group.find((item) => item.picture) ?? group[0]!;
  return { hero, rows: group.filter((item) => item !== hero) };
};

/**
 * Groups of four, in order. The first item with a picture in each group is its big card; the
 * rest are its rows. A last, shorter group still gets a big card.
 */
export function toSpreads(items: readonly CardItem[]): Spread[] {
  const spreads: Spread[] = [];
  for (let start = 0; start < items.length; start += 4)
    spreads.push(spreadOf(items.slice(start, start + 4)));
  return spreads;
}

/**
 * The most cards a Spotlight section shows: its big card and a list of three (Erik, 4 Dec 2026:
 * "a spotlight card with list of 3 next to it, not 4"), at every width. iOS has the same limit
 * (`NextHomeFeed.sectionCardLimit`).
 */
export const SECTION_CARD_LIMIT = 4;

/**
 * A section's one block: a big card and up to three rows, from its first `SECTION_CARD_LIMIT`
 * cards. The section's later cards are its backlog: they are not drawn here nor in the tail, and
 * move up when a shown card is finished, archived or removed.
 */
export function sectionBlocks(items: readonly CardItem[]): Spread[] {
  return items.length ? [spreadOf(items.slice(0, SECTION_CARD_LIMIT))] : [];
}

/**
 * A block as placed on the page. `index` counts blocks from the top of the page, so the big card
 * swaps sides from one block to the next across sections. Its key comes from the data only.
 */
export interface HomeBlock {
  key: string;
  spread: Spread;
  index: number;
}

/** One element of the Home page, top to bottom. */
export type HomeElement =
  /** A heading over a sideways rail of tiles: the inbox, Recently opened, The ones that got away. */
  | {
      type: 'rail';
      key: string;
      rail: 'inbox' | 'resume' | 'missed';
      title: string;
      cards: CardItem[];
    }
  /** A heading over its block: Just saved, an edition's collection. */
  | { type: 'section'; key: string; title: string; blocks: HomeBlock[] }
  /**
   * A heading over a tight grid of small cards, two columns and three rows to a page, in pages
   * that scroll sideways with a dot each: a `grid` collection (Erik, 17 Dec 2026).
   */
  | { type: 'grid'; key: string; title: string; cards: CardItem[] }
  /** A block of the open saves; `heading` titles the first block of the tail. */
  | { type: 'block'; key: string; block: HomeBlock; heading?: string };

/** The most cards a `grid` collection shows (the API sends at most this): two pages of six. */
export const GRID_CARD_LIMIT = 12;
/** Cells on one page of a grid: two columns, three rows. */
export const GRID_PAGE = 6;

/** The heading over the open saves that follow an edition's sections. */
export const TAIL_TITLE = 'Everything else';
/** The resume rail's heading when the API sends no title. */
export const RECENTLY_OPENED_TITLE = 'Recently opened';
/** A rail of waiting or missed things shows once it has this many cards. */
const RAIL_MINIMUM = 3;

/** Every card an element shows. */
export const elementCards = (element: HomeElement): CardItem[] =>
  element.type === 'rail' || element.type === 'grid'
    ? element.cards
    : (element.type === 'section' ? element.blocks : [element.block]).flatMap((block) => [
        block.spread.hero,
        ...block.spread.rows,
      ]);

/**
 * The whole Home page, top to bottom, as `apps/ios` composes it (`NextHomeFeed.page`); keep the
 * two in step. Pure: the same input gives the same elements, order and keys.
 *
 * Under "Home", when Home has an edition (at least one `collection` section), the page is (Erik,
 * 3 Dec 2026: sideways lists for the inbox, recently opened and the ones that got away, edited
 * sections in the Spotlight layout between them, biased towards recency; 5 Dec 2026: Just saved
 * at the very top): Just saved (the `recent` section); the inbox rail; the rest of the first half
 * of the Spotlight sections (every section but `resume` and `missed`, Just saved counted,
 * otherwise in the API's order); the `resume` rail ("Recently opened"); the rest of the Spotlight sections; the `missed`
 * rail; then "Everything else": the open saves not shown above, in blocks of four. A Spotlight
 * section is one block of at most four cards; its later cards wait as its backlog. Absent rails
 * are left out. Without an edition, and under the format filters, it is the open saves in blocks
 * of four as before, with the inbox rail after the first block and the missed rail after the
 * third (or the last, when there are fewer).
 *
 * `waiting` is the inbox rail's cards (`inboxCards`). Unlike iOS the inbox claims its cards
 * first: something bookmarked from the rail this visit keeps its place there, even once Home
 * lists it among the saves. `adjust` is applied to every card placed in a block before its big
 * card is chosen (Home uses it for the real shape of post pictures).
 */
export function homePage(
  home: Home | undefined,
  library: RemoteItem[],
  waiting: CardItem[],
  section: Section,
  adjust: (item: CardItem) => CardItem = (item) => item
): HomeElement[] {
  if (section !== 'Home' || !home?.sections.some((s) => s.kind === 'collection'))
    return feedPage(home, library, waiting, section, adjust);
  const used = new Set<string>();
  const keys = new Set<string>();
  const elements: HomeElement[] = [];
  const inbox: HomeElement[] = [];
  if (waiting.length >= RAIL_MINIMUM) {
    inbox.push({ type: 'rail', key: 'inbox', rail: 'inbox', title: 'Inbox', cards: waiting });
    for (const item of waiting) used.add(item.id);
  }
  // Just saved leads the page, ahead of an edition's lead collection too, so it is read first.
  const recent = home.sections.findIndex((s) => s.kind === 'recent');
  const sources =
    recent > 0
      ? [home.sections[recent]!, ...home.sections.filter((_, i) => i !== recent)]
      : home.sections;
  let leadsWithJustSaved = false;
  let blockIndex = 0;
  const recentlyOpened: HomeElement[] = [];
  const gotAway: HomeElement[] = [];
  const spotlight: HomeElement[] = [];
  // Cards are claimed in the API's order, so a card the server (wrongly) sent twice stays in the
  // section the API put first; the page then shows each card once.
  for (const source of sources) {
    const seen = new Set<string>();
    const sectionCards = cards(source.cards).filter((item) => {
      if (used.has(item.id) || seen.has(item.id)) return false;
      seen.add(item.id);
      return true;
    });
    const first = sectionCards[0];
    // A collection needs two cards, as the API has it; one can fall to a single card here when
    // the other was just finished and Home has not been read again yet. Its last card then stays
    // free for the tail.
    if (!first || (source.kind === 'collection' && sectionCards.length < 2)) continue;
    if (source.kind === 'missed' && sectionCards.length < RAIL_MINIMUM) continue;
    // A Spotlight section's cards past its block are claimed too: they wait as its backlog, not
    // in the tail, so finishing a shown card moves the next one up in place.
    for (const item of sectionCards) used.add(item.id);
    const title = source.title.trim();
    // The section's own id, not its first card's: finishing that card must not make the whole
    // section a new one.
    let key = `${source.kind}-${source.id}`;
    while (keys.has(key)) key += '+';
    keys.add(key);
    if (source.kind === 'resume')
      recentlyOpened.push({
        type: 'rail',
        key,
        rail: 'resume',
        title: title || RECENTLY_OPENED_TITLE,
        cards: sectionCards,
      });
    else if (source.kind === 'missed')
      gotAway.push({
        type: 'rail',
        key,
        rail: 'missed',
        title: title || MISSED_TITLE,
        cards: sectionCards,
      });
    else if (source.kind === 'collection' && source.layout === 'grid')
      spotlight.push({
        type: 'grid',
        key,
        title,
        cards: sectionCards.slice(0, GRID_CARD_LIMIT).map(adjust),
      });
    else {
      if (source.kind === 'recent' && spotlight.length === 0) leadsWithJustSaved = true;
      // `recent`, `collection`, and any kind this app does not know yet. Blocks are numbered in
      // page order (rails have none), so sides alternate down the page.
      spotlight.push({
        type: 'section',
        key,
        title,
        blocks: sectionBlocks(sectionCards.map(adjust)).map((spread, slot) => ({
          key: `${key}-${slot}`,
          spread,
          index: blockIndex++,
        })),
      });
    }
  }
  const firstRun = Math.ceil(spotlight.length / 2);
  const lead = leadsWithJustSaved ? 1 : 0;
  elements.push(
    ...spotlight.slice(0, lead),
    ...inbox,
    ...spotlight.slice(lead, firstRun),
    ...recentlyOpened,
    ...spotlight.slice(firstRun),
    ...gotAway
  );
  const rest = cards(library.filter(isOpen)).filter((item) => !used.has(item.id));
  toSpreads(rest.map(adjust)).forEach((spread, offset) => {
    const key = `tail-${spread.hero.id}`;
    elements.push({
      type: 'block',
      key,
      block: { key, spread, index: blockIndex + offset },
      ...(offset === 0 ? { heading: TAIL_TITLE } : {}),
    });
  });
  return elements;
}

/**
 * The page before editions: the feed in blocks of four, the inbox rail after the first block and
 * the missed rail after the third (or the last, when there are fewer).
 */
function feedPage(
  home: Home | undefined,
  library: RemoteItem[],
  waiting: CardItem[],
  section: Section,
  adjust: (item: CardItem) => CardItem
): HomeElement[] {
  const spreads = toSpreads(spotlightItems(home, library, section).map(adjust));
  const missed = section === 'Home' ? missedCards(home) : [];
  const missedAfter = Math.min(2, spreads.length - 1);
  const elements: HomeElement[] = [];
  spreads.forEach((spread, index) => {
    const key = `feed-${spread.hero.id}`;
    elements.push({ type: 'block', key, block: { key, spread, index } });
    if (index === 0 && section === 'Home' && waiting.length >= RAIL_MINIMUM)
      elements.push({ type: 'rail', key: 'inbox', rail: 'inbox', title: 'Inbox', cards: waiting });
    if (index === missedAfter && missed.length >= RAIL_MINIMUM)
      elements.push({
        type: 'rail',
        key: 'missed',
        rail: 'missed',
        title: missedTitle(home),
        cards: missed,
      });
  });
  return elements;
}

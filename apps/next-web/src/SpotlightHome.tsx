import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import { ChevronLeft, ChevronRight } from 'lucide-react';
import { ItemCard, formatDuration, progressLabel } from '@zine/next-ui';
import type { CardItem } from '@zine/next-ui';
import '@fontsource-variable/inter';
import '@zine/next-design/tokens.css';
import '@zine/next-ui/cards.css';
import { GRID_PAGE, elementCards, homePage, inboxCards } from './spotlight';
import type { HomeBlock, HomeElement } from './spotlight';
import type { Home, RemoteItem } from './live-api';
import type { Section } from './model';

type Shape = { width: number; height: number } | 'missing';

/**
 * The API does not say how big a picture is, and a post card lays out differently for wide and
 * tall pictures. This loads each post picture once and reports its real shape.
 */
function usePostPictureShapes(items: CardItem[]) {
  const [shapes, setShapes] = useState<Record<string, Shape>>({});
  const urls = useMemo(
    () =>
      [
        ...new Set(
          items.flatMap((item) => (item.kind === 'post' && item.picture ? [item.picture.url] : []))
        ),
      ]
        .sort()
        .join('\n'),
    [items]
  );
  useEffect(() => {
    let active = true;
    for (const url of urls ? urls.split('\n') : []) {
      const image = new Image();
      const report = (shape: Shape) => {
        if (active) setShapes((previous) => ({ ...previous, [url]: shape }));
      };
      image.onload = () => report({ width: image.naturalWidth, height: image.naturalHeight });
      image.onerror = () => report('missing');
      image.src = url;
    }
    return () => {
      active = false;
    };
  }, [urls]);
  return shapes;
}

function withShape(item: CardItem, shapes: Record<string, Shape>): CardItem {
  if (item.kind !== 'post' || !item.picture) return item;
  const shape = shapes[item.picture.url];
  if (!shape) return item;
  if (shape === 'missing' || !shape.width || !shape.height) return { ...item, picture: undefined };
  return { ...item, picture: { ...item.picture, ...shape } };
}

/** The designed width of a wide card (`--zn-size-card-wide`). */
const CARD_WIDTH = 392;
/**
 * Home shows every card a little under its designed size, so its type reads smaller (Erik found
 * it too big on 2026-11-28). The card is laid out wider to make up the width, never squeezed.
 */
const TYPE_SCALE = 0.88;

/** The designed height of a large card's picture: 16:9 at the designed width. */
const STAGE_HEIGHT = (CARD_WIDTH * 9) / 16;
/** What a large card holds under its picture: its designed height less the picture's. */
const TEXT_HEIGHT = 368 - STAGE_HEIGHT;
/** How far a list row is magnified at most; the big card's type follows the rows. */
const ROW_MAX = 1.25;

/**
 * A card enlarged to fill the width it is given. A row is laid out at its designed width and
 * magnified whole. The big card is magnified only as far as the rows beside it, so its type is
 * the same size as theirs (Erik asked for that on 2026-12-02); it is laid out wider to fill its
 * column, and it is as tall as the list beside it. A narrow
 * screen gets the card at Home's type scale, laid out to the full width.
 */
function Scaled(props: {
  item: CardItem;
  size: 'large' | 'compact';
  max: number;
  open: (id: string) => void;
  openPage: (id: string) => void;
  hrefFor: (id: string) => string;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [box, setBox] = useState<{ zoom: number; width: number; stage?: number }>({
    zoom: 1,
    width: CARD_WIDTH,
  });
  useLayoutEffect(() => {
    const element = ref.current;
    if (!element || typeof ResizeObserver === 'undefined') return;
    const measure = () => {
      // Hidden behind a bookmark page the card has no width; keep the last size for the return.
      if (!element.clientWidth) return;
      const fit = (width: number, max: number) =>
        Math.min(max, Math.max(1, width / CARD_WIDTH)) * TYPE_SCALE;
      const own = fit(element.clientWidth, props.max);
      if (props.size !== 'large') {
        setBox({ zoom: own, width: element.clientWidth / own });
        return;
      }
      const rows = element.closest('.sp-spread')?.querySelector<HTMLElement>('.sp-rows');
      const row = rows?.querySelector<HTMLElement>('.sp-scaled')?.clientWidth;
      const zoom = Math.min(own, fit(row || element.clientWidth, ROW_MAX));
      const width = element.clientWidth / zoom;
      // Beside a full list of three the card is exactly as tall as the list (Erik, 2026-12-02):
      // its picture takes whatever height its text leaves. Stacked over the list, or beside a
      // shorter one, the picture keeps the size it had when the whole card was magnified.
      const beside =
        rows &&
        Math.abs(rows.getBoundingClientRect().top - element.getBoundingClientRect().top) < 4;
      const matched =
        beside && rows.children.length >= 3 ? rows.offsetHeight / zoom - TEXT_HEIGHT : 0;
      const usual = Math.min((width * 9) / 16, (STAGE_HEIGHT * own) / zoom);
      setBox({ zoom, width, stage: matched > 80 ? matched : usual });
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    // The big card also follows the list beside it, whose height settles after its rows measure.
    const rows =
      props.size === 'large'
        ? element.closest('.sp-spread')?.querySelector<HTMLElement>('.sp-rows')
        : null;
    if (rows) observer.observe(rows);
    return () => observer.disconnect();
  }, [props.max]);
  return (
    <div ref={ref} className="sp-scaled">
      <div
        style={
          {
            zoom: box.zoom,
            width: box.width,
            ...(box.stage ? { '--sp-stage': box.stage + 'px' } : {}),
          } as CSSProperties
        }
      >
        <ItemCard
          item={props.item}
          size={props.size}
          onAction={(item) => props.open(item.id)}
          href={props.hrefFor(props.item.id)}
          onOpen={(item) => props.openPage(item.id)}
        />
      </div>
    </div>
  );
}

/**
 * A sideways rail of tiles running off the right edge of the page: what waits in the inbox, or
 * old saves you missed. Without `action` a tile's footer button is the three dots.
 */
function Rail(props: {
  title: string;
  /** The heading's id, which names the rail. */
  headingId: string;
  /** What the scrolling track is called to assistive technology. */
  label: string;
  items: CardItem[];
  action?: (id: string) => 'bookmark' | 'bookmarked';
  onAction: (id: string) => void;
  openPage: (id: string) => void;
  hrefFor: (id: string) => string;
  /** Makes the heading a button, as the inbox's opens the Inbox. */
  openTitle?: () => void;
}) {
  const track = useRef<HTMLDivElement>(null);
  const scroll = (direction: number) =>
    track.current?.scrollBy({
      left: direction * track.current.clientWidth * 0.8,
      behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth',
    });
  return (
    <section className="sp-rail" aria-labelledby={props.headingId}>
      <header>
        {props.openTitle ? (
          <button type="button" className="sp-rail__title" onClick={props.openTitle}>
            <h2 id={props.headingId}>{props.title}</h2>
          </button>
        ) : (
          <div className="sp-rail__title">
            <h2 id={props.headingId}>{props.title}</h2>
          </div>
        )}
        <button
          type="button"
          className="sp-rail__arrow"
          aria-label="Back"
          onClick={() => scroll(-1)}
        >
          <ChevronLeft aria-hidden="true" />
        </button>
        <button
          type="button"
          className="sp-rail__arrow"
          aria-label="More"
          onClick={() => scroll(1)}
        >
          <ChevronRight aria-hidden="true" />
        </button>
      </header>
      <div className="sp-rail__track" ref={track} tabIndex={0} aria-label={props.label}>
        {props.items.map((item) => (
          <ItemCard
            key={item.id}
            item={item}
            size="tile"
            action={props.action?.(item.id)}
            onAction={(card) => props.onAction(card.id)}
            href={props.hrefFor(item.id)}
            onOpen={(card) => props.openPage(card.id)}
          />
        ))}
      </div>
    </section>
  );
}

/** A grid cell's second line: the creator, then what is left or how long it takes. */
function gridMeta(item: CardItem) {
  const left = progressLabel(item);
  const length =
    item.kind !== 'post' && item.durationMinutes
      ? formatDuration(item.durationMinutes) + (item.kind === 'article' ? ' read' : '')
      : undefined;
  return { text: [item.creator.name, left ?? length].filter(Boolean).join(' · '), started: !!left };
}

/**
 * A `grid` collection: pages of six small cells, two columns and three rows (cells run down the
 * left column, then the right), side by side in a track that snaps to a page at a time, with a dot
 * per page under it: orange for the page in view (Erik, 17 Dec 2026). On a wide or opened-Duo
 * page the two columns sit either side of the fold, as the blocks' columns do.
 */
function GridSection(props: {
  title: string;
  headingId: string;
  cards: CardItem[];
  openPage: (id: string) => void;
  hrefFor: (id: string) => string;
}) {
  const track = useRef<HTMLDivElement>(null);
  const [shown, setShown] = useState(0);
  const pages: CardItem[][] = [];
  for (let start = 0; start < props.cards.length; start += GRID_PAGE)
    pages.push(props.cards.slice(start, start + GRID_PAGE));
  const go = (index: number) =>
    track.current?.scrollTo({
      left: index * track.current.clientWidth,
      behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth',
    });
  return (
    <section className="sp-section sp-grid" aria-labelledby={props.headingId}>
      <h2 id={props.headingId}>{props.title}</h2>
      <div
        className="sp-grid__track"
        ref={track}
        tabIndex={0}
        aria-label={props.title}
        onScroll={(event) => {
          const element = event.currentTarget;
          if (element.clientWidth) setShown(Math.round(element.scrollLeft / element.clientWidth));
        }}
      >
        {pages.map((cells, index) => (
          <ul
            className="sp-grid__page"
            key={index}
            aria-label={`Page ${index + 1} of ${pages.length}`}
          >
            {cells.map((item) => {
              const meta = gridMeta(item);
              const label = item.title ?? `Post by ${item.creator.name}`;
              return (
                <li key={item.id}>
                  <a
                    className="sp-grid__cell"
                    href={props.hrefFor(item.id)}
                    onClick={(event) => {
                      if (
                        event.button ||
                        event.metaKey ||
                        event.ctrlKey ||
                        event.shiftKey ||
                        event.altKey
                      )
                        return;
                      event.preventDefault();
                      props.openPage(item.id);
                    }}
                  >
                    <span className="sp-grid__thumb" aria-hidden="true">
                      {item.picture ? (
                        <img src={item.picture.url} alt="" loading="lazy" decoding="async" />
                      ) : (
                        <span>{item.creator.name.slice(0, 1).toUpperCase()}</span>
                      )}
                    </span>
                    <span className="sp-grid__text">
                      <span className="sp-grid__title">{item.title ?? item.body ?? label}</span>
                      <span
                        className={
                          meta.started ? 'sp-grid__meta sp-grid__meta--left' : 'sp-grid__meta'
                        }
                      >
                        {meta.text}
                      </span>
                    </span>
                  </a>
                </li>
              );
            })}
          </ul>
        ))}
      </div>
      {pages.length > 1 ? (
        <div className="sp-grid__dots">
          {pages.map((_, index) => (
            <button
              key={index}
              type="button"
              aria-label={`Page ${index + 1} of ${pages.length}`}
              aria-current={index === shown ? 'true' : undefined}
              onClick={() => go(index)}
            />
          ))}
        </div>
      ) : null}
    </section>
  );
}

/**
 * Home: your saves, a few at a time, as `homePage` (spotlight.ts) composes them. Each block is one
 * big card beside its rows, sides swapping from block to block down the page. With an edition the
 * inbox, Recently opened and the ones that got away are sideways rails between the edited
 * sections, and the rest of the saves follow under "Everything else"; without one, the inbox rail
 * follows the first block and old saves you missed the third (or the last, when there are fewer).
 * A card opens its bookmark page; its three dots open the item's sheet. The Recently opened and
 * missed rails hold saves, so their tiles keep the three dots like Home's other saved cards
 * rather than the inbox rail's bookmark.
 */
export function SpotlightHome({
  home,
  items,
  inbox,
  section,
  open,
  openPage,
  hrefFor,
  setBookmarked,
  openInbox,
}: {
  home: Home | undefined;
  items: RemoteItem[];
  inbox: RemoteItem[];
  section: Section;
  open: (id: string) => void;
  openPage: (id: string) => void;
  hrefFor: (id: string) => string;
  /** Turns an item's bookmark on or off; rejects when the change does not go through. */
  setBookmarked: (id: string, on: boolean) => Promise<void>;
  openInbox: () => void;
}) {
  const [kept, setKept] = useState<ReadonlyMap<string, boolean>>(() => new Map());
  const queue = useRef<Promise<void>>(Promise.resolve());
  const waiting = useMemo(
    () => (section === 'Home' ? inboxCards(inbox, kept).slice(0, 16) : []),
    [inbox, kept, section]
  );
  // Post pictures are measured for every card that lands in a block; the page is then composed
  // again with their real shapes, which can change which card is a block's big card.
  const plain = useMemo(
    () => homePage(home, items, waiting, section),
    [home, items, waiting, section]
  );
  const shapes = usePostPictureShapes(
    useMemo(
      () =>
        plain
          .filter((element) => element.type !== 'rail' && element.type !== 'grid')
          .flatMap(elementCards),
      [plain]
    )
  );
  const page = useMemo(
    () => homePage(home, items, waiting, section, (item) => withShape(item, shapes)),
    [home, items, waiting, section, shapes]
  );
  const block = (placed: HomeBlock) => (
    <section
      key={placed.key}
      className={placed.index % 2 ? 'sp-spread sp-spread--flip' : 'sp-spread'}
    >
      <Scaled
        item={placed.spread.hero}
        size="large"
        max={1.7}
        open={open}
        openPage={openPage}
        hrefFor={hrefFor}
      />
      {placed.spread.rows.length ? (
        <div className="sp-rows">
          {placed.spread.rows.map((item) => (
            <Scaled
              key={item.id}
              item={item}
              size="compact"
              max={1.25}
              open={open}
              openPage={openPage}
              hrefFor={hrefFor}
            />
          ))}
        </div>
      ) : null}
    </section>
  );
  const rail = (element: Extract<HomeElement, { type: 'rail' }>) => {
    if (element.rail !== 'inbox')
      return (
        <Rail
          key={element.key}
          title={element.title}
          headingId={'home-' + element.rail}
          label={
            element.rail === 'missed' ? 'Old saves you have not started' : 'Things you have opened'
          }
          items={element.cards}
          onAction={open}
          openPage={openPage}
          hrefFor={hrefFor}
        />
      );
    return (
      <Rail
        key={element.key}
        title={element.title}
        headingId="home-inbox"
        label="New in your inbox"
        items={element.cards}
        action={(id) => (kept.get(id) ? 'bookmarked' : 'bookmark')}
        onAction={(id) => {
          // Filled or emptied at once; put back if the change does not go through.
          const on = !kept.get(id);
          const before = kept.get(id);
          setKept((previous) => new Map(previous).set(id, on));
          queue.current = queue.current.then(() =>
            setBookmarked(id, on).catch(() =>
              setKept((previous) => {
                const next = new Map(previous);
                if (before === undefined) next.delete(id);
                else next.set(id, before);
                return next;
              })
            )
          );
        }}
        openPage={openPage}
        hrefFor={hrefFor}
        openTitle={openInbox}
      />
    );
  };
  return (
    <div className="sp-home" aria-label="Home">
      {page.map((element, index) => {
        if (element.type === 'rail') return rail(element);
        if (element.type === 'grid')
          return (
            <GridSection
              key={element.key}
              title={element.title}
              headingId={`home-section-${index}`}
              cards={element.cards}
              openPage={openPage}
              hrefFor={hrefFor}
            />
          );
        const blocks = element.type === 'section' ? element.blocks : [element.block];
        const title = element.type === 'section' ? element.title : element.heading;
        if (element.type === 'block' && !title) return block(element.block);
        const headingId = `home-section-${index}`;
        return (
          <section
            key={element.key}
            className="sp-section"
            aria-labelledby={title ? headingId : undefined}
          >
            {title ? <h2 id={headingId}>{title}</h2> : null}
            {blocks.map(block)}
          </section>
        );
      })}
    </div>
  );
}

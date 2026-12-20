import { useMemo, useRef, useState } from 'react';
import type { MouseEvent, ReactNode } from 'react';
import {
  Bookmark,
  BookmarkCheck,
  ChevronRight,
  FileText,
  Headphones,
  MessageSquare,
  MoreHorizontal,
  Play,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { footerLabel, progressLabel } from '@zine/next-ui';
import type { CardItem, ItemKind } from '@zine/next-ui';
import { toCardItem } from './bentoSections';
import { elementCards, homePage, inboxCards } from './spotlight';
import type { HomeElement } from './spotlight';
import type { Home, RemoteItem } from './live-api';
import type { Section } from './model';

/** Home on a desktop-sized screen is this wide or wider (CSS px of the viewport). */
export const DESK_HOME_QUERY = '(min-width: 1180px)';

const kindIcon: Record<ItemKind, LucideIcon> = {
  video: Play,
  podcast: Headphones,
  article: FileText,
  post: MessageSquare,
};
const kindName: Record<ItemKind, string> = {
  video: 'Video',
  podcast: 'Podcast',
  article: 'Article',
  post: 'Post',
};

type Open = {
  /** Opens the item's sheet (its three dots). */
  open: (id: string) => void;
  /** Opens the item's bookmark page. */
  openPage: (id: string) => void;
  hrefFor: (id: string) => string;
};

const titleOf = (item: CardItem) => item.title ?? item.body ?? `Post by ${item.creator.name}`;

/** Follows a plain click in the app; a modified click keeps the browser's own behaviour. */
const follow = (id: string, openPage: (id: string) => void) => (event: MouseEvent) => {
  if (event.button || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
  event.preventDefault();
  openPage(id);
};

function Thumb({ item, className }: { item: CardItem; className: string }) {
  const Icon = kindIcon[item.kind];
  const [failed, setFailed] = useState(false);
  const done = item.progress && item.progress > 0 && item.progress < 1 ? item.progress : 0;
  return (
    <span className={className} aria-hidden="true">
      {item.picture && !failed ? (
        <img
          src={item.picture.url}
          alt=""
          loading="lazy"
          decoding="async"
          onError={() => setFailed(true)}
        />
      ) : item.kind === 'post' && item.body ? (
        <span className="dk-thumb__words">{item.body}</span>
      ) : (
        <span className="dk-thumb__letter">{item.creator.name.slice(0, 1).toUpperCase()}</span>
      )}
      <span className="dk-thumb__kind">
        <Icon />
      </span>
      {done ? (
        <span className="dk-thumb__progress">
          <span style={{ width: `${done * 100}%` }} />
        </span>
      ) : null}
    </span>
  );
}

function Byline({ item }: { item: CardItem }) {
  return (
    <span className="dk-byline">
      {item.creator.avatarUrl ? (
        <img src={item.creator.avatarUrl} alt="" loading="lazy" decoding="async" />
      ) : null}
      <span>
        {item.creator.name}
        {item.creator.handle ? <span className="dk-muted"> {item.creator.handle}</span> : null}
      </span>
    </span>
  );
}

function Dots({ item, open }: { item: CardItem; open: (id: string) => void }) {
  return (
    <button
      type="button"
      className="dk-dots"
      aria-label={`More for ${titleOf(item)}`}
      onClick={() => open(item.id)}
    >
      <MoreHorizontal aria-hidden="true" />
    </button>
  );
}

/** A tile in a grid: the picture, the title, who made it and how long it is. */
function Tile({ item, ...props }: { item: CardItem } & Open) {
  const left = progressLabel(item);
  return (
    <article className="dk-tile">
      <a
        className="dk-tile__link"
        href={props.hrefFor(item.id)}
        onClick={follow(item.id, props.openPage)}
      >
        <Thumb item={item} className="dk-thumb dk-tile__thumb" />
        <span className="dk-tile__title">{titleOf(item)}</span>
      </a>
      <Byline item={item} />
      <footer>
        <span className={left ? 'dk-meta dk-meta--left' : 'dk-meta'}>{footerLabel(item)}</span>
        <Dots item={item} open={props.open} />
      </footer>
    </article>
  );
}

/** A row beside the lead: a wide picture, then the title, who made it and how long it is. */
function LeadRow({ item, ...props }: { item: CardItem } & Open) {
  const left = progressLabel(item);
  return (
    <li className="dk-leadrow">
      <a
        className="dk-leadrow__link"
        href={props.hrefFor(item.id)}
        onClick={follow(item.id, props.openPage)}
      >
        <Thumb item={item} className="dk-thumb dk-leadrow__thumb" />
      </a>
      <div className="dk-leadrow__text">
        <a href={props.hrefFor(item.id)} onClick={follow(item.id, props.openPage)}>
          <span className="dk-leadrow__title">{titleOf(item)}</span>
        </a>
        <Byline item={item} />
        <footer>
          <span className={left ? 'dk-meta dk-meta--left' : 'dk-meta'}>{footerLabel(item)}</span>
          <Dots item={item} open={props.open} />
        </footer>
      </div>
    </li>
  );
}

/** The lead of the page: one save large, with its summary, beside a grid of the next ones. */
function Lead({ title, cards, ...props }: { title: string; cards: CardItem[] } & Open) {
  const hero = cards.find((item) => item.picture) ?? cards[0]!;
  const rest = cards.filter((item) => item !== hero);
  const left = progressLabel(hero);
  return (
    <section className="dk-section" aria-label={title}>
      <SectionHead title={title} />
      <div className="dk-lead">
        <article className="dk-hero">
          <a
            className="dk-hero__link"
            href={props.hrefFor(hero.id)}
            onClick={follow(hero.id, props.openPage)}
          >
            <Thumb item={hero} className="dk-thumb dk-hero__thumb" />
            <span className="dk-hero__kind">{kindName[hero.kind]}</span>
            <span className="dk-hero__title">{titleOf(hero)}</span>
          </a>
          <Byline item={hero} />
          {hero.description && hero.title ? (
            <p className="dk-hero__summary">{hero.description}</p>
          ) : null}
          <footer>
            <span className={left ? 'dk-meta dk-meta--left' : 'dk-meta'}>{footerLabel(hero)}</span>
            <Dots item={hero} open={props.open} />
          </footer>
        </article>
        {rest.length ? (
          <ul className="dk-lead__list">
            {rest.slice(0, 4).map((item) => (
              <LeadRow key={item.id} item={item} {...props} />
            ))}
          </ul>
        ) : null}
      </div>
    </section>
  );
}

function SectionHead({ title, action }: { title: string; action?: ReactNode }) {
  return (
    <header className="dk-head">
      <h2>{title}</h2>
      {action}
    </header>
  );
}

function Grid({ title, cards, ...props }: { title: string; cards: CardItem[] } & Open) {
  return (
    <section className="dk-section" aria-label={title}>
      <SectionHead title={title} />
      <div className="dk-grid">
        {cards.map((item) => (
          <Tile key={item.id} item={item} {...props} />
        ))}
      </div>
    </section>
  );
}

/** A compact list row for the side column. */
function Row({
  item,
  action,
  ...props
}: { item: CardItem; action?: ReactNode } & Pick<Open, 'openPage' | 'hrefFor'>) {
  const left = progressLabel(item);
  return (
    <li className="dk-row">
      <a
        className="dk-row__link"
        href={props.hrefFor(item.id)}
        onClick={follow(item.id, props.openPage)}
      >
        <Thumb item={item} className="dk-thumb dk-row__thumb" />
        <span className="dk-row__text">
          <span className="dk-row__title">{titleOf(item)}</span>
          <span className="dk-row__meta">
            {item.creator.name}
            {left || item.durationMinutes ? (
              <span className={left ? 'dk-meta--left' : undefined}>
                {' · '}
                {left ?? footerLabel({ ...item, savedAt: undefined })}
              </span>
            ) : null}
          </span>
        </span>
      </a>
      {action}
    </li>
  );
}

function SideList(props: {
  title: string;
  cards: CardItem[];
  more?: { label: string; go: () => void };
  action?: (item: CardItem) => ReactNode;
  openPage: (id: string) => void;
  hrefFor: (id: string) => string;
}) {
  return (
    <section className="dk-side__block" aria-label={props.title}>
      <header className="dk-head dk-head--side">
        <h2>{props.title}</h2>
        {props.more ? (
          <button type="button" className="dk-more" onClick={props.more.go}>
            {props.more.label}
            <ChevronRight aria-hidden="true" />
          </button>
        ) : null}
      </header>
      <ul className="dk-rows">
        {props.cards.map((item) => (
          <Row
            key={item.id}
            item={item}
            action={props.action?.(item)}
            openPage={props.openPage}
            hrefFor={props.hrefFor}
          />
        ))}
      </ul>
    </section>
  );
}

/**
 * Home on a desktop (Erik, 20 Dec 2026: the phone layout stretched wide was "too much white
 * space"; a desktop should show much more and feel richer). The same content as the iPhone's
 * Home, `homePage` composing it, laid out for a big screen: the first section leads with one save
 * large beside a grid of the next four, the other sections and the rest of the saves follow as
 * dense grids, and a side column keeps what is in progress, the inbox and the ones that got away
 * in view as compact lists. Narrower screens keep `SpotlightHome`.
 */
export function DeskHome({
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
  setBookmarked: (id: string, on: boolean) => Promise<void>;
  openInbox: () => void;
}) {
  const [kept, setKept] = useState<ReadonlyMap<string, boolean>>(() => new Map());
  const queue = useRef<Promise<void>>(Promise.resolve());
  const waiting = useMemo(
    () => (section === 'Home' ? inboxCards(inbox, kept).slice(0, 16) : []),
    [inbox, kept, section]
  );
  const page = useMemo(
    () => homePage(home, items, waiting, section),
    [home, items, waiting, section]
  );
  const toggle = (id: string) => {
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
  };
  const links = { open, openPage, hrefFor };

  // Rails go to the side column; everything else is the main column, the tail's blocks as one grid.
  const rails = page.filter(
    (element): element is Extract<HomeElement, { type: 'rail' }> => element.type === 'rail'
  );
  // An untitled run of blocks (the feed without an edition, or "Everything else") is one group.
  const main: { key: string; title: string; cards: CardItem[]; run: boolean }[] = [];
  for (const element of page) {
    if (element.type === 'rail') continue;
    // A copy: the groups are changed below and must never change the memoized page.
    const cards = [...elementCards(element)];
    const last = main.at(-1);
    if (element.type === 'block' && !element.heading && last?.run) last.cards.push(...cards);
    else
      main.push({
        key: element.key,
        title:
          element.type === 'block'
            ? (element.heading ?? (main.length ? 'More saves' : 'Up next'))
            : element.title,
        cards,
        run: element.type === 'block',
      });
  }
  // The lead shows five (Erik, 20 Dec 2026: "we could add one more card here"). An edited section
  // is one block of four on the iPhone; on a desktop its lead takes the next card of its backlog,
  // which nothing else on the page shows.
  const first = main[0];
  const source =
    first && !first.run
      ? home?.sections.find(
          (candidate) => `${candidate.kind}-${candidate.id}` === first.key.replace(/\+*$/, '')
        )
      : undefined;
  if (first && source && first.cards.length < 5) {
    const shown = new Set(page.flatMap(elementCards).map((item) => item.id));
    const backlog = source.cards
      .map(toCardItem)
      .filter((item): item is CardItem => !!item && !shown.has(item.id));
    first.cards.push(...backlog.slice(0, 5 - first.cards.length));
  }
  // Still short: the first of the saves that follow the edition ("Everything else") moves up.
  const tail = main.find((group, index) => index > 0 && group.run);
  if (first && !first.run && first.cards.length > 1 && first.cards.length < 5 && tail)
    first.cards.push(...tail.cards.splice(0, 5 - first.cards.length));
  const shownMain = main.filter((group) => group.cards.length);
  const inboxRail = rails.find((rail) => rail.rail === 'inbox');
  const resume = rails.find((rail) => rail.rail === 'resume');
  const missed = rails.find((rail) => rail.rail === 'missed');
  const resumeCards = resume?.cards ?? [];
  return (
    <div className="dk-home" aria-label="Home">
      <div className="dk-main">
        {shownMain.flatMap((group, index) => {
          if (index > 0 || group.cards.length < 2)
            return [<Grid key={group.key} title={group.title} cards={group.cards} {...links} />];
          // The first group leads: its first five as the lead, any more as a grid under it.
          const lead = group.cards.slice(0, 5);
          const more = group.cards.slice(5);
          return [
            <Lead key={group.key} title={group.title} cards={lead} {...links} />,
            ...(more.length
              ? [<Grid key={group.key + '-more'} title="More saves" cards={more} {...links} />]
              : []),
          ];
        })}
      </div>
      {inboxRail || resumeCards.length || missed ? (
        <aside className="dk-side" aria-label="At a glance">
          {resumeCards.length ? (
            <SideList
              title={resume!.title}
              cards={resumeCards.slice(0, 5)}
              openPage={openPage}
              hrefFor={hrefFor}
            />
          ) : null}
          {inboxRail ? (
            <SideList
              title={inboxRail.title}
              cards={inboxRail.cards.slice(0, 8)}
              more={{ label: 'See all', go: openInbox }}
              action={(item) => {
                const on = !!kept.get(item.id);
                return (
                  <button
                    type="button"
                    className="dk-keep"
                    aria-pressed={on}
                    aria-label={on ? `Remove ${titleOf(item)} from saves` : `Save ${titleOf(item)}`}
                    onClick={() => toggle(item.id)}
                  >
                    {on ? <BookmarkCheck aria-hidden="true" /> : <Bookmark aria-hidden="true" />}
                  </button>
                );
              }}
              openPage={openPage}
              hrefFor={hrefFor}
            />
          ) : null}
          {missed ? (
            <SideList
              title={missed.title}
              cards={missed.cards.slice(0, 6)}
              openPage={openPage}
              hrefFor={hrefFor}
            />
          ) : null}
        </aside>
      ) : null}
    </div>
  );
}

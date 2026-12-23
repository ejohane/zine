import { useEffect, useState } from 'react';
import type { ReactNode } from 'react';
import {
  Archive,
  Bookmark,
  BookOpen,
  ChevronLeft,
  ChevronRight,
  CircleCheck,
  Clock,
  FileText,
  Headphones,
  LayoutGrid,
  MessageSquare,
  Play,
  Plus,
  Search,
  Tag,
  Users,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { formatSaved } from '@zine/next-ui';
import { message } from './live-api';
import type { API, Collection, Page, RemoteItem } from './live-api';
import { BookCover } from './BookViews';
import { BooksPage, BookShelf, useBooks } from './BooksPage';
import { isStarted } from './books';
import type { Section } from './model';

/** What `GET /v1/library` counts. */
export type LibraryCounts = {
  saved: number;
  inProgress: number;
  finished: number;
  archived: number;
  creators: number;
  tags: number;
};
type Creator = {
  name: string;
  platform: string;
  imageUrl?: string | null;
  counts: { total: number };
};

/** A list the Library page opens over itself: a place, a collection, a tag or a creator. */
export type Shelf =
  | { kind: 'inProgress' | 'saved' | 'finished' | 'archived' | 'creators' | 'tags' }
  | { kind: 'books' }
  | { kind: 'collection'; id: string; name: string }
  | { kind: 'tag'; name: string }
  | { kind: 'creator'; name: string };

const places: [
  Exclude<Shelf['kind'], 'books' | 'collection' | 'tag' | 'creator'>,
  string,
  LucideIcon,
][] = [
  ['inProgress', 'In progress', Clock],
  ['saved', 'Saved', Bookmark],
  ['finished', 'Finished', CircleCheck],
  ['archived', 'Archived', Archive],
  ['creators', 'Creators', Users],
  ['tags', 'Tags', Tag],
];
const typeOf: Partial<Record<Section, string>> = {
  Podcasts: 'podcast_episode',
  Articles: 'article',
  Videos: 'video',
  Posts: 'post,thread',
  Books: 'book',
};
const filters: [Section, string, LucideIcon][] = [
  ['Home', 'All', LayoutGrid],
  ['Videos', 'Videos', Play],
  ['Podcasts', 'Podcasts', Headphones],
  ['Articles', 'Articles', FileText],
  ['Posts', 'Posts', MessageSquare],
  ['Books', 'Books', BookOpen],
];

function creatorName(item: RemoteItem) {
  const creator = item.content.creator;
  if (typeof creator === 'string') return creator;
  return creator?.name || item.content.source?.name || new URL(item.content.url).hostname;
}

function picture(item: RemoteItem) {
  const url = item.content.thumbnail;
  return url && /^(https:|\/)/.test(url) ? url : undefined;
}

/** A started, unfinished item's share done, for the thin bar over its picture. */
function done(item: RemoteItem) {
  const { position, unit, completedAt } = item.progress;
  if (completedAt || !position) return 0;
  if (unit === 'fraction' || unit === 'ratio') return Math.min(1, position);
  const length = item.content.durationSeconds;
  return length ? Math.min(1, position / length) : 0;
}

/** One saved thing as artwork: the picture, its title on one line, then creator and when. */
export function ArtworkTile({
  item,
  href,
  open,
}: {
  item: RemoteItem;
  href: string;
  open: (id: string) => void;
}) {
  const [failed, setFailed] = useState(false);
  const image = failed ? undefined : picture(item);
  const share = done(item);
  const title = item.content.title || new URL(item.content.url).hostname;
  const book = item.content.type === 'book';
  const shape = book
    ? ' lib-tile__art--cover'
    : item.content.type === 'podcast_episode'
      ? ' lib-tile__art--square'
      : '';
  return (
    <a
      className="lib-tile"
      href={href}
      onClick={(event) => {
        if (event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0) return;
        event.preventDefault();
        open(item.id);
      }}
    >
      <span className={'lib-tile__art' + shape}>
        {book ? (
          <BookCover title={title} author={creatorName(item)} src={picture(item)} />
        ) : image ? (
          <img src={image} alt="" loading="lazy" decoding="async" onError={() => setFailed(true)} />
        ) : (
          <span className="lib-tile__initial" aria-hidden="true">
            {creatorName(item).slice(0, 1).toUpperCase()}
          </span>
        )}
        {share > 0 && (
          <span className="lib-tile__progress" aria-hidden="true">
            <span style={{ width: `${Math.round(share * 100)}%` }} />
          </span>
        )}
      </span>
      <span className="lib-tile__title">{title}</span>
      <span className="lib-tile__meta">
        {share > 0 && <span className="lib-tile__dot" aria-label="In progress" />}
        {creatorName(item)}
        {item.savedAt ? ' · ' + formatSaved(item.savedAt).replace(/^Saved /, '') : ''}
      </span>
    </a>
  );
}

function SectionHeading({
  title,
  action,
  children,
}: {
  title: string;
  action?: { label: string; run: () => void };
  children?: ReactNode;
}) {
  return (
    <div className="lib-heading">
      <h2>{title}</h2>
      {children}
      {action && (
        <button type="button" className="lib-see-all" onClick={action.run}>
          {action.label}
          <ChevronRight aria-hidden="true" />
        </button>
      )}
    </div>
  );
}

function TypeFilter({ section, choose }: { section: Section; choose: (next: Section) => void }) {
  return (
    <div className="lib-filter" role="group" aria-label="Type">
      {filters.map(([id, label, Icon]) => (
        <button key={id} type="button" aria-pressed={section === id} onClick={() => choose(id)}>
          <Icon aria-hidden="true" />
          {label}
        </button>
      ))}
    </div>
  );
}

/** "1,008" */
const count = (value: number | undefined) =>
  value === undefined ? '' : new Intl.NumberFormat('en').format(value);

/**
 * The Library tab, as on the iPhone ("Shelves and artwork", Erik, 8 Dec 2026): "Library" with
 * Search and Save beside it, the six places as rounded pill rows with counts, "Recently saved" as
 * artwork with the type filter beside it, then Collections. A place, a collection, a creator or a
 * tag opens as its own list over the page.
 */
export function LibraryPage({
  api,
  items,
  section,
  choose,
  collections,
  open,
  hrefFor,
  capture,
  search,
  offline,
  hidden,
}: {
  api: API;
  items: RemoteItem[];
  section: Section;
  choose: (next: Section) => void;
  collections: Collection[];
  open: (id: string) => void;
  hrefFor: (id: string) => string;
  capture: () => void;
  search: () => void;
  offline: boolean;
  /** Behind an open bookmark page: books are read again when it closes. */
  hidden: boolean;
}) {
  const [counts, setCounts] = useState<LibraryCounts>();
  const [shelf, setShelf] = useState<Shelf | null>(null);
  useEffect(() => {
    if (offline) return;
    let stopped = false;
    const type = typeOf[section];
    api
      .request<{ counts: LibraryCounts }>('GET', '/v1/library' + (type ? '?type=' + type : ''))
      .then((value) => !stopped && setCounts(value.counts))
      .catch(() => {});
    return () => {
      stopped = true;
    };
  }, [api, section, offline]);
  const books = useBooks(api, offline || hidden);
  useEffect(() => {
    // In braces: newer browsers answer scrollTo with a promise, which is no cleanup.
    window.scrollTo(0, 0);
  }, [shelf]);
  if (shelf?.kind === 'books')
    return (
      <BooksPage
        api={api}
        books={books}
        open={open}
        hrefFor={hrefFor}
        back={() => setShelf(null)}
      />
    );
  if (shelf)
    return (
      <ShelfView
        api={api}
        shelf={shelf}
        section={section}
        open={open}
        hrefFor={hrefFor}
        back={() => setShelf(null)}
        openShelf={setShelf}
      />
    );
  const recent = items.filter((item) => !item.archived).slice(0, 12);
  return (
    <div className="lib">
      <header className="lib-title">
        <h1>Library</h1>
        <button type="button" className="round-button" aria-label="Search" onClick={search}>
          <Search aria-hidden="true" />
        </button>
        <button
          type="button"
          className="round-button round-button--accent"
          aria-label="Save a link"
          onClick={capture}
        >
          <Plus aria-hidden="true" />
        </button>
      </header>
      <nav className="lib-places" aria-label="Places">
        {places.map(([kind, label, Icon]) => (
          <button key={kind} type="button" onClick={() => setShelf({ kind })}>
            <Icon aria-hidden="true" />
            <span className="lib-places__label">{label}</span>
            <span className="lib-places__count">{count(counts?.[kind])}</span>
            <ChevronRight aria-hidden="true" className="lib-places__chevron" />
          </button>
        ))}
      </nav>
      {(section === 'Home' || section === 'Books') && (
        <BookShelf
          books={books}
          open={open}
          hrefFor={hrefFor}
          seeAll={
            <SectionHeading
              title="Books"
              action={{ label: 'See all', run: () => setShelf({ kind: 'books' }) }}
            />
          }
        />
      )}
      <section aria-labelledby="lib-recent">
        <SectionHeading
          title="Recently saved"
          action={{ label: 'See all', run: () => setShelf({ kind: 'saved' }) }}
        >
          <TypeFilter section={section} choose={choose} />
        </SectionHeading>
        <span id="lib-recent" hidden>
          Recently saved
        </span>
        {recent.length ? (
          <div className="lib-grid">
            {recent.map((item) => (
              <ArtworkTile key={item.id} item={item} href={hrefFor(item.id)} open={open} />
            ))}
          </div>
        ) : (
          <p className="lib-empty">Nothing saved here yet.</p>
        )}
      </section>
      {collections.length > 0 && (
        <section aria-label="Collections">
          <SectionHeading title="Collections" />
          <div className="lib-collections">
            {collections.map((collection) => (
              <button
                key={collection.id}
                type="button"
                onClick={() =>
                  setShelf({ kind: 'collection', id: collection.id, name: collection.name })
                }
              >
                <span className="lib-collections__name">{collection.name}</span>
                <ChevronRight aria-hidden="true" />
              </button>
            ))}
          </div>
        </section>
      )}
    </div>
  );
}

function shelfTitle(shelf: Shelf) {
  if ('name' in shelf) return shelf.name;
  return places.find(([kind]) => kind === shelf.kind)?.[1] ?? '';
}

function shelfQuery(shelf: Shelf, section: Section): URLSearchParams | null {
  const params = new URLSearchParams({ limit: '50' });
  const type = typeOf[section];
  if (type) params.set('type', type);
  switch (shelf.kind) {
    case 'inProgress':
    case 'saved':
      params.set('archived', 'false');
      params.set('completed', 'false');
      break;
    case 'finished':
      params.set('completed', 'true');
      break;
    case 'archived':
      params.set('archived', 'true');
      break;
    case 'collection':
      params.set('collectionId', shelf.id);
      break;
    case 'tag':
      params.set('tag', shelf.name);
      break;
    case 'creator':
      params.set('creator', shelf.name);
      break;
    default:
      return null;
  }
  return params;
}

/** A place, collection, tag or creator as its own page: a back button, the title, then artwork. */
export function ShelfView({
  api,
  shelf,
  section,
  open,
  hrefFor,
  back,
  openShelf,
}: {
  api: API;
  shelf: Shelf;
  section: Section;
  open: (id: string) => void;
  hrefFor: (id: string) => string;
  back: () => void;
  openShelf: (next: Shelf) => void;
}) {
  const [items, setItems] = useState<RemoteItem[]>([]);
  const [cursor, setCursor] = useState<string | null>(null);
  const [creators, setCreators] = useState<Creator[]>([]);
  const [tags, setTags] = useState<{ name: string; count: number }[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const query = shelfQuery(shelf, section);
  const key = JSON.stringify(shelf) + section;
  useEffect(() => {
    let stopped = false;
    setLoading(true);
    setError('');
    setItems([]);
    setCursor(null);
    const load = async () => {
      if (shelf.kind === 'creators') {
        const type = typeOf[section];
        const value = await api.request<{ creators: Creator[] }>(
          'GET',
          '/v1/creators?limit=100' + (type ? '&type=' + type : '')
        );
        if (!stopped) setCreators(value.creators);
      } else if (shelf.kind === 'tags') {
        const value = await api.request<{ tags: { name: string; count: number }[] }>(
          'GET',
          '/v1/tags'
        );
        if (!stopped) setTags(value.tags);
      } else if (query) {
        const page = await api.request<Page>('GET', '/v1/items?' + query);
        if (stopped) return;
        // In progress has no filter of its own: open saves that have been started.
        setItems(
          shelf.kind === 'inProgress'
            ? page.items.filter((item) => isStarted(item.progress))
            : page.items
        );
        setCursor(page.nextCursor);
      }
    };
    load()
      .catch((reason) => !stopped && setError(message(reason)))
      .finally(() => !stopped && setLoading(false));
    return () => {
      stopped = true;
    };
    // `query` follows from `key`.
  }, [api, key]);
  async function more() {
    if (!cursor || !query) return;
    query.set('cursor', cursor);
    try {
      const page = await api.request<Page>('GET', '/v1/items?' + query);
      setItems((current) => [
        ...current,
        ...(shelf.kind === 'inProgress'
          ? page.items.filter((item) => isStarted(item.progress))
          : page.items),
      ]);
      setCursor(page.nextCursor);
    } catch (reason) {
      setError(message(reason));
    }
  }
  return (
    <div className="lib">
      <header className="lib-title lib-title--shelf">
        <button type="button" className="round-button" aria-label="Back" onClick={back}>
          <ChevronLeft aria-hidden="true" />
        </button>
        <h1>{shelfTitle(shelf)}</h1>
      </header>
      {loading && <p role="status">Opening…</p>}
      {error && (
        <p className="inline-error" role="alert">
          {error}
        </p>
      )}
      {shelf.kind === 'creators' && (
        <div className="lib-people">
          {creators.map((creator) => (
            <button
              key={creator.platform + creator.name}
              type="button"
              onClick={() => openShelf({ kind: 'creator', name: creator.name })}
            >
              <Avatar name={creator.name} image={creator.imageUrl} />
              <span className="lib-people__name">{creator.name}</span>
              <span className="lib-people__meta">{count(creator.counts.total)} saves</span>
            </button>
          ))}
        </div>
      )}
      {shelf.kind === 'tags' && (
        <nav className="lib-places lib-places--tags" aria-label="Tags">
          {tags.map((tag) => (
            <button
              key={tag.name}
              type="button"
              onClick={() => openShelf({ kind: 'tag', name: tag.name })}
            >
              <Tag aria-hidden="true" />
              <span className="lib-places__label">{tag.name}</span>
              <span className="lib-places__count">{count(tag.count)}</span>
              <ChevronRight aria-hidden="true" className="lib-places__chevron" />
            </button>
          ))}
        </nav>
      )}
      {query && items.length > 0 && (
        <div className="lib-grid">
          {items.map((item) => (
            <ArtworkTile key={item.id} item={item} href={hrefFor(item.id)} open={open} />
          ))}
        </div>
      )}
      {query && !loading && !error && !items.length && (
        <p className="lib-empty">Nothing here yet.</p>
      )}
      {cursor && (
        <button type="button" className="load-more secondary-button" onClick={() => void more()}>
          More
        </button>
      )}
    </div>
  );
}

/** A round picture, or the name's initial on a tinted circle when there is none. */
export function Avatar({ name, image }: { name: string; image?: string | null }) {
  const [failed, setFailed] = useState(false);
  return (
    <span className="avatar" aria-hidden="true">
      {image && !failed ? (
        <img src={image} alt="" loading="lazy" onError={() => setFailed(true)} />
      ) : (
        name.slice(0, 1).toUpperCase()
      )}
    </span>
  );
}

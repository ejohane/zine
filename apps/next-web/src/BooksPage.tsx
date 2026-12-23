import { useEffect, useMemo, useState } from 'react';
import type { ReactNode } from 'react';
import { Bookmark, BookOpen, ChevronLeft, CircleCheck, LayoutGrid, Plus, X } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { BookCover, BookRows } from './BookViews';
import { bookLists, readBooks, readingState, readingTitle, shortTitle, when } from './books';
import type { Book, ReadingState } from './books';
import { message } from './live-api';
import type { API, RemoteItem } from './live-api';

const pills: [ReadingState | 'all', string, LucideIcon][] = [
  ['all', 'All', LayoutGrid],
  ['want', readingTitle.want, Bookmark],
  ['reading', readingTitle.reading, BookOpen],
  ['read', readingTitle.read, CircleCheck],
];

const author = (item: RemoteItem) =>
  typeof item.content.creator === 'string' ? item.content.creator : item.content.creator?.name;

/** Your books, read each time the page is shown; `reload` reads them again. */
export function useBooks(api: API, paused: boolean) {
  const [items, setItems] = useState<RemoteItem[]>();
  const [error, setError] = useState('');
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    if (paused) return;
    let stopped = false;
    readBooks(api)
      .then((value) => {
        if (stopped) return;
        setItems(value);
        setError('');
      })
      .catch((reason) => !stopped && setError(message(reason)));
    return () => {
      stopped = true;
    };
  }, [api, paused, revision]);
  const lists = useMemo(() => bookLists(items ?? []), [items]);
  return { lists, loaded: !!items, error, reload: () => setRevision((value) => value + 1) };
}
export type Books = ReturnType<typeof useBooks>;

type Opening = { open: (id: string) => void; hrefFor: (id: string) => string };

function BookLink({
  item,
  open,
  hrefFor,
  className,
  children,
}: Opening & { item: RemoteItem; className: string; children: ReactNode }) {
  return (
    <a
      className={className}
      href={hrefFor(item.id)}
      onClick={(event) => {
        if (event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0) return;
        event.preventDefault();
        open(item.id);
      }}
    >
      {children}
    </a>
  );
}

/** Covers in a grid, all one size, with the title and author under each. */
export function BookGrid({
  items,
  line,
  ...opening
}: Opening & { items: RemoteItem[]; line?: (item: RemoteItem) => string | undefined }) {
  return (
    <div className="book-grid">
      {items.map((item) => {
        const title = item.content.title ?? 'Untitled';
        return (
          <BookLink key={item.id} item={item} className="book-tile" {...opening}>
            <BookCover title={title} author={author(item)} src={item.content.thumbnail} />
            <strong>{shortTitle(title)}</strong>
            <span>{line?.(item) ?? author(item)}</span>
          </BookLink>
        );
      })}
    </div>
  );
}

/** Library, then Books: what you are reading, want to read and have read. */
export function BooksPage({
  api,
  books,
  open,
  hrefFor,
  back,
}: Opening & { api: API; books: Books; back: () => void }) {
  const [shown, setShown] = useState<ReadingState | 'all'>('all');
  const [adding, setAdding] = useState(false);
  const { lists, loaded, error, reload } = books;
  const opening = { open, hrefFor };
  const empty = !lists.reading.length && !lists.want.length && !lists.read.length;
  const heading = (title: string) => (
    <div className="lib-heading">
      <h2>{title}</h2>
    </div>
  );
  return (
    <div className="lib">
      <header className="lib-title lib-title--shelf">
        <button type="button" className="round-button" aria-label="Back" onClick={back}>
          <ChevronLeft aria-hidden="true" />
        </button>
        <h1>Books</h1>
        <button
          type="button"
          className="round-button round-button--accent"
          aria-label={adding ? 'Close' : 'Add a book'}
          aria-expanded={adding}
          style={{ order: 1 }}
          onClick={() => setAdding((value) => !value)}
        >
          {adding ? <X aria-hidden="true" /> : <Plus aria-hidden="true" />}
        </button>
      </header>
      {adding && <AddBook api={api} changed={reload} {...opening} />}
      <div className="lib-filter" role="group" aria-label="Reading state">
        {pills.map(([id, label, Icon]) => (
          <button key={id} type="button" aria-pressed={shown === id} onClick={() => setShown(id)}>
            <Icon aria-hidden="true" />
            {label}
          </button>
        ))}
      </div>
      {!loaded && !error && <p role="status">Opening…</p>}
      {error && (
        <p className="inline-error" role="alert">
          {error}
        </p>
      )}
      {loaded && empty && (
        <p className="lib-empty">
          Nothing here yet. Add a book by its title, save a link to one, or pick one out of
          something you saved.
        </p>
      )}
      {(shown === 'all' || shown === 'reading') && lists.reading.length > 0 && (
        <section aria-label={readingTitle.reading}>
          {shown === 'all' && heading(readingTitle.reading)}
          <div className="book-reading">
            {lists.reading.map((item) => {
              const title = item.content.title ?? 'Untitled';
              return (
                <BookLink key={item.id} item={item} className="book-reading__book" {...opening}>
                  <BookCover title={title} author={author(item)} src={item.content.thumbnail} />
                  <span className="book-reading__words">
                    <strong>{shortTitle(title)}</strong>
                    <span>{author(item)}</span>
                    <small>{when('reading', item.progress)}</small>
                  </span>
                </BookLink>
              );
            })}
          </div>
        </section>
      )}
      {(shown === 'all' || shown === 'want') && lists.want.length > 0 && (
        <section aria-label={readingTitle.want}>
          {shown === 'all' && heading(readingTitle.want)}
          <BookGrid items={lists.want} {...opening} />
        </section>
      )}
      {shown === 'all' && lists.read.length > 0 && (
        <section aria-label={readingTitle.read}>
          {heading(readingTitle.read)}
          <BookGrid items={lists.read} {...opening} />
        </section>
      )}
      {shown === 'read' &&
        lists.years.map(({ year, items }) => (
          <section key={year} aria-label={String(year)}>
            {heading(String(year))}
            <BookGrid items={items} {...opening} />
          </section>
        ))}
      {loaded && !empty && shown !== 'all' && !lists[shown].length && (
        <p className="lib-empty">Nothing here yet.</p>
      )}
    </div>
  );
}

/** Finds a book by title or author, as you type, and adds it. */
function AddBook({ api, changed, open, hrefFor }: Opening & { api: API; changed: () => void }) {
  const [text, setText] = useState('');
  const [found, setFound] = useState<{ query: string; books: Book[] }>();
  const [error, setError] = useState('');
  const query = text.trim();
  useEffect(() => {
    setError('');
    if (query.length < 2) {
      setFound(undefined);
      return;
    }
    let stopped = false;
    const timer = setTimeout(() => {
      api
        .request<{ books: Book[] }>('GET', '/v1/books/search?q=' + encodeURIComponent(query))
        .then((value) => !stopped && setFound({ query, books: value.books }))
        .catch((reason) => !stopped && setError(message(reason)));
    }, 350);
    return () => {
      stopped = true;
      clearTimeout(timer);
    };
  }, [api, query]);
  return (
    <section className="book-add" aria-label="Add a book">
      <input
        type="search"
        autoFocus
        aria-label="Title or author"
        placeholder="Title or author"
        maxLength={200}
        value={text}
        onChange={(event) => setText(event.target.value)}
      />
      {error && (
        <p className="inline-error" role="alert">
          {error}
        </p>
      )}
      {found && !found.books.length && (
        <p className="lib-empty">No book found for “{found.query}”.</p>
      )}
      {found && found.books.length > 0 && (
        <BookRows
          api={api}
          books={found.books}
          link={(id, children) => (
            <a
              className="book-rows__book"
              href={hrefFor(id)}
              onClick={(event) => {
                if (event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0) return;
                event.preventDefault();
                open(id);
              }}
            >
              {children}
            </a>
          )}
          changed={(book) => {
            setFound({
              ...found,
              books: found.books.map((entry) => (entry.id === book.id ? book : entry)),
            });
            changed();
          }}
        />
      )}
    </section>
  );
}

/** The Library page's row of covers: what you are reading first, then what waits. */
export function BookShelf({
  books,
  seeAll,
  ...opening
}: Opening & { books: Books; seeAll: ReactNode }) {
  const { reading, want, read } = books.lists;
  const items = [...reading, ...want, ...read].slice(0, 12);
  return (
    <section aria-label="Books">
      {seeAll}
      {items.length ? (
        <div className="book-shelf">
          <BookGrid
            items={items}
            line={(item) => readingTitle[readingState(item) ?? 'want']}
            {...opening}
          />
        </div>
      ) : (
        <p className="lib-empty">
          {books.loaded ? 'Books you want to read, are reading and have read live here.' : ''}
        </p>
      )}
    </section>
  );
}

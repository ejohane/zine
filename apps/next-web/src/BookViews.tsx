import { useEffect, useState } from 'react';
import type { ReactNode } from 'react';
import { Bookmark, BookOpen, Check, Plus } from 'lucide-react';
import { message } from './live-api';
import type { API } from './live-api';
import { readingStates, readingTitle, saveBook, shortTitle, tapState } from './books';
import type { Book, ReadingState } from './books';
import './books.css';

const icons = { want: Bookmark, reading: BookOpen, read: Check };

/**
 * A book's cover. Every cover is one shape and as wide as its place, so a row of them lines up
 * (Erik, 23 Dec 2026): a picture of another shape is cropped to fill it.
 */
export function BookCover({
  title,
  author,
  src,
}: {
  title: string;
  author?: string | null;
  src?: string | null;
}) {
  const [failed, setFailed] = useState(false);
  useEffect(() => setFailed(false), [src]);
  return (
    <span className="book-cover" aria-hidden="true">
      {src && src.startsWith('https://') && !failed ? (
        <img src={src} alt="" loading="lazy" decoding="async" onError={() => setFailed(true)} />
      ) : (
        <span className="book-cover__plain">
          <strong>{shortTitle(title)}</strong>
          {author && <span>{author}</span>}
        </span>
      )}
    </span>
  );
}

/**
 * A book page's three stops: want to read, reading, read. The one it is at is the wide pill with
 * its name; a tap on another moves it there, a tap on the pill goes one step back.
 */
export function ReadingControl({
  state,
  wasStarted,
  disabled,
  move,
}: {
  state: ReadingState | null;
  wasStarted: boolean;
  disabled?: boolean;
  move: (next: ReadingState | null) => void;
}) {
  return (
    <div className="book-stops" role="group" aria-label="Reading state">
      {readingStates.map((stop) => {
        const Icon = icons[stop];
        const current = stop === state;
        return (
          <button
            key={stop}
            type="button"
            data-stop={stop}
            data-wide={current || (state === null && stop === 'want')}
            aria-pressed={current}
            aria-label={readingTitle[stop]}
            disabled={disabled}
            onClick={() => move(tapState(state, stop, wasStarted))}
          >
            <Icon aria-hidden fill={current && stop === 'want' ? 'currentColor' : 'none'} />
            <span className="book-stops__name">{readingTitle[stop]}</span>
          </button>
        );
      })}
    </div>
  );
}

/** Catalogue books as rows, each with a way onto your books or where it already is. */
export function BookRows({
  api,
  books,
  from,
  disabled,
  link,
  changed,
}: {
  api: API;
  books: Book[];
  /** The save that names them, remembered as where they came from. */
  from?: string;
  disabled?: boolean;
  link?: (itemId: string, children: ReactNode) => ReactNode;
  changed: (book: Book) => void;
}) {
  const [adding, setAdding] = useState('');
  const [failure, setFailure] = useState('');
  async function add(book: Book, state: ReadingState) {
    setAdding(book.id);
    setFailure('');
    try {
      const saved = await saveBook(api, book.id, state, from);
      changed({ ...book, itemId: saved.itemId, state: saved.state });
    } catch (error) {
      setFailure(message(error));
    } finally {
      setAdding('');
    }
  }
  return (
    <>
      {failure && (
        <p className="book-rows__failure" role="alert">
          {failure}
        </p>
      )}
      <ul className="book-rows">
        {books.map((book) => {
          const words = (
            <>
              <BookCover title={book.title} author={book.author} src={book.cover} />
              <span className="book-rows__words">
                <strong>{shortTitle(book.title)}</strong>
                {book.author && <span>{book.author}</span>}
              </span>
            </>
          );
          const Icon = book.state && icons[book.state];
          return (
            <li key={book.id}>
              {book.itemId && book.state && link ? (
                link(book.itemId, words)
              ) : (
                <span className="book-rows__book">{words}</span>
              )}
              {book.state ? (
                <span className="book-rows__state">
                  {Icon && <Icon aria-hidden />}
                  {readingTitle[book.state]}
                </span>
              ) : (
                <button
                  type="button"
                  aria-label={`Want to read ${book.title}`}
                  disabled={disabled || !!adding}
                  onClick={() => void add(book, 'want')}
                >
                  <Plus aria-hidden />
                  {readingTitle.want}
                </button>
              )}
            </li>
          );
        })}
      </ul>
    </>
  );
}

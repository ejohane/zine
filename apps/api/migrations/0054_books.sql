-- Books: reading states, a shared catalogue cache and the books a save names (src/books.ts).

-- A book has no playback position to say it is under way, so starting one is a date of its own.
-- NULL for everything never marked as started; kept once finished.
ALTER TABLE progress ADD COLUMN started_at TEXT;

-- Shared and public: books as the catalogues describe them, and what a search found, so the same
-- question is asked of them once a month at most.
CREATE TABLE book_catalogue (
  id TEXT PRIMARY KEY,
  book_json TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE book_searches (
  query TEXT PRIMARY KEY,
  ids_json TEXT NOT NULL,
  checked_at TEXT NOT NULL
);

-- The books one save names, worked out when its page is first opened, from the text named by
-- source. Private to the owner, removed with the item and erased with the account.
CREATE TABLE item_books (
  owner_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  generation INTEGER NOT NULL,
  source TEXT NOT NULL,
  ids_json TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (owner_id, item_id)
);

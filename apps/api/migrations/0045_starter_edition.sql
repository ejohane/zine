-- A new reader's first Home (src/starter.ts, docs/starter-edition.md).
-- Starter items: recent back-catalog entries taken when a reader with fewer than 8 open saves
-- follows a source. They are received items that wait outside Inbox until saved or opened.
ALTER TABLE personal_items ADD COLUMN starter INTEGER NOT NULL DEFAULT 0 CHECK(starter IN (0,1));
-- The device's IANA time zone, so a morning push arrives in the reader's morning.
ALTER TABLE devices ADD COLUMN time_zone TEXT;
-- One row per reader the server built a starter edition for: its builds and the morning pushes.
CREATE TABLE starter_editions (
  owner_id TEXT PRIMARY KEY,
  first_built_at TEXT NOT NULL,
  last_built_at TEXT NOT NULL,
  build_day TEXT NOT NULL,
  builds_today INTEGER NOT NULL DEFAULT 0,
  edition_id TEXT,
  pushes INTEGER NOT NULL DEFAULT 0,
  last_push_at TEXT,
  last_error TEXT
);
-- When a subscription's starter items were taken (or found not wanted), so each source is
-- looked at once.
ALTER TABLE subscriptions ADD COLUMN starter_checked_at TEXT;

-- Follow a person everywhere (src/people-follow.ts, src/people-appearances.ts, docs/people.md
-- "Follow a person").
--
-- person_follows is private to the owner: whom they follow, by the person's full name as People
-- joins names (`joinKey`), the names that person was joined from, their handles and own shows,
-- and what to bring. Exported (`personFollows`) and erased with the account.
CREATE TABLE person_follows (
  owner_id TEXT NOT NULL,
  follow_key TEXT NOT NULL,
  name TEXT NOT NULL,
  aliases_json TEXT NOT NULL DEFAULT '[]',
  handles_json TEXT NOT NULL DEFAULT '[]',
  makes_json TEXT NOT NULL DEFAULT '[]',
  options_json TEXT NOT NULL,
  last_push_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (owner_id, follow_key)
);
CREATE INDEX person_follows_key ON person_follows(follow_key);

-- What the finder already handled for an owner's follow, so an appearance arrives at most once and
-- never again after the owner dismissed or deleted it. item_id is NULL when it was passed over
-- (options off, already in the library). Owner-scoped: erased with the account.
CREATE TABLE person_follow_seen (
  owner_id TEXT NOT NULL,
  appearance_id TEXT NOT NULL,
  follow_key TEXT NOT NULL,
  item_id TEXT,
  created_at TEXT NOT NULL,
  PRIMARY KEY (owner_id, appearance_id)
);

-- Shared and public: guest spots and talks found by searching public directories for a followed
-- person's full name. Public metadata only, never who follows them.
CREATE TABLE person_appearances (
  id TEXT PRIMARY KEY,
  name_key TEXT NOT NULL,
  content_id TEXT NOT NULL,
  url TEXT NOT NULL,
  platform TEXT NOT NULL,
  title TEXT NOT NULL,
  show_name TEXT,
  published_at TEXT,
  duration_seconds REAL,
  thumbnail TEXT,
  audio_url TEXT,
  kind TEXT NOT NULL CHECK (kind IN ('guest', 'talk')),
  found_via TEXT NOT NULL CHECK (found_via IN ('itunes', 'podcastindex', 'youtube', 'pool')),
  first_seen TEXT NOT NULL
);
CREATE UNIQUE INDEX person_appearances_name_content ON person_appearances(name_key, content_id);
CREATE INDEX person_appearances_published ON person_appearances(published_at);

-- Shared: when each followed name was last searched (at most daily), keyed like person_follows.
CREATE TABLE person_finder_names (
  name_key TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  checked_at TEXT,
  youtube_checked_at TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  error TEXT
);
-- Shared: YouTube search.list calls spent per UTC day (100 quota units each).
CREATE TABLE person_finder_days (
  day TEXT PRIMARY KEY,
  youtube_searches INTEGER NOT NULL DEFAULT 0
);

-- Why an automatic arrival came (`{"kind":"person","personName":…}` for a follow), shown on the item.
ALTER TABLE save_occurrences ADD COLUMN reason_json TEXT;

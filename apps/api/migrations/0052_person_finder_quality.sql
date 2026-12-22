-- Follow a person everywhere, stricter (docs/people.md, "Follow a person"): Claude checks each
-- candidate once per (name, content) and only an `appearance` is delivered; `about` (commentary,
-- a biography, a reaction, news, a compilation or reuploaded clips) and `other` never are.
ALTER TABLE person_appearances ADD COLUMN verdict TEXT CHECK (verdict IN ('appearance', 'about', 'other'));
ALTER TABLE person_appearances ADD COLUMN verdict_reason TEXT;
ALTER TABLE person_appearances ADD COLUMN verdict_attempts INTEGER NOT NULL DEFAULT 0;
-- What the directory said about it (truncated), for the check, and the YouTube channel it is on.
ALTER TABLE person_appearances ADD COLUMN description TEXT;
ALTER TABLE person_appearances ADD COLUMN channel_id TEXT;
CREATE INDEX person_appearances_verdict ON person_appearances(verdict, first_seen);

-- Shared and public: a YouTube channel's subscriber count (`channels.list` statistics), kept a
-- week, so a channel Zine doesn't know has to be big to bring anything. NULL when hidden or gone.
CREATE TABLE person_finder_channels (
  channel_id TEXT PRIMARY KEY,
  subscribers INTEGER,
  checked_at TEXT NOT NULL
);

-- An owner's "Not an appearance": this item was not the person they follow taking part.
-- Owner-scoped: erased with the account.
CREATE TABLE person_appearance_rejections (
  owner_id TEXT NOT NULL,
  content_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  follow_key TEXT,
  show_name TEXT,
  created_at TEXT NOT NULL,
  PRIMARY KEY (owner_id, content_id)
);

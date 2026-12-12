-- X profile pictures for People (docs/people.md, "Pictures"). Shared by every account, keyed by
-- the lowercase X handle of anyone a People list links to X (from show notes, the account itself,
-- a web lookup or an owner's own link). `url` is the account's current avatar from the X API,
-- refreshed every two weeks; public profile data only.
CREATE TABLE people_x_avatars (
  handle TEXT PRIMARY KEY,
  url TEXT,
  checked_at TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  error TEXT,
  seen_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX people_x_avatars_due ON people_x_avatars(checked_at, seen_at);

-- Socials for the real people that resolved sources name (docs/people.md, "Finding socials").
-- Shared by every account, keyed by the person's normalised full name. `context_json` is public:
-- the person's name and the sources that name them (name, platform, url, role). `profile_json` is
-- what a web-searching Claude found, kept only where a page it actually retrieved backs it up.
CREATE TABLE people_profiles (
  key TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  context_json TEXT NOT NULL,
  profile_json TEXT,
  model TEXT,
  searches INTEGER NOT NULL DEFAULT 0,
  looked_up_at TEXT,
  claimed_at TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  failed_at TEXT,
  error TEXT,
  seen_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX people_profiles_pending ON people_profiles(looked_up_at, seen_at);
CREATE INDEX people_profiles_seen ON people_profiles(seen_at);

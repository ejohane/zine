-- In their own words (docs/people.md): the public posts and writing of people someone follows,
-- read from their Bluesky, Mastodon and blog or newsletter feeds. Shared by every account, keyed
-- by the person's profile key (people_profiles.key). Public content only: never whose People
-- they are in. Posts are kept 30 days and writing 180 days.
CREATE TABLE person_posts (
  id TEXT PRIMARY KEY,
  person_key TEXT NOT NULL,
  platform TEXT NOT NULL,
  handle TEXT NOT NULL,
  post_id TEXT NOT NULL,
  url TEXT NOT NULL,
  text TEXT NOT NULL,
  created_at TEXT NOT NULL,
  -- {url,title,image,domain} of the link or article it shares, if any.
  link_json TEXT,
  kind TEXT NOT NULL CHECK (kind IN ('post', 'writing')),
  fetched_at TEXT NOT NULL,
  UNIQUE (person_key, platform, post_id)
);
CREATE INDEX person_posts_person ON person_posts(person_key, created_at);
CREATE INDEX person_posts_created ON person_posts(kind, created_at);
-- When a People build last saw a creator someone subscribes to name this person: who to read.
ALTER TABLE people_profiles ADD COLUMN followed_at TEXT;
-- When their posts were last read, and what went wrong then.
ALTER TABLE people_profiles ADD COLUMN posts_checked_at TEXT;
ALTER TABLE people_profiles ADD COLUMN posts_error TEXT;

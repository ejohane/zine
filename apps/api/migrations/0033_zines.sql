-- Zines: an owner's editions to publish and share. A draft keeps sections of the owner's item ids
-- and notes; publishing freezes a copy of the cards (published_json) behind a link name
-- (published_slug) that anyone holding the link can read. See docs/zines.md.
CREATE TABLE zines (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  title TEXT NOT NULL,
  intro TEXT,
  sections_json TEXT NOT NULL CHECK (json_valid(sections_json)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  published_slug TEXT UNIQUE,
  published_at TEXT,
  published_json TEXT CHECK (published_json IS NULL OR json_valid(published_json))
);
CREATE INDEX zine_owner ON zines(owner_id,updated_at DESC,id);

-- A personal link: minted for one person, spent when they open it signed in. Opening it puts the
-- two accounts in each other's circle. A public link (zines.published_slug) connects nobody.
CREATE TABLE zine_invites (
  code TEXT PRIMARY KEY,
  zine_id TEXT NOT NULL REFERENCES zines(id) ON DELETE CASCADE,
  owner_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  claimed_by TEXT,
  claimed_at TEXT
);
CREATE INDEX zine_invite_zine ON zine_invites(zine_id,created_at);
CREATE INDEX zine_invite_owner ON zine_invites(owner_id);

-- Inner circle: one row each way. `name` is what the member called themselves when they joined.
CREATE TABLE circle_members (
  owner_id TEXT NOT NULL,
  member_id TEXT NOT NULL,
  name TEXT,
  zine_id TEXT,
  joined_at TEXT NOT NULL,
  PRIMARY KEY(owner_id,member_id)
);
CREATE INDEX circle_member ON circle_members(member_id);

-- Who is behind each source (docs/people.md, "Resolving sources"). Shared by every account: a
-- source's facts are public content metadata (name, platform, recent titles and descriptions,
-- profile links), never anything about the owners who saved it. `resolution_json` is Claude's
-- answer: the source's kind and the real people who own or host it.
CREATE TABLE people_sources (
  key TEXT PRIMARY KEY,
  platform TEXT,
  name TEXT NOT NULL,
  facts_json TEXT NOT NULL,
  facts_digest TEXT NOT NULL,
  resolution_json TEXT,
  model TEXT,
  resolved_at TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  failed_at TEXT,
  error TEXT,
  seen_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX people_sources_pending ON people_sources(resolved_at, seen_at);
CREATE INDEX people_sources_seen ON people_sources(seen_at);

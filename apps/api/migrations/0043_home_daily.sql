-- The server's own daily Home edition (src/home-daily.ts, docs/home-editions.md): one row per
-- owner, the last day the server built (or decided to skip) their edition and how it went.
CREATE TABLE home_daily_runs (
  owner_id TEXT PRIMARY KEY,
  day TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('published','skipped','unchanged','failed')),
  attempts INTEGER NOT NULL DEFAULT 0,
  edition_id TEXT,
  model TEXT,
  error TEXT,
  ran_at TEXT NOT NULL
);

-- Incremental one-way sync from the previous app. The cursor follows the source
-- rows' (updated_at,id); skips record source rows that cannot be projected.
CREATE TABLE legacy_sync_state (
  owner_id TEXT PRIMARY KEY,
  cursor_updated_at TEXT NOT NULL DEFAULT '',
  cursor_id TEXT NOT NULL DEFAULT '',
  lease_until TEXT,
  last_started_at TEXT,
  last_succeeded_at TEXT,
  last_failed_at TEXT,
  last_error TEXT,
  last_counts_json TEXT CHECK(last_counts_json IS NULL OR json_valid(last_counts_json))
);
CREATE TABLE legacy_sync_skips (
  owner_id TEXT NOT NULL,
  legacy_id TEXT NOT NULL,
  reason TEXT NOT NULL,
  source_updated_at TEXT NOT NULL,
  PRIMARY KEY(owner_id,legacy_id)
);

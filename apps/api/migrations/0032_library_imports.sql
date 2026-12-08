-- Library imports: each user connects their own Spotify, Google (YouTube) and X accounts, and
-- Zine saves what they save there (Spotify saved episodes, their "Zine" YouTube playlist, X
-- bookmarks) straight into their library, dated when it was saved on the platform.
-- Design: docs/imports.md.

-- connections allowed only 'google'. SQLite cannot change a CHECK, so the table is rebuilt.
CREATE TABLE connections_next (
  owner_id TEXT NOT NULL,
  provider TEXT NOT NULL CHECK(provider IN ('google','spotify','x')),
  credentials TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('active','reauthorization_required')),
  revision INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  provider_user_id TEXT,
  scopes TEXT,
  PRIMARY KEY(owner_id,provider)
);
INSERT INTO connections_next(owner_id,provider,credentials,status,revision,created_at,updated_at)
  SELECT owner_id,provider,credentials,status,revision,created_at,updated_at FROM connections;
DROP TABLE connections;
ALTER TABLE connections_next RENAME TO connections;

-- One import per user per platform. Personal: never shared across owners.
CREATE TABLE library_imports (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  provider TEXT NOT NULL CHECK(provider IN ('spotify','youtube','x')),
  -- spotify:saved-episodes | youtube:playlist:<id> | x:bookmarks
  target TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('active','paused','reauthorization_required')),
  -- 'pending' imports everything already saved (only where the platform dates each save).
  backfill TEXT NOT NULL CHECK(backfill IN ('none','pending','done')),
  cursor_json TEXT,
  next_poll_at TEXT NOT NULL,
  sync_lease_token TEXT,
  sync_lease_until TEXT,
  last_success_at TEXT,
  last_error_code TEXT,
  imported_count INTEGER NOT NULL DEFAULT 0,
  revision INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE(owner_id,provider)
);
CREATE INDEX library_import_due ON library_imports(status,next_poll_at);
CREATE TABLE library_import_seen (
  import_id TEXT NOT NULL REFERENCES library_imports(id) ON DELETE CASCADE,
  entry_key TEXT NOT NULL,
  PRIMARY KEY(import_id,entry_key)
);

-- When the platform says the person saved it, kept beside Zine's own intake time.
ALTER TABLE save_occurrences ADD COLUMN platform_saved_at TEXT;
ALTER TABLE save_occurrences ADD COLUMN import_id TEXT;

-- Import polls run as 'sync' jobs whose payload names the import (see src/imports.ts).
CREATE INDEX jobs_active_import ON jobs(owner_id, json_extract(payload_json,'$.importId'))
  WHERE kind='sync' AND status IN ('pending','running');

-- People: the people behind an owner's creators, worked out from the library (docs/people.md).
-- The worked-out people are a cache, rebuilt from the library when it changes. The owner's own
-- corrections live in person_edits and outlive every rebuild; they name the parts a person is made
-- of ('c:<creator>' or 'h:<host name>'), never a person id.
CREATE TABLE people_builds (
  owner_id TEXT PRIMARY KEY,
  library_digest TEXT NOT NULL,
  built_at TEXT NOT NULL,
  data_json TEXT NOT NULL CHECK (json_valid(data_json))
);

-- kind: 'merge' (part_key + other_key are one person), 'split' (they are not), 'person' (value:
-- name or hidden), 'creator' (value: creator name, action add|remove), 'link' (value: platform and
-- handle, action add|remove).
CREATE TABLE person_edits (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('merge','split','person','creator','link')),
  part_key TEXT NOT NULL,
  other_key TEXT,
  action TEXT CHECK (action IS NULL OR action IN ('add','remove')),
  value_json TEXT CHECK (value_json IS NULL OR json_valid(value_json)),
  created_at TEXT NOT NULL
);
CREATE INDEX person_edits_owner ON person_edits(owner_id,created_at,id);

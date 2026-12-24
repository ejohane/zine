-- The finished People list per owner: the people worked out from a people_builds row and the
-- owner's corrections, kept so a request does not work them out again (docs/people.md). list_key
-- names the build, the corrections and the release it was made from. A cache: safe to empty.
CREATE TABLE people_lists (
  owner_id TEXT PRIMARY KEY,
  list_key TEXT NOT NULL,
  data_json TEXT NOT NULL CHECK (json_valid(data_json))
);

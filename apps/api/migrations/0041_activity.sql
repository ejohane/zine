-- Usage history: what the owner did in Zine, kept for stats and feed preferences.
-- Apps send their own events (cards shown, opens, progress milestones, searches); the API
-- writes saves, triage, archives, finishes and edition publishes in the same batch as the
-- change. Rows hold ids, labels and numbers only, never saved text, URLs or queries.
-- Deleting an item deletes its rows; erasing the account deletes them all.
CREATE TABLE activity (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  type TEXT NOT NULL,
  item_id TEXT,
  surface TEXT,
  source TEXT NOT NULL,
  props_json TEXT NOT NULL DEFAULT '{}' CHECK(json_valid(props_json)),
  occurred_at TEXT NOT NULL,
  recorded_at TEXT NOT NULL
);
CREATE INDEX activity_owner_time ON activity(owner_id,occurred_at);
CREATE INDEX activity_owner_type_time ON activity(owner_id,type,occurred_at);
CREATE INDEX activity_item ON activity(item_id) WHERE item_id IS NOT NULL;

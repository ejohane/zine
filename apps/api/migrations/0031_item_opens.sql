-- When the owner last opened each item from a Zine client (the bookmark page's Open button and
-- the other ways the apps hand an item to its platform). Read by "recently opened" and the iOS
-- home screen widget. The legacy sync copies the previous app's latest opens in.
CREATE TABLE item_opens (
  item_id TEXT PRIMARY KEY REFERENCES personal_items(id) ON DELETE CASCADE,
  owner_id TEXT NOT NULL,
  opened_at TEXT NOT NULL
);
CREATE INDEX item_opens_owner_recent ON item_opens(owner_id,opened_at DESC,item_id);

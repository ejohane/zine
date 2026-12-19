-- A link to one item, for anyone holding it (docs/item-shares.md). One link per owner and item:
-- sharing the same item again gives the same link. The link shows what the item is (its card
-- without the owner's state), read live, so it ends when the item is deleted.
CREATE TABLE item_shares (
  code TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  author_name TEXT,
  created_at TEXT NOT NULL,
  UNIQUE(owner_id,item_id)
);

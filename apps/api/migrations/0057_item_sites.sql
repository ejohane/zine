-- What a written item's page says of its site (its name, its authors' photos), read once from the
-- page's stored JSON-LD so lists and cards can say who an item is by (src/bylines.ts). A cache of
-- the contribution named by source: safe to empty. Private to the owner, removed with the item and
-- erased with the account.
CREATE TABLE item_sites (
  owner_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  source TEXT NOT NULL,
  facts_json TEXT NOT NULL CHECK (json_valid(facts_json)),
  PRIMARY KEY (owner_id, item_id)
);

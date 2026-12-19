-- People Lately quotes (src/people-quotes.ts, docs/people.md "Lately"): one line a guest said in
-- an appearance, pulled from the owner's own transcript of it. Private to the owner, kept per
-- item generation, removed with the item and erased with the account. quote is NULL when none
-- could be found in the transcript named by source (its contribution id), so each transcript is
-- read once; a newer transcript is read again.
CREATE TABLE people_quotes (
  owner_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  person TEXT NOT NULL,
  generation INTEGER NOT NULL,
  source TEXT NOT NULL,
  quote TEXT,
  created_at TEXT NOT NULL,
  PRIMARY KEY (owner_id, item_id, person)
);

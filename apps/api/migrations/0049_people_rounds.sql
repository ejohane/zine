-- People "Making the rounds" (src/people-rounds.ts, docs/people.md "Making the rounds"): why a
-- person is touring several shows at once, which two of those episodes to start with and what
-- the rest repeat, worked out by Claude once per burst. id is a digest of the prompt version,
-- scope, person and burst signature (signature: the burst's sorted content ids). owner_id is NULL
-- when only public metadata of public episodes was read, so the row is shared by everyone who sees
-- the same burst; it is the owner's when anything of theirs (a transcript, an item only they have)
-- was read, and then erased with the account. item_ids lists the owner's items read, so a row goes
-- with any of them. result_json is NULL after a failed attempt (retried a day later).
CREATE TABLE people_rounds (
  id TEXT PRIMARY KEY,
  owner_id TEXT,
  person TEXT NOT NULL,
  signature TEXT NOT NULL,
  item_ids TEXT NOT NULL DEFAULT '[]',
  result_json TEXT,
  model TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX people_rounds_owner ON people_rounds(owner_id);
CREATE INDEX people_rounds_created ON people_rounds(created_at);

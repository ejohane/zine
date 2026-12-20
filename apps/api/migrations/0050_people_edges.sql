-- Who they talk to (src/people-edges.ts, docs/people.md "Who they talk to"): one row per
-- conversation between two people, from public sources only: the Lately public pool (items any
-- account's public subscriptions brought in, matched by title) and resolved people_sources (a
-- show's co-hosts). Never whose library anything came from. Kept indefinitely: they are history.
--
-- a, b: person keys (people-derive `joinKey` of a full name). For kind 'hosted' a is the guest
-- and b the host; for 'cohost' and 'together' a < b. ref is the conversation: the public item's
-- content id, or `src:<people_sources key>` for co-hosts, so a conversation counts once however
-- often it is seen. show is the show or creator it was on.
CREATE TABLE people_edges (
  a TEXT NOT NULL,
  b TEXT NOT NULL,
  kind TEXT NOT NULL,
  ref TEXT NOT NULL,
  a_name TEXT NOT NULL,
  b_name TEXT NOT NULL,
  show TEXT,
  at TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (a, b, kind, ref)
);
CREATE INDEX people_edges_b ON people_edges(b);

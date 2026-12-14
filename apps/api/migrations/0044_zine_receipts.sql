-- Zines a reader opened from someone else's link (personal or public), so the app can show them
-- again on Home ("Sent to you") and follow their sources. One row per reader and zine; erased
-- with the reader's account. docs/zines.md, "Received zines".
CREATE TABLE zine_receipts (
  reader_id TEXT NOT NULL,
  zine_id TEXT NOT NULL,
  code TEXT NOT NULL,
  received_at TEXT NOT NULL,
  opened_at TEXT NOT NULL,
  PRIMARY KEY (reader_id, zine_id)
);
CREATE INDEX zine_receipts_reader ON zine_receipts(reader_id, opened_at DESC);

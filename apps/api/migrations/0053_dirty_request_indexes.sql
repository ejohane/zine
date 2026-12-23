-- After every queue batch (about 40,000 times a day) the scheduler asks which items still need
-- indexing or understanding. Without these it scanned both request tables, about 6,000 rows each,
-- which was 37% of all rows D1 read on 2026-12-22. Only the few items with work left are indexed.
CREATE INDEX index_requests_dirty ON index_requests(item_id)
  WHERE requested_revision>indexed_revision;
CREATE INDEX understanding_requests_dirty ON understanding_requests(item_id)
  WHERE requested_revision>processed_revision;

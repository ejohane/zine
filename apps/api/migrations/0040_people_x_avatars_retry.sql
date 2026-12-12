-- The X API refused People's picture lookups (403, no credits) until Erik added credits on Dec 12
-- (docs/people.md, "Pictures"). Failed handles would wait a day; this checks them on the next run.
UPDATE people_x_avatars SET checked_at=NULL, attempts=0, error=NULL WHERE url IS NULL;

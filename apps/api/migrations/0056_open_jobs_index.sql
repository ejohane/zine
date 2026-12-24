-- The status check counts each account's failed and waiting jobs, every cron run and on the status
-- pages. It read the account's whole job history (419,120 rows in one call), which was 58% of all D1
-- time on 2026-12-24. Finished jobs, nearly all of them, are left out of this index.
CREATE INDEX jobs_unfinished ON jobs(owner_id,status,available_at,lease_until)
  WHERE status IN ('pending','running','failed');

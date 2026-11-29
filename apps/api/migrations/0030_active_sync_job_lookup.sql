-- The subscription scheduler asks, per due subscription, whether a sync job is already
-- pending or running. Without this it scanned every job the owner ever had (about 150,000
-- rows per subscription on 2026-11-28), which overloaded D1 and stopped cron.
CREATE INDEX jobs_active_sync ON jobs(owner_id, json_extract(payload_json,'$.subscriptionId'))
  WHERE kind='sync' AND status IN ('pending','running');

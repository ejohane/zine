-- Devices that receive push notifications (APNs). One row per device token; a token Apple
-- reports as no longer valid is deleted. Alerts are pushed to every device of the owner.
CREATE TABLE devices (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  token TEXT NOT NULL UNIQUE,
  environment TEXT NOT NULL CHECK(environment IN ('sandbox','production')),
  app_version TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  last_push_at TEXT,
  last_error TEXT
);
CREATE INDEX devices_owner ON devices(owner_id);

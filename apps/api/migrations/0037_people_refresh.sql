-- Redoing People lookups (docs/people.md, "Redoing"). `prompt_version` is the version of the
-- prompt an answer came from: a row answered under an older prompt is redone gradually, within the
-- same per-run limits and daily cap. `requested_at` is set when an owner asks to look again; the
-- row is then first in line on the next run, whatever its age or failures.
ALTER TABLE people_sources ADD COLUMN prompt_version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE people_sources ADD COLUMN requested_at TEXT;
ALTER TABLE people_profiles ADD COLUMN prompt_version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE people_profiles ADD COLUMN requested_at TEXT;

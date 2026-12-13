ALTER TABLE poskos ADD COLUMN inherited_at INTEGER;

ALTER TABLE forum_presence ADD COLUMN first_at INTEGER NOT NULL DEFAULT 0;
UPDATE forum_presence SET first_at = updated_at;

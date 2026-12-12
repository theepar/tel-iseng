ALTER TABLE forum_messages ADD COLUMN reply_to INTEGER;

CREATE TABLE forum_presence (
    forum_id   TEXT NOT NULL REFERENCES forums(id) ON DELETE CASCADE,
    device_id  TEXT NOT NULL,
    name       TEXT NOT NULL,
    lat        REAL NOT NULL,
    lng        REAL NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (forum_id, device_id)
);

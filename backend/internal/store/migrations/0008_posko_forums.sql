DROP TABLE IF EXISTS forum_messages;
DROP TABLE IF EXISTS forum_meta;
DROP TABLE IF EXISTS forums;
DROP TABLE IF EXISTS group_messages;
DROP TABLE IF EXISTS group_key_envelopes;

CREATE TABLE forums (
    id            TEXT PRIMARY KEY,
    region_slug   TEXT NOT NULL,
    posko_id      TEXT NOT NULL,
    name          TEXT NOT NULL,
    address       TEXT NOT NULL DEFAULT '',
    description   TEXT NOT NULL DEFAULT '',
    needs         TEXT NOT NULL DEFAULT '',
    lat           REAL NOT NULL,
    lng           REAL NOT NULL,
    status        TEXT NOT NULL CHECK (status IN ('open', 'closed')),
    seq           INTEGER NOT NULL DEFAULT 0,
    message_count INTEGER NOT NULL DEFAULT 0,
    created_at    INTEGER NOT NULL,
    updated_at    INTEGER NOT NULL,
    closed_at     INTEGER
);
CREATE INDEX idx_forums_region_seq ON forums(region_slug, seq);
CREATE INDEX idx_forums_region_status ON forums(region_slug, status);
CREATE INDEX idx_forums_closed ON forums(status, closed_at);

CREATE TABLE forum_messages (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    forum_id   TEXT NOT NULL REFERENCES forums(id) ON DELETE CASCADE,
    device_id  TEXT NOT NULL,
    client_id  TEXT NOT NULL,
    name       TEXT NOT NULL,
    text       TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE (forum_id, device_id, client_id)
);
CREATE INDEX idx_forum_messages_forum ON forum_messages(forum_id, id);
CREATE INDEX idx_forum_messages_created ON forum_messages(created_at);

CREATE TABLE forum_meta (
    key   TEXT PRIMARY KEY,
    value INTEGER NOT NULL
);

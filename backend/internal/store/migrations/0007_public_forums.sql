CREATE TABLE forums (
    id               TEXT PRIMARY KEY,
    region_slug      TEXT NOT NULL,
    device_id        TEXT NOT NULL REFERENCES devices(device_id) ON DELETE CASCADE,
    request_id       TEXT,
    title            TEXT NOT NULL,
    description      TEXT NOT NULL DEFAULT '',
    address          TEXT NOT NULL DEFAULT '',
    lat              REAL NOT NULL,
    lng              REAL NOT NULL,
    status           TEXT NOT NULL CHECK (status IN ('open', 'closed')),
    seq              INTEGER NOT NULL DEFAULT 0,
    message_count    INTEGER NOT NULL DEFAULT 0,
    created_at       INTEGER NOT NULL,
    updated_at       INTEGER NOT NULL,
    last_activity_at INTEGER NOT NULL,
    closed_at        INTEGER
);
CREATE INDEX idx_forums_region_seq ON forums(region_slug, seq);
CREATE INDEX idx_forums_region_status ON forums(region_slug, status);
CREATE INDEX idx_forums_device_status ON forums(device_id, status);
CREATE INDEX idx_forums_activity ON forums(status, last_activity_at);
CREATE INDEX idx_forums_closed ON forums(status, closed_at);
CREATE UNIQUE INDEX idx_forums_request ON forums(device_id, request_id) WHERE request_id IS NOT NULL;

CREATE TABLE forum_messages (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    forum_id   TEXT NOT NULL REFERENCES forums(id) ON DELETE CASCADE,
    device_id  TEXT NOT NULL,
    client_id  TEXT NOT NULL,
    body       BLOB NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE (forum_id, device_id, client_id)
);
CREATE INDEX idx_forum_messages_forum ON forum_messages(forum_id, id);
CREATE INDEX idx_forum_messages_created ON forum_messages(created_at);

CREATE TABLE forum_meta (
    key   TEXT PRIMARY KEY,
    value INTEGER NOT NULL
);

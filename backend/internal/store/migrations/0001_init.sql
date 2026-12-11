-- Devices are anonymous: identified only by a public key generated on the phone.
CREATE TABLE devices (
    device_id  TEXT PRIMARY KEY,
    pubkey     BLOB NOT NULL UNIQUE,
    created_at INTEGER NOT NULL,
    last_seen  INTEGER NOT NULL
);

-- Groups have no admin: every member has the same rights.
CREATE TABLE user_groups (
    id             TEXT PRIMARY KEY,
    name           TEXT NOT NULL,
    secret_enc     BLOB NOT NULL,
    secret_version INTEGER NOT NULL DEFAULT 1,
    created_by     TEXT NOT NULL,
    created_at     INTEGER NOT NULL
);

CREATE TABLE group_members (
    group_id     TEXT NOT NULL REFERENCES user_groups(id) ON DELETE CASCADE,
    device_id    TEXT NOT NULL REFERENCES devices(device_id) ON DELETE CASCADE,
    display_name TEXT NOT NULL,
    joined_at    INTEGER NOT NULL,
    PRIMARY KEY (group_id, device_id)
);
CREATE INDEX idx_group_members_device ON group_members(device_id);

CREATE TABLE group_kick_votes (
    group_id   TEXT NOT NULL REFERENCES user_groups(id) ON DELETE CASCADE,
    target     TEXT NOT NULL,
    voter      TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (group_id, target, voter)
);

-- Visible to members so kicks are transparent.
CREATE TABLE group_events (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    group_id    TEXT NOT NULL REFERENCES user_groups(id) ON DELETE CASCADE,
    type        TEXT NOT NULL,
    actor       TEXT NOT NULL,
    actor_name  TEXT NOT NULL DEFAULT '',
    target      TEXT NOT NULL DEFAULT '',
    target_name TEXT NOT NULL DEFAULT '',
    at          INTEGER NOT NULL
);
CREATE INDEX idx_group_events_group ON group_events(group_id, id);

-- MAGMA-derived data. fresh_until = serve without refetch; expires_at = hard
-- delete (NDA: purge within 7 days).
CREATE TABLE magma_cache (
    key         TEXT PRIMARY KEY,
    value       BLOB NOT NULL,
    updated_at  INTEGER NOT NULL,
    fresh_until INTEGER NOT NULL,
    expires_at  INTEGER NOT NULL
);

-- Signed hazard alerts, relayed by phones over the mesh.
CREATE TABLE alerts (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    kind       TEXT NOT NULL,
    payload    BLOB NOT NULL,
    sig        BLOB NOT NULL,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL
);

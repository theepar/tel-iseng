CREATE TABLE poskos (
    id          TEXT PRIMARY KEY,
    device_id   TEXT NOT NULL,
    request_id  TEXT NOT NULL,
    region_slug TEXT NOT NULL,
    name        TEXT NOT NULL,
    kind        TEXT NOT NULL CHECK (kind IN ('posko', 'assembly_point')),
    address     TEXT NOT NULL,
    latitude    REAL NOT NULL,
    longitude   REAL NOT NULL,
    capacity    INTEGER NOT NULL CHECK (capacity >= 0),
    description TEXT NOT NULL,
    needs       TEXT NOT NULL,
    state       TEXT NOT NULL CHECK (state IN ('published', 'archived')),
    created_at  INTEGER NOT NULL,
    updated_at  INTEGER NOT NULL,
    UNIQUE (device_id, request_id)
);
CREATE INDEX idx_poskos_public ON poskos(region_slug, id) WHERE state = 'published';
CREATE INDEX idx_poskos_device ON poskos(device_id, updated_at);

INSERT INTO poskos (id, device_id, request_id, region_slug, name, kind, address, latitude, longitude,
                    capacity, description, needs, state, created_at, updated_at)
SELECT cs.id, g.created_by, cs.request_id, cs.region_slug, cs.name, cs.kind, cs.address, cs.latitude,
       cs.longitude, cs.capacity, cs.description, cs.needs, cs.state, cs.updated_at, cs.updated_at
FROM community_shelters cs
JOIN user_groups g ON g.id = cs.group_id
WHERE cs.state IN ('published', 'archived');

DROP TABLE community_shelters;
DROP TABLE IF EXISTS group_messages;
DROP TABLE IF EXISTS group_key_envelopes;
DROP TABLE IF EXISTS group_events;
DROP TABLE IF EXISTS group_kick_votes;
DROP TABLE IF EXISTS group_members;
DROP TABLE IF EXISTS user_groups;

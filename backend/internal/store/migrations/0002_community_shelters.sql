CREATE TABLE community_shelters (
    id          TEXT PRIMARY KEY,
    group_id    TEXT NOT NULL REFERENCES user_groups(id) ON DELETE CASCADE,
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
    state       TEXT NOT NULL CHECK (state IN ('pending', 'published', 'archived')),
    updated_at  INTEGER NOT NULL,
    UNIQUE (group_id, request_id)
);
CREATE INDEX idx_community_shelters_public
    ON community_shelters(region_slug, id) WHERE state = 'published';

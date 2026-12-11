-- Crowd-reported road closures. A closure is shown only after two devices
-- confirm it. seq orders visible changes so clients sync with a cursor.
CREATE TABLE road_closures (
    id          TEXT PRIMARY KEY,
    region_slug TEXT NOT NULL,
    kind        TEXT NOT NULL,
    lat         REAL NOT NULL,
    lng         REAL NOT NULL,
    state       TEXT NOT NULL CHECK (state IN ('pending', 'active', 'open', 'expired')),
    seq         INTEGER NOT NULL DEFAULT 0,
    created_at  INTEGER NOT NULL,
    updated_at  INTEGER NOT NULL,
    expires_at  INTEGER NOT NULL
);
CREATE INDEX idx_road_closures_region_seq ON road_closures(region_slug, seq);
CREATE INDEX idx_road_closures_region_state ON road_closures(region_slug, state, expires_at);

CREATE TABLE road_closure_votes (
    closure_id TEXT NOT NULL REFERENCES road_closures(id) ON DELETE CASCADE,
    device_id  TEXT NOT NULL REFERENCES devices(device_id) ON DELETE CASCADE,
    blocked    INTEGER NOT NULL,
    voted_at   INTEGER NOT NULL,
    PRIMARY KEY (closure_id, device_id)
);

-- purged_seq: highest seq deleted by cleanup. A client cursor below it may
-- have missed a removal and must reload the full list.
CREATE TABLE road_closure_meta (
    key   TEXT PRIMARY KEY,
    value INTEGER NOT NULL
);

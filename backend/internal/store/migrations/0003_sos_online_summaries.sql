CREATE TABLE sos_online_summaries (
    id          TEXT PRIMARY KEY,
    region_slug TEXT NOT NULL,
    received_at INTEGER NOT NULL
);
CREATE INDEX idx_sos_online_summaries_region
    ON sos_online_summaries(region_slug, received_at);
CREATE INDEX idx_sos_online_summaries_received_at
    ON sos_online_summaries(received_at);

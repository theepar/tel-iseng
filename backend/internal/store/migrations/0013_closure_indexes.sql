CREATE INDEX IF NOT EXISTS idx_road_closures_seq ON road_closures(seq);
CREATE INDEX IF NOT EXISTS idx_road_closures_state ON road_closures(state, expires_at);

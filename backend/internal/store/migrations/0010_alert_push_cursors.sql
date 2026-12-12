CREATE TABLE alert_push_cursors (
    project TEXT NOT NULL,
    topic   TEXT NOT NULL,
    seq     INTEGER NOT NULL,
    PRIMARY KEY (project, topic)
);

ALTER TABLE user_groups ADD COLUMN invites_enabled INTEGER NOT NULL DEFAULT 1;

ALTER TABLE devices ADD COLUMN enc_pub BLOB;
ALTER TABLE devices ADD COLUMN enc_sig BLOB;

CREATE TABLE group_key_envelopes (
    group_id   TEXT NOT NULL REFERENCES user_groups(id) ON DELETE CASCADE,
    epoch      INTEGER NOT NULL,
    recipient  TEXT NOT NULL,
    sender     TEXT NOT NULL,
    wrapped    BLOB NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (group_id, epoch, recipient)
);
CREATE INDEX idx_group_key_envelopes_recipient ON group_key_envelopes(recipient);

CREATE TABLE group_messages (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    group_id   TEXT NOT NULL REFERENCES user_groups(id) ON DELETE CASCADE,
    client_id  TEXT NOT NULL,
    sender     TEXT NOT NULL,
    epoch      INTEGER NOT NULL,
    nonce      BLOB NOT NULL,
    ciphertext BLOB NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE (group_id, sender, client_id)
);
CREATE INDEX idx_group_messages_group ON group_messages(group_id, id);
CREATE INDEX idx_group_messages_created ON group_messages(created_at);

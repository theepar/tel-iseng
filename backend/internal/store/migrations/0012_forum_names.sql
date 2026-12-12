CREATE INDEX idx_forum_messages_device ON forum_messages(device_id, id);

UPDATE forum_messages SET name = (
    SELECT latest.name FROM forum_messages AS latest
    WHERE latest.device_id = forum_messages.device_id
    ORDER BY latest.id DESC LIMIT 1
);

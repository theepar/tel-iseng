ALTER TABLE user_groups ADD COLUMN code_mode TEXT NOT NULL DEFAULT 'rotating' CHECK (code_mode IN ('rotating', 'fixed'));
ALTER TABLE user_groups ADD COLUMN code_enc BLOB;

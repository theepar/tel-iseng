package chat

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/store"
)

func TestCleanupKeepsKeysStillInUse(t *testing.T) {
	ctx := context.Background()
	db, err := store.Open(ctx, filepath.Join(t.TempDir(), "c.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	now := time.Unix(1_765_436_400, 0)
	svc := NewService(db)
	svc.Now = func() time.Time { return now }

	old := now.Add(-MessageRetention - time.Hour).Unix()
	for _, q := range []string{
		`INSERT INTO devices (device_id, pubkey, created_at, last_seen) VALUES ('dev', x'04', 0, 0)`,
		`INSERT INTO user_groups (id, name, secret_enc, secret_version, created_by, created_at) VALUES ('g', 'G', x'00', 3, 'dev', 0)`,
		`INSERT INTO group_key_envelopes VALUES ('g', 1, 'dev', 'dev', x'01', 0)`,
		`INSERT INTO group_key_envelopes VALUES ('g', 2, 'dev', 'dev', x'01', 0)`,
		`INSERT INTO group_key_envelopes VALUES ('g', 3, 'dev', 'dev', x'01', 0)`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	insert := `INSERT INTO group_messages (group_id, client_id, sender, epoch, nonce, ciphertext, created_at) VALUES ('g', ?, 'dev', ?, x'00', x'00', ?)`
	db.Exec(insert, "old-epoch1", 1, old)
	db.Exec(insert, "new-epoch2", 2, now.Unix())

	if err := svc.Cleanup(ctx); err != nil {
		t.Fatal(err)
	}
	var msgs int
	db.QueryRow(`SELECT COUNT(*) FROM group_messages`).Scan(&msgs)
	if msgs != 1 {
		t.Fatalf("messages left = %d, want 1", msgs)
	}
	rows, _ := db.Query(`SELECT epoch FROM group_key_envelopes ORDER BY epoch`)
	defer rows.Close()
	var epochs []int
	for rows.Next() {
		var e int
		rows.Scan(&e)
		epochs = append(epochs, e)
	}
	if len(epochs) != 2 || epochs[0] != 2 || epochs[1] != 3 {
		t.Fatalf("epochs kept = %v, want [2 3]", epochs)
	}
}

func TestValidClientID(t *testing.T) {
	for id, want := range map[string]bool{
		"msg-0001_a": true, "short": false, "has space1": false, "émoji-0001": false,
		"0123456789012345678901234567890123456789012345678901234567890123":  true,
		"01234567890123456789012345678901234567890123456789012345678901234": false,
	} {
		if validClientID(id) != want {
			t.Errorf("validClientID(%q) = %v", id, !want)
		}
	}
}

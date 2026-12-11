package alerts

import (
	"context"
	"crypto/ed25519"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"path/filepath"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/store"
)

func newStore(t *testing.T) (*Store, *sql.DB) {
	t.Helper()
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "a.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	_, sk, _ := ed25519.GenerateKey(nil)
	return NewStore(db, sk), db
}

func TestVerifyAtAcceptsFreshAlert(t *testing.T) {
	s, _ := newStore(t)
	now := time.Unix(1_765_436_400, 0)
	s.Now = func() time.Time { return now }
	sa, err := s.Add(context.Background(), Alert{Kind: "volcano_level", Code: "MER", From: 3, To: 4})
	if err != nil {
		t.Fatal(err)
	}
	a, ok := VerifyAt(s.PublicKey(), *sa, now.Add(time.Hour))
	if !ok || a.To != 4 {
		t.Fatalf("fresh alert must verify: %+v", a)
	}
}

func TestVerifyAtRejectsExpiredAlert(t *testing.T) {
	s, _ := newStore(t)
	now := time.Unix(1_765_436_400, 0)
	s.Now = func() time.Time { return now }
	sa, _ := s.Add(context.Background(), Alert{Kind: "eruption", Code: "MER"})

	if _, ok := Verify(s.PublicKey(), *sa); !ok {
		t.Fatal("signature alone is still valid")
	}
	if _, ok := VerifyAt(s.PublicKey(), *sa, now.Add(TTL)); ok {
		t.Fatal("alert at its expiry must be rejected")
	}
}

func TestVerifyAtRejectsUnknownVersion(t *testing.T) {
	_, sk, _ := ed25519.GenerateKey(nil)
	now := time.Unix(1_765_436_400, 0)
	payload, _ := json.Marshal(Alert{V: 2, Kind: "eruption", TS: now.Unix(), Exp: now.Add(TTL).Unix()})
	sa := Signed{
		Payload: base64.StdEncoding.EncodeToString(payload),
		Sig:     base64.StdEncoding.EncodeToString(ed25519.Sign(sk, payload)),
	}
	pub := base64.StdEncoding.EncodeToString(sk.Public().(ed25519.PublicKey))
	if _, ok := VerifyAt(pub, sa, now); ok {
		t.Fatal("unknown payload version must be rejected")
	}
}

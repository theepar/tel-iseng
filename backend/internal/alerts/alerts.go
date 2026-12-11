// Package alerts signs hazard alerts with the server's Ed25519 key. Phones
// bundle the public key and relay alerts over the mesh; a phone drops any
// ALERT whose signature does not verify, so nobody can inject a fake
// "Level IV" warning.
//
// The signature covers the exact payload bytes. Clients must verify the
// base64-decoded payload as received and only then parse it as JSON.
package alerts

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"time"
)

// Alert payload. Kept small so payload + signature fit in a 512-byte mesh
// packet. Only data already shown to users is included.
type Alert struct {
	V         int      `json:"v"`
	ID        string   `json:"id"`
	Kind      string   `json:"kind"` // volcano_level, eruption, earthquake, ground_movement
	TS        int64    `json:"ts"`
	Exp       int64    `json:"exp"`
	Code      string   `json:"code,omitempty"`
	Name      string   `json:"name,omitempty"`
	From      int      `json:"from,omitempty"`
	To        int      `json:"to,omitempty"`
	RadiusKm  *float64 `json:"radius_km,omitempty"`
	Magnitude *float64 `json:"mag,omitempty"`
	Tsunami   bool     `json:"tsunami,omitempty"`
	Lat       *float64 `json:"lat,omitempty"`
	Lng       *float64 `json:"lng,omitempty"`
	Src       string   `json:"src"`
}

// TTL is how long an alert stays relevant (and stored).
const TTL = 24 * time.Hour

type Signed struct {
	Seq     int64  `json:"seq"`
	Payload string `json:"payload"` // base64 of the signed JSON bytes
	Sig     string `json:"sig"`     // base64 Ed25519 signature
}

type Store struct {
	db  *sql.DB
	key ed25519.PrivateKey
	Now func() time.Time
}

func NewStore(db *sql.DB, key ed25519.PrivateKey) *Store {
	return &Store{db: db, key: key, Now: time.Now}
}

// PublicKey returns the base64 public key that the app bundles.
func (s *Store) PublicKey() string {
	return base64.StdEncoding.EncodeToString(s.key.Public().(ed25519.PublicKey))
}

// Add fills id/ts/exp, signs and stores the alert.
func (s *Store) Add(ctx context.Context, a Alert) (*Signed, error) {
	now := s.Now()
	id := make([]byte, 8)
	rand.Read(id)
	a.V, a.ID, a.TS, a.Exp = 1, hex.EncodeToString(id), now.Unix(), now.Add(TTL).Unix()
	if a.Src == "" {
		a.Src = "PVMBG/MAGMA"
	}
	payload, err := json.Marshal(a)
	if err != nil {
		return nil, err
	}
	sig := ed25519.Sign(s.key, payload)
	res, err := s.db.ExecContext(ctx,
		`INSERT INTO alerts (kind, payload, sig, created_at, expires_at) VALUES (?, ?, ?, ?, ?)`,
		a.Kind, payload, sig, a.TS, a.Exp)
	if err != nil {
		return nil, err
	}
	seq, _ := res.LastInsertId()
	return &Signed{Seq: seq, Payload: base64.StdEncoding.EncodeToString(payload), Sig: base64.StdEncoding.EncodeToString(sig)}, nil
}

// List returns unexpired alerts with seq > after, oldest first.
func (s *Store) List(ctx context.Context, after int64) ([]Signed, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, payload, sig FROM alerts WHERE id > ? AND expires_at > ? ORDER BY id LIMIT 100`,
		after, s.Now().Unix())
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Signed{}
	for rows.Next() {
		var seq int64
		var payload, sig []byte
		if err := rows.Scan(&seq, &payload, &sig); err != nil {
			return nil, err
		}
		out = append(out, Signed{Seq: seq, Payload: base64.StdEncoding.EncodeToString(payload), Sig: base64.StdEncoding.EncodeToString(sig)})
	}
	return out, rows.Err()
}

// PurgeExpired deletes alerts past their expiry.
func (s *Store) PurgeExpired(ctx context.Context) (int64, error) {
	res, err := s.db.ExecContext(ctx, `DELETE FROM alerts WHERE expires_at <= ?`, s.Now().Unix())
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// PurgeAll deletes every alert (MAGMA data purge request).
func (s *Store) PurgeAll(ctx context.Context) (int64, error) {
	res, err := s.db.ExecContext(ctx, `DELETE FROM alerts`)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// Verify checks a Signed alert against a base64 public key and returns the
// decoded alert. Reference implementation for the app.
func Verify(pubB64 string, sa Signed) (*Alert, bool) {
	pub, err1 := base64.StdEncoding.DecodeString(pubB64)
	payload, err2 := base64.StdEncoding.DecodeString(sa.Payload)
	sig, err3 := base64.StdEncoding.DecodeString(sa.Sig)
	if err1 != nil || err2 != nil || err3 != nil || len(pub) != ed25519.PublicKeySize {
		return nil, false
	}
	if !ed25519.Verify(pub, payload, sig) {
		return nil, false
	}
	var a Alert
	if json.Unmarshal(payload, &a) != nil {
		return nil, false
	}
	return &a, true
}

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

type Alert struct {
	V         int      `json:"v"`
	ID        string   `json:"id"`
	Kind      string   `json:"kind"`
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

const TTL = 24 * time.Hour

type Signed struct {
	Seq     int64  `json:"seq"`
	Payload string `json:"payload"`
	Sig     string `json:"sig"`
}

type Store struct {
	db  *sql.DB
	key ed25519.PrivateKey
	Now func() time.Time
}

func NewStore(db *sql.DB, key ed25519.PrivateKey) *Store {
	return &Store{db: db, key: key, Now: time.Now}
}

func (s *Store) PublicKey() string {
	return base64.StdEncoding.EncodeToString(s.key.Public().(ed25519.PublicKey))
}

func (s *Store) Add(ctx context.Context, a Alert) (*Signed, error) {
	now := s.Now()
	id := make([]byte, 8)
	if _, err := rand.Read(id); err != nil {
		return nil, err
	}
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

func (s *Store) PurgeExpired(ctx context.Context) (int64, error) {
	res, err := s.db.ExecContext(ctx, `DELETE FROM alerts WHERE expires_at <= ?`, s.Now().Unix())
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

func (s *Store) PurgeAll(ctx context.Context) (int64, error) {
	res, err := s.db.ExecContext(ctx, `DELETE FROM alerts`)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// Expired reports whether the alert is past its expiry time. An alert with no
// expiry (Exp == 0) counts as expired: the server always sets one.
func (a *Alert) Expired(now time.Time) bool {
	return a.Exp <= now.Unix()
}

// VerifyAt checks the signature like Verify, then also rejects unknown payload
// versions and alerts that expired at or before now, so an old signed alert
// cannot be replayed as a current warning.
func VerifyAt(pubB64 string, sa Signed, now time.Time) (*Alert, bool) {
	a, ok := Verify(pubB64, sa)
	if !ok || a.V != 1 || a.Expired(now) {
		return nil, false
	}
	return a, true
}

// Verify checks only the Ed25519 signature and that the payload is valid JSON.
// Use VerifyAt to also enforce version and expiry.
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

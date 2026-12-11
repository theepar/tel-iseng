// Package chat stores the end-to-end encrypted group forum.
//
// The server never sees a chat key or plaintext. Each device publishes an
// X25519 encryption key signed by its identity key. A member generates the
// group key for an epoch (epoch = the group's secret_version, which changes
// whenever someone leaves or is kicked) and uploads one wrapped copy per
// member. Messages are opaque ciphertext tagged with the epoch they use.
package chat

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"errors"
	"strings"
	"time"
)

const (
	EncKeySize       = 32
	MaxWrapped       = 512
	MaxCiphertext    = 16 << 10
	MinCiphertext    = 16
	MaxEnvelopes     = 100
	PageSize         = 200
	MessageRetention = 30 * 24 * time.Hour
)

var (
	ErrNotFound       = errors.New("not_found")
	ErrInvalid        = errors.New("invalid_request")
	ErrBadEncKey      = errors.New("invalid_enc_key")
	ErrUnknownEpoch   = errors.New("unknown_key_epoch")
	ErrEpochTaken     = errors.New("key_epoch_taken")
	ErrNoRecipientKey = errors.New("recipient_without_enc_key")
)

type Service struct {
	db  *sql.DB
	Now func() time.Time
}

func NewService(db *sql.DB) *Service {
	return &Service{db: db, Now: time.Now}
}

type Envelope struct {
	Epoch     int    `json:"epoch"`
	Sender    string `json:"sender"`
	Recipient string `json:"recipient,omitempty"`
	Wrapped   string `json:"wrapped"`
}

type KeyState struct {
	CurrentEpoch int        `json:"current_epoch"`
	Envelopes    []Envelope `json:"envelopes"`
	Missing      []string   `json:"missing"`
}

type WrappedKey struct {
	Recipient string `json:"recipient"`
	Wrapped   string `json:"wrapped"`
}

type KeyUpload struct {
	Epoch     int          `json:"epoch"`
	Envelopes []WrappedKey `json:"envelopes"`
}

type Post struct {
	ClientID   string `json:"client_id"`
	Epoch      int    `json:"epoch"`
	Nonce      string `json:"nonce"`
	Ciphertext string `json:"ciphertext"`
}

type Message struct {
	ID         int64  `json:"id"`
	ClientID   string `json:"client_id"`
	Sender     string `json:"sender"`
	Epoch      int    `json:"epoch"`
	Nonce      string `json:"nonce"`
	Ciphertext string `json:"ciphertext"`
	CreatedAt  int64  `json:"created_at"`
}

// EncKeyString is what a device signs with its identity key to bind its
// encryption key. Clients verify the same signature before wrapping a key.
func EncKeyString(deviceID string, encPub []byte) string {
	return strings.Join([]string{"tel-iseng-v1", "enc-key", deviceID, base64.StdEncoding.EncodeToString(encPub)}, "\n")
}

func (s *Service) SetEncKey(ctx context.Context, deviceID string, encPub, sig []byte) error {
	if len(encPub) != EncKeySize || len(sig) == 0 {
		return ErrBadEncKey
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	var raw, old []byte
	if err := tx.QueryRowContext(ctx, `SELECT pubkey, enc_pub FROM devices WHERE device_id = ?`, deviceID).Scan(&raw, &old); err != nil {
		return err
	}
	pub, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), raw)
	if err != nil {
		return err
	}
	digest := sha256.Sum256([]byte(EncKeyString(deviceID, encPub)))
	if !ecdsa.VerifyASN1(pub, digest[:], sig) {
		return ErrBadEncKey
	}
	if string(old) == string(encPub) {
		return nil
	}
	if _, err := tx.ExecContext(ctx, `UPDATE devices SET enc_pub = ?, enc_sig = ? WHERE device_id = ?`, encPub, sig, deviceID); err != nil {
		return err
	}
	// Copies wrapped for the old key are useless now; drop them so members re-wrap.
	if _, err := tx.ExecContext(ctx, `DELETE FROM group_key_envelopes WHERE recipient = ?`, deviceID); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Service) Keys(ctx context.Context, deviceID, groupID string) (*KeyState, error) {
	epoch, err := currentEpoch(ctx, s.db, groupID, deviceID)
	if err != nil {
		return nil, err
	}
	st := &KeyState{CurrentEpoch: epoch, Envelopes: []Envelope{}, Missing: []string{}}

	rows, err := s.db.QueryContext(ctx,
		`SELECT epoch, sender, wrapped FROM group_key_envelopes WHERE group_id = ? AND recipient = ? ORDER BY epoch`,
		groupID, deviceID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	holdsCurrent := false
	for rows.Next() {
		var e Envelope
		var wrapped []byte
		if err := rows.Scan(&e.Epoch, &e.Sender, &wrapped); err != nil {
			return nil, err
		}
		e.Wrapped = base64.StdEncoding.EncodeToString(wrapped)
		holdsCurrent = holdsCurrent || e.Epoch == epoch
		st.Envelopes = append(st.Envelopes, e)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()

	if !holdsCurrent {
		return st, nil
	}
	missing, err := s.db.QueryContext(ctx,
		`SELECT m.device_id FROM group_members m JOIN devices d ON d.device_id = m.device_id
		 WHERE m.group_id = ? AND d.enc_pub IS NOT NULL
		   AND NOT EXISTS (SELECT 1 FROM group_key_envelopes e
		                   WHERE e.group_id = m.group_id AND e.epoch = ? AND e.recipient = m.device_id)
		 ORDER BY m.joined_at, m.rowid`, groupID, epoch)
	if err != nil {
		return nil, err
	}
	defer missing.Close()
	for missing.Next() {
		var id string
		if err := missing.Scan(&id); err != nil {
			return nil, err
		}
		st.Missing = append(st.Missing, id)
	}
	return st, missing.Err()
}

// PutKeys stores wrapped copies of an epoch's group key. The first uploader of
// an epoch must be on the current epoch and include a copy for itself; after
// that only members who already hold the key may wrap it for others.
func (s *Service) PutKeys(ctx context.Context, deviceID, groupID string, up KeyUpload) (int, error) {
	if len(up.Envelopes) == 0 || len(up.Envelopes) > MaxEnvelopes {
		return 0, ErrInvalid
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()

	epoch, err := currentEpoch(ctx, tx, groupID, deviceID)
	if err != nil {
		return 0, err
	}
	if up.Epoch < 1 || up.Epoch > epoch {
		return 0, ErrUnknownEpoch
	}
	var existing int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM group_key_envelopes WHERE group_id = ? AND epoch = ?`,
		groupID, up.Epoch).Scan(&existing); err != nil {
		return 0, err
	}
	if existing == 0 {
		if up.Epoch != epoch || !includes(up.Envelopes, deviceID) {
			return 0, ErrUnknownEpoch
		}
	} else if !holds(ctx, tx, groupID, up.Epoch, deviceID) {
		return 0, ErrEpochTaken
	}

	now := s.Now().Unix()
	stored := 0
	for _, env := range up.Envelopes {
		wrapped, err := base64.StdEncoding.DecodeString(env.Wrapped)
		if err != nil || len(wrapped) == 0 || len(wrapped) > MaxWrapped {
			return 0, ErrInvalid
		}
		var hasKey bool
		err = tx.QueryRowContext(ctx,
			`SELECT d.enc_pub IS NOT NULL FROM group_members m JOIN devices d ON d.device_id = m.device_id
			 WHERE m.group_id = ? AND m.device_id = ?`, groupID, env.Recipient).Scan(&hasKey)
		if errors.Is(err, sql.ErrNoRows) {
			return 0, ErrNotFound
		}
		if err != nil {
			return 0, err
		}
		if !hasKey {
			return 0, ErrNoRecipientKey
		}
		res, err := tx.ExecContext(ctx,
			`INSERT OR IGNORE INTO group_key_envelopes (group_id, epoch, recipient, sender, wrapped, created_at)
			 VALUES (?, ?, ?, ?, ?, ?)`, groupID, up.Epoch, env.Recipient, deviceID, wrapped, now)
		if err != nil {
			return 0, err
		}
		n, _ := res.RowsAffected()
		stored += int(n)
	}
	return stored, tx.Commit()
}

func (s *Service) Post(ctx context.Context, deviceID, groupID string, p Post) (*Message, error) {
	if !validClientID(p.ClientID) {
		return nil, ErrInvalid
	}
	nonce, err := base64.StdEncoding.DecodeString(p.Nonce)
	if err != nil || (len(nonce) != 12 && len(nonce) != 24) {
		return nil, ErrInvalid
	}
	ct, err := base64.StdEncoding.DecodeString(p.Ciphertext)
	if err != nil || len(ct) < MinCiphertext || len(ct) > MaxCiphertext {
		return nil, ErrInvalid
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if _, err := currentEpoch(ctx, tx, groupID, deviceID); err != nil {
		return nil, err
	}
	if !holds(ctx, tx, groupID, p.Epoch, deviceID) {
		return nil, ErrUnknownEpoch
	}
	if _, err := tx.ExecContext(ctx,
		`INSERT OR IGNORE INTO group_messages (group_id, client_id, sender, epoch, nonce, ciphertext, created_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?)`, groupID, p.ClientID, deviceID, p.Epoch, nonce, ct, s.Now().Unix()); err != nil {
		return nil, err
	}
	m, err := scanMessage(tx.QueryRowContext(ctx,
		`SELECT id, client_id, sender, epoch, nonce, ciphertext, created_at FROM group_messages
		 WHERE group_id = ? AND sender = ? AND client_id = ?`, groupID, deviceID, p.ClientID))
	if err != nil {
		return nil, err
	}
	return m, tx.Commit()
}

func (s *Service) List(ctx context.Context, deviceID, groupID string, after int64) ([]Message, error) {
	if _, err := currentEpoch(ctx, s.db, groupID, deviceID); err != nil {
		return nil, err
	}
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, client_id, sender, epoch, nonce, ciphertext, created_at FROM group_messages
		 WHERE group_id = ? AND id > ? ORDER BY id LIMIT ?`, groupID, after, PageSize)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Message{}
	for rows.Next() {
		m, err := scanMessage(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *m)
	}
	return out, rows.Err()
}

// Cleanup drops old messages, then key copies for past epochs no message uses.
func (s *Service) Cleanup(ctx context.Context) error {
	cutoff := s.Now().Add(-MessageRetention).Unix()
	if _, err := s.db.ExecContext(ctx, `DELETE FROM group_messages WHERE created_at < ?`, cutoff); err != nil {
		return err
	}
	_, err := s.db.ExecContext(ctx,
		`DELETE FROM group_key_envelopes
		 WHERE epoch < (SELECT g.secret_version FROM user_groups g WHERE g.id = group_key_envelopes.group_id)
		   AND NOT EXISTS (SELECT 1 FROM group_messages m
		                   WHERE m.group_id = group_key_envelopes.group_id AND m.epoch = group_key_envelopes.epoch)`)
	return err
}

type querier interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

type scanner interface {
	Scan(dest ...any) error
}

// currentEpoch returns the group's key epoch, or ErrNotFound when the device
// is not a member (non-members must not learn the group exists).
func currentEpoch(ctx context.Context, q querier, groupID, deviceID string) (int, error) {
	var epoch int
	err := q.QueryRowContext(ctx,
		`SELECT g.secret_version FROM user_groups g JOIN group_members m ON m.group_id = g.id
		 WHERE g.id = ? AND m.device_id = ?`, groupID, deviceID).Scan(&epoch)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, ErrNotFound
	}
	return epoch, err
}

func holds(ctx context.Context, q querier, groupID string, epoch int, deviceID string) bool {
	var n int
	q.QueryRowContext(ctx, `SELECT COUNT(*) FROM group_key_envelopes WHERE group_id = ? AND epoch = ? AND recipient = ?`,
		groupID, epoch, deviceID).Scan(&n)
	return n > 0
}

func includes(envs []WrappedKey, deviceID string) bool {
	for _, e := range envs {
		if e.Recipient == deviceID {
			return true
		}
	}
	return false
}

func validClientID(id string) bool {
	if len(id) < 8 || len(id) > 64 {
		return false
	}
	for _, r := range id {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_') {
			return false
		}
	}
	return true
}

func scanMessage(row scanner) (*Message, error) {
	var m Message
	var nonce, ct []byte
	if err := row.Scan(&m.ID, &m.ClientID, &m.Sender, &m.Epoch, &nonce, &ct, &m.CreatedAt); err != nil {
		return nil, err
	}
	m.Nonce = base64.StdEncoding.EncodeToString(nonce)
	m.Ciphertext = base64.StdEncoding.EncodeToString(ct)
	return &m, nil
}

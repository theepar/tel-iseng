package auth

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"database/sql"
	"encoding/base32"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/httpx"
)

const (
	HeaderDeviceID  = "X-Device-Id"
	HeaderTimestamp = "X-Timestamp"
	HeaderSignature = "X-Signature"

	signPrefix = "tel-iseng-v1"
)

var b32 = base32.StdEncoding.WithPadding(base32.NoPadding)

func DeviceID(pub *ecdsa.PublicKey) string {
	raw, _ := pub.Bytes()
	sum := sha256.Sum256(raw)
	return strings.ToLower(b32.EncodeToString(sum[:]))[:16]
}

func ParsePublicKey(b []byte) (*ecdsa.PublicKey, error) {
	if len(b) == 65 && b[0] == 4 {
		return ecdsa.ParseUncompressedPublicKey(elliptic.P256(), b)
	}
	k, err := x509.ParsePKIXPublicKey(b)
	if err != nil {
		return nil, fmt.Errorf("parse public key: %w", err)
	}
	pub, ok := k.(*ecdsa.PublicKey)
	if !ok || pub.Curve != elliptic.P256() {
		return nil, errors.New("public key must be EC P-256")
	}
	return pub, nil
}

func StringToSign(method, requestURI, ts, deviceID string, body []byte) string {
	sum := sha256.Sum256(body)
	return strings.Join([]string{signPrefix, method, requestURI, ts, deviceID, hex.EncodeToString(sum[:])}, "\n")
}

func SignRequest(req *http.Request, body []byte, priv *ecdsa.PrivateKey, now time.Time) error {
	id := DeviceID(&priv.PublicKey)
	ts := strconv.FormatInt(now.Unix(), 10)
	digest := sha256.Sum256([]byte(StringToSign(req.Method, req.URL.RequestURI(), ts, id, body)))
	sig, err := ecdsa.SignASN1(rand.Reader, priv, digest[:])
	if err != nil {
		return err
	}
	req.Header.Set(HeaderDeviceID, id)
	req.Header.Set(HeaderTimestamp, ts)
	req.Header.Set(HeaderSignature, base64.StdEncoding.EncodeToString(sig))
	return nil
}

type ctxKey struct{}

func DeviceFrom(ctx context.Context) string {
	id, _ := ctx.Value(ctxKey{}).(string)
	return id
}

func WithDevice(ctx context.Context, id string) context.Context {
	return context.WithValue(ctx, ctxKey{}, id)
}

type Auth struct {
	db      *sql.DB
	Now     func() time.Time
	MaxSkew time.Duration

	mu    sync.Mutex
	seen  map[[32]byte]int64
	calls int
}

func New(db *sql.DB) *Auth {
	return &Auth{db: db, Now: time.Now, MaxSkew: 5 * time.Minute, seen: map[[32]byte]int64{}}
}

var (
	errUnsigned      = errors.New("unsigned")
	errBadTimestamp  = errors.New("bad_timestamp")
	errBadSignature  = errors.New("bad_signature")
	errReplayed      = errors.New("replayed")
	errNotRegistered = errors.New("device_not_registered")
)

func (a *Auth) verify(r *http.Request, body []byte, pub *ecdsa.PublicKey, id string) error {
	ts := r.Header.Get(HeaderTimestamp)
	sigB64 := r.Header.Get(HeaderSignature)
	if ts == "" || sigB64 == "" {
		return errUnsigned
	}
	unix, err := strconv.ParseInt(ts, 10, 64)
	if err != nil {
		return errBadTimestamp
	}
	now := a.Now()
	if d := now.Sub(time.Unix(unix, 0)); d > a.MaxSkew || d < -a.MaxSkew {
		return errBadTimestamp
	}
	sig, err := base64.StdEncoding.DecodeString(sigB64)
	if err != nil {
		return errBadSignature
	}
	digest := sha256.Sum256([]byte(StringToSign(r.Method, r.URL.RequestURI(), ts, id, body)))
	if !ecdsa.VerifyASN1(pub, digest[:], sig) {
		return errBadSignature
	}
	if !a.markSeen(sig, now) {
		return errReplayed
	}
	return nil
}

func (a *Auth) markSeen(sig []byte, now time.Time) bool {
	key := sha256.Sum256(sig)
	a.mu.Lock()
	defer a.mu.Unlock()

	a.calls++
	if a.calls%512 == 0 {
		for k, exp := range a.seen {
			if exp < now.Unix() {
				delete(a.seen, k)
			}
		}
	}
	if exp, ok := a.seen[key]; ok && exp >= now.Unix() {
		return false
	}
	a.seen[key] = now.Add(2 * a.MaxSkew).Unix()
	return true
}

func readBody(r *http.Request) ([]byte, error) {
	body, err := io.ReadAll(r.Body)
	if err != nil {
		return nil, err
	}
	r.Body = io.NopCloser(bytes.NewReader(body))
	return body, nil
}

func writeAuthError(w http.ResponseWriter, err error) {
	status := http.StatusUnauthorized
	if errors.Is(err, errReplayed) {
		status = http.StatusConflict
	}
	httpx.Error(w, status, err.Error(), "")
}

func (a *Auth) Register(w http.ResponseWriter, r *http.Request) {
	body, err := readBody(r)
	if err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", "")
		return
	}
	var req struct {
		PublicKey string `json:"public_key"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	der, err := base64.StdEncoding.DecodeString(req.PublicKey)
	if err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_public_key", "")
		return
	}
	pub, err := ParsePublicKey(der)
	if err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_public_key", err.Error())
		return
	}
	id := DeviceID(pub)
	if r.Header.Get(HeaderDeviceID) != id {
		httpx.Error(w, http.StatusUnauthorized, "device_id_mismatch", "X-Device-Id must be derived from public_key")
		return
	}
	if err := a.verify(r, body, pub, id); err != nil {
		writeAuthError(w, err)
		return
	}

	raw, _ := pub.Bytes()
	now := a.Now().Unix()
	_, err = a.db.ExecContext(r.Context(),
		`INSERT INTO devices (device_id, pubkey, created_at, last_seen) VALUES (?, ?, ?, ?)
		 ON CONFLICT(device_id) DO UPDATE SET last_seen = excluded.last_seen`,
		id, raw, now, now)
	if err != nil {
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]string{"device_id": id})
}

var (
	errInternal = errors.New("internal")
	errBadBody  = errors.New("bad_body")
)

// Identify checks the device signature headers and returns the device ID.
// The error text is the client-facing error code.
func (a *Auth) Identify(r *http.Request) (string, error) {
	id := r.Header.Get(HeaderDeviceID)
	if id == "" {
		return "", errUnsigned
	}
	var raw []byte
	err := a.db.QueryRowContext(r.Context(), `SELECT pubkey FROM devices WHERE device_id = ?`, id).Scan(&raw)
	if errors.Is(err, sql.ErrNoRows) {
		return "", errNotRegistered
	}
	if err != nil {
		return "", errInternal
	}
	pub, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), raw)
	if err != nil {
		return "", errInternal
	}
	body, err := readBody(r)
	if err != nil {
		return "", errBadBody
	}
	if err := a.verify(r, body, pub, id); err != nil {
		return "", err
	}

	now := a.Now().Unix()
	a.db.ExecContext(r.Context(),
		`UPDATE devices SET last_seen = ? WHERE device_id = ? AND last_seen < ?`, now, id, now-600)
	return id, nil
}

func (a *Auth) Require(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id, err := a.Identify(r)
		switch {
		case errors.Is(err, errInternal):
			httpx.Error(w, http.StatusInternalServerError, "internal", "")
			return
		case errors.Is(err, errBadBody):
			httpx.Error(w, http.StatusBadRequest, "bad_body", "")
			return
		case err != nil:
			writeAuthError(w, err)
			return
		}
		next.ServeHTTP(w, r.WithContext(WithDevice(r.Context(), id)))
	})
}

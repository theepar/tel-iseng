package groups

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/theepar/tel-iseng/backend/internal/seal"
)

const (
	MaxMembers         = 100
	MaxGroupsPerDevice = 20
	MaxDisplayName     = 24
	MaxGroupName       = 40
	KickVoteTTL        = 30 * time.Minute
	VoucherTTL         = 72 * time.Hour
	EventRetention     = 30 * 24 * time.Hour
)

var (
	ErrNotFound     = errors.New("not_found")
	ErrInvalidCode  = errors.New("invalid_code")
	ErrBadVoucher   = errors.New("invalid_voucher")
	ErrInvalidName  = errors.New("invalid_name")
	ErrGroupFull    = errors.New("group_full")
	ErrTooMany      = errors.New("too_many_groups")
	ErrSelfKick     = errors.New("cannot_kick_self")
	ErrNotMember    = errors.New("target_not_member")
	ErrMissingProof = errors.New("code_or_voucher_required")
	ErrInvitesOff   = errors.New("invites_disabled")
)

type Service struct {
	db   *sql.DB
	seal *seal.Sealer
	Now  func() time.Time
}

func VoucherString(groupID, newDeviceID string, ts int64) string {
	return strings.Join([]string{"tel-iseng-v1", "join", groupID, newDeviceID, strconv.FormatInt(ts, 10)}, "\n")
}

func NewService(db *sql.DB, s *seal.Sealer) *Service {
	return &Service{db: db, seal: s, Now: time.Now}
}

func DefaultDisplayName(deviceID string) string {
	return "Warga-" + strings.ToUpper(deviceID[:4])
}

func cleanName(name string, max int) (string, error) {
	name = strings.Join(strings.Fields(name), " ")
	if utf8.RuneCountInString(name) > max {
		return "", ErrInvalidName
	}
	for _, r := range name {
		if unicode.IsControl(r) {
			return "", ErrInvalidName
		}
	}
	return name, nil
}

func newID() string {
	b := make([]byte, 7)
	rand.Read(b)
	return strings.ToLower(b32.EncodeToString(b))[:10]
}

func newSecret() []byte {
	b := make([]byte, 32)
	rand.Read(b)
	return b
}

func (s *Service) displayName(deviceID, name string) (string, error) {
	name, err := cleanName(name, MaxDisplayName)
	if err != nil {
		return "", err
	}
	if name == "" {
		name = DefaultDisplayName(deviceID)
	}
	return name, nil
}

func (s *Service) Create(ctx context.Context, deviceID, groupName, displayName string) (*Group, error) {
	groupName, err := cleanName(groupName, MaxGroupName)
	if err != nil || groupName == "" {
		return nil, ErrInvalidName
	}
	displayName, err = s.displayName(deviceID, displayName)
	if err != nil {
		return nil, err
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	if err := checkGroupLimit(ctx, tx, deviceID); err != nil {
		return nil, err
	}

	id := newID()
	now := s.Now().Unix()
	_, err = tx.ExecContext(ctx,
		`INSERT INTO user_groups (id, name, secret_enc, secret_version, created_by, created_at) VALUES (?, ?, ?, 1, ?, ?)`,
		id, groupName, s.seal.Seal(newSecret(), []byte(id)), deviceID, now)
	if err != nil {
		return nil, err
	}
	if _, err := tx.ExecContext(ctx,
		`INSERT INTO group_members (group_id, device_id, display_name, joined_at) VALUES (?, ?, ?, ?)`,
		id, deviceID, displayName, now); err != nil {
		return nil, err
	}
	if err := addEvent(ctx, tx, id, "create", deviceID, displayName, "", "", now); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return s.Get(ctx, deviceID, id)
}

func (s *Service) Join(ctx context.Context, deviceID string, req JoinRequest) (*Group, error) {
	displayName, err := s.displayName(deviceID, req.DisplayName)
	if err != nil {
		return nil, err
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	secret, _, err := s.secret(ctx, tx, req.GroupID)
	if err != nil {

		if errors.Is(err, ErrNotFound) {
			return nil, ErrInvalidCode
		}
		return nil, err
	}

	if !invitesEnabled(ctx, tx, req.GroupID) {
		if isMember(ctx, tx, req.GroupID, deviceID) {
			tx.Rollback()
			return s.Get(ctx, deviceID, req.GroupID)
		}
		return nil, ErrInvitesOff
	}

	now := s.Now()
	switch {
	case req.Code != "":
		if !VerifyCode(secret, req.Code, now) {
			return nil, ErrInvalidCode
		}
	case req.Voucher != nil:
		if err := s.checkVoucher(ctx, tx, req.GroupID, deviceID, *req.Voucher, now); err != nil {
			return nil, err
		}
	default:
		return nil, ErrMissingProof
	}

	if isMember(ctx, tx, req.GroupID, deviceID) {
		tx.Rollback()
		return s.Get(ctx, deviceID, req.GroupID)
	}
	if err := checkGroupLimit(ctx, tx, deviceID); err != nil {
		return nil, err
	}
	var count int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM group_members WHERE group_id = ?`, req.GroupID).Scan(&count); err != nil {
		return nil, err
	}
	if count >= MaxMembers {
		return nil, ErrGroupFull
	}

	if _, err := tx.ExecContext(ctx,
		`INSERT INTO group_members (group_id, device_id, display_name, joined_at) VALUES (?, ?, ?, ?)`,
		req.GroupID, deviceID, displayName, now.Unix()); err != nil {
		return nil, err
	}
	actor, actorName := deviceID, displayName
	target, targetName := "", ""
	if req.Voucher != nil {
		actor, actorName = req.Voucher.By, memberName(ctx, tx, req.GroupID, req.Voucher.By)
		target, targetName = deviceID, displayName
	}
	if err := addEvent(ctx, tx, req.GroupID, "join", actor, actorName, target, targetName, now.Unix()); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return s.Get(ctx, deviceID, req.GroupID)
}

func (s *Service) checkVoucher(ctx context.Context, tx *sql.Tx, groupID, newDevice string, v Voucher, now time.Time) error {
	age := now.Sub(time.Unix(v.TS, 0))
	if age > VoucherTTL || age < -5*time.Minute {
		return ErrBadVoucher
	}

	var joinedAt int64
	var rawKey []byte
	err := tx.QueryRowContext(ctx,
		`SELECT m.joined_at, d.pubkey FROM group_members m JOIN devices d ON d.device_id = m.device_id
		 WHERE m.group_id = ? AND m.device_id = ?`, groupID, v.By).Scan(&joinedAt, &rawKey)
	if err != nil || joinedAt > v.TS {
		return ErrBadVoucher
	}
	pub, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), rawKey)
	if err != nil {
		return ErrBadVoucher
	}
	sig, err := base64.StdEncoding.DecodeString(v.Sig)
	if err != nil {
		return ErrBadVoucher
	}
	digest := sha256.Sum256([]byte(VoucherString(groupID, newDevice, v.TS)))
	if !ecdsa.VerifyASN1(pub, digest[:], sig) {
		return ErrBadVoucher
	}

	var kicked int
	tx.QueryRowContext(ctx,
		`SELECT COUNT(*) FROM group_events WHERE group_id = ? AND type = 'kick' AND target = ? AND at >= ?`,
		groupID, newDevice, v.TS).Scan(&kicked)
	if kicked > 0 {
		return ErrBadVoucher
	}
	return nil
}

func (s *Service) Get(ctx context.Context, deviceID, groupID string) (*Group, error) {
	if !isMember(ctx, s.db, groupID, deviceID) {
		return nil, ErrNotFound
	}
	g := &Group{ID: groupID}
	var enc []byte
	err := s.db.QueryRowContext(ctx,
		`SELECT name, secret_enc, secret_version, invites_enabled, created_at FROM user_groups WHERE id = ?`, groupID).
		Scan(&g.Name, &enc, &g.SecretVersion, &g.InvitesEnabled, &g.CreatedAt)
	if err != nil {
		return nil, err
	}
	secret, err := s.seal.Open(enc, []byte(groupID))
	if err != nil {
		return nil, fmt.Errorf("open group secret: %w", err)
	}
	g.Secret = base64.StdEncoding.EncodeToString(secret)

	rows, err := s.db.QueryContext(ctx,
		`SELECT m.device_id, m.display_name, m.joined_at, d.pubkey, d.enc_pub, d.enc_sig
		 FROM group_members m JOIN devices d ON d.device_id = m.device_id
		 WHERE m.group_id = ? ORDER BY m.joined_at, m.rowid`, groupID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var m Member
		var pub, encPub, encSig []byte
		if err := rows.Scan(&m.DeviceID, &m.DisplayName, &m.JoinedAt, &pub, &encPub, &encSig); err != nil {
			return nil, err
		}
		m.PubKey = base64.StdEncoding.EncodeToString(pub)
		if len(encPub) > 0 {
			m.EncPub = base64.StdEncoding.EncodeToString(encPub)
			m.EncSig = base64.StdEncoding.EncodeToString(encSig)
		}
		g.Members = append(g.Members, m)
	}
	return g, rows.Err()
}

func (s *Service) Mine(ctx context.Context, deviceID string) ([]Summary, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT g.id, g.name, (SELECT COUNT(*) FROM group_members x WHERE x.group_id = g.id)
		 FROM user_groups g JOIN group_members m ON m.group_id = g.id
		 WHERE m.device_id = ? ORDER BY m.joined_at`, deviceID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Summary{}
	for rows.Next() {
		var sm Summary
		if err := rows.Scan(&sm.ID, &sm.Name, &sm.MemberCount); err != nil {
			return nil, err
		}
		out = append(out, sm)
	}
	return out, rows.Err()
}

func (s *Service) Invite(ctx context.Context, deviceID, groupID string) (code string, validUntil time.Time, err error) {
	if !isMember(ctx, s.db, groupID, deviceID) {
		return "", time.Time{}, ErrNotFound
	}
	if !invitesEnabled(ctx, s.db, groupID) {
		return "", time.Time{}, ErrInvitesOff
	}
	secret, _, err := s.secret(ctx, s.db, groupID)
	if err != nil {
		return "", time.Time{}, err
	}
	code, validUntil = Code(secret, s.Now())
	return code, validUntil, nil
}

// SetInvites turns joining by code or voucher on or off. Any member may do it.
func (s *Service) SetInvites(ctx context.Context, deviceID, groupID string, enabled bool) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if !isMember(ctx, tx, groupID, deviceID) {
		return ErrNotFound
	}
	if invitesEnabled(ctx, tx, groupID) == enabled {
		return nil
	}
	flag, typ := 0, "invites_off"
	if enabled {
		flag, typ = 1, "invites_on"
	}
	if _, err := tx.ExecContext(ctx, `UPDATE user_groups SET invites_enabled = ? WHERE id = ?`, flag, groupID); err != nil {
		return err
	}
	if err := addEvent(ctx, tx, groupID, typ, deviceID, memberName(ctx, tx, groupID, deviceID), "", "", s.Now().Unix()); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Service) Rename(ctx context.Context, deviceID, groupID, name string) error {
	name, err := s.displayName(deviceID, name)
	if err != nil {
		return err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	old := memberName(ctx, tx, groupID, deviceID)
	res, err := tx.ExecContext(ctx,
		`UPDATE group_members SET display_name = ? WHERE group_id = ? AND device_id = ?`, name, groupID, deviceID)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNotFound
	}
	if old != name {
		if err := addEvent(ctx, tx, groupID, "rename", deviceID, old, deviceID, name, s.Now().Unix()); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Service) Kick(ctx context.Context, voter, groupID, target string) (*KickResult, error) {
	if voter == target {
		return nil, ErrSelfKick
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	if !isMember(ctx, tx, groupID, voter) {
		return nil, ErrNotFound
	}
	if !isMember(ctx, tx, groupID, target) {
		return nil, ErrNotMember
	}

	now := s.Now().Unix()
	if _, err := tx.ExecContext(ctx, `DELETE FROM group_kick_votes WHERE group_id = ? AND created_at < ?`,
		groupID, now-int64(KickVoteTTL/time.Second)); err != nil {
		return nil, err
	}
	res, err := tx.ExecContext(ctx,
		`INSERT OR IGNORE INTO group_kick_votes (group_id, target, voter, created_at) VALUES (?, ?, ?, ?)`,
		groupID, target, voter, now)
	if err != nil {
		return nil, err
	}

	voterName := memberName(ctx, tx, groupID, voter)
	targetName := memberName(ctx, tx, groupID, target)
	if n, _ := res.RowsAffected(); n > 0 {
		if err := addEvent(ctx, tx, groupID, "kick_vote", voter, voterName, target, targetName, now); err != nil {
			return nil, err
		}
	}

	var votes, members int
	tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM group_kick_votes WHERE group_id = ? AND target = ?`, groupID, target).Scan(&votes)
	tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM group_members WHERE group_id = ?`, groupID).Scan(&members)
	result := &KickResult{Votes: votes, Needed: neededVotes(members)}

	if votes >= result.Needed {
		if err := s.removeMember(ctx, tx, groupID, target); err != nil {
			return nil, err
		}
		if err := addEvent(ctx, tx, groupID, "kick", voter, voterName, target, targetName, now); err != nil {
			return nil, err
		}
		result.Kicked = true
	}
	return result, tx.Commit()
}

func neededVotes(members int) int {
	if members <= 2 {
		return 1
	}
	return 2
}

func (s *Service) Leave(ctx context.Context, deviceID, groupID string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if !isMember(ctx, tx, groupID, deviceID) {
		return ErrNotFound
	}
	name := memberName(ctx, tx, groupID, deviceID)
	if err := s.removeMember(ctx, tx, groupID, deviceID); err != nil {
		return err
	}

	var left int
	tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM group_members WHERE group_id = ?`, groupID).Scan(&left)
	if left == 0 {
		if _, err := tx.ExecContext(ctx, `DELETE FROM user_groups WHERE id = ?`, groupID); err != nil {
			return err
		}
	} else if err := addEvent(ctx, tx, groupID, "leave", deviceID, name, "", "", s.Now().Unix()); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Service) removeMember(ctx context.Context, tx *sql.Tx, groupID, deviceID string) error {
	if _, err := tx.ExecContext(ctx, `DELETE FROM group_members WHERE group_id = ? AND device_id = ?`, groupID, deviceID); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM group_kick_votes WHERE group_id = ? AND (target = ? OR voter = ?)`,
		groupID, deviceID, deviceID); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM group_key_envelopes WHERE group_id = ? AND recipient = ?`, groupID, deviceID); err != nil {
		return err
	}
	_, err := tx.ExecContext(ctx,
		`UPDATE user_groups SET secret_enc = ?, secret_version = secret_version + 1 WHERE id = ?`,
		s.seal.Seal(newSecret(), []byte(groupID)), groupID)
	return err
}

func (s *Service) Events(ctx context.Context, deviceID, groupID string, after int64) ([]Event, error) {
	if !isMember(ctx, s.db, groupID, deviceID) {
		return nil, ErrNotFound
	}
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, type, actor, actor_name, target, target_name, at FROM group_events
		 WHERE group_id = ? AND id > ? ORDER BY id LIMIT 200`, groupID, after)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Event{}
	for rows.Next() {
		var e Event
		if err := rows.Scan(&e.ID, &e.Type, &e.Actor, &e.ActorName, &e.Target, &e.TargetName, &e.At); err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

func (s *Service) Cleanup(ctx context.Context) error {
	now := s.Now().Unix()
	if _, err := s.db.ExecContext(ctx, `DELETE FROM group_kick_votes WHERE created_at < ?`,
		now-int64(KickVoteTTL/time.Second)); err != nil {
		return err
	}
	_, err := s.db.ExecContext(ctx, `DELETE FROM group_events WHERE at < ?`, now-int64(EventRetention/time.Second))
	return err
}

type querier interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

func (s *Service) secret(ctx context.Context, q querier, groupID string) ([]byte, int, error) {
	var enc []byte
	var version int
	err := q.QueryRowContext(ctx, `SELECT secret_enc, secret_version FROM user_groups WHERE id = ?`, groupID).Scan(&enc, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, 0, ErrNotFound
	}
	if err != nil {
		return nil, 0, err
	}
	secret, err := s.seal.Open(enc, []byte(groupID))
	return secret, version, err
}

func isMember(ctx context.Context, q querier, groupID, deviceID string) bool {
	var n int
	q.QueryRowContext(ctx, `SELECT COUNT(*) FROM group_members WHERE group_id = ? AND device_id = ?`, groupID, deviceID).Scan(&n)
	return n > 0
}

func invitesEnabled(ctx context.Context, q querier, groupID string) bool {
	var on bool
	q.QueryRowContext(ctx, `SELECT invites_enabled FROM user_groups WHERE id = ?`, groupID).Scan(&on)
	return on
}

func memberName(ctx context.Context, q querier, groupID, deviceID string) string {
	var name string
	q.QueryRowContext(ctx, `SELECT display_name FROM group_members WHERE group_id = ? AND device_id = ?`, groupID, deviceID).Scan(&name)
	return name
}

func checkGroupLimit(ctx context.Context, q querier, deviceID string) error {
	var n int
	if err := q.QueryRowContext(ctx, `SELECT COUNT(*) FROM group_members WHERE device_id = ?`, deviceID).Scan(&n); err != nil {
		return err
	}
	if n >= MaxGroupsPerDevice {
		return ErrTooMany
	}
	return nil
}

func addEvent(ctx context.Context, tx *sql.Tx, groupID, typ, actor, actorName, target, targetName string, at int64) error {
	_, err := tx.ExecContext(ctx,
		`INSERT INTO group_events (group_id, type, actor, actor_name, target, target_name, at) VALUES (?, ?, ?, ?, ?, ?, ?)`,
		groupID, typ, actor, actorName, target, targetName, at)
	return err
}

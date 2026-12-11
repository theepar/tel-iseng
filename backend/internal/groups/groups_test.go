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
	"path/filepath"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/seal"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

func TestCodeWindows(t *testing.T) {
	secret := []byte("0123456789abcdef0123456789abcdef")
	t0 := time.Unix(1_765_436_400, 0) // start of a 30-min window

	code, until := Code(secret, t0)
	if len(code) != 8 || !until.Equal(t0.Add(CodeWindow)) {
		t.Fatalf("code=%q until=%v", code, until)
	}
	if c2, _ := Code(secret, t0.Add(29*time.Minute)); c2 != code {
		t.Fatal("code must stay the same inside a window")
	}
	if !VerifyCode(secret, code, t0.Add(45*time.Minute)) {
		t.Fatal("previous window's code must still be accepted")
	}
	if VerifyCode(secret, code, t0.Add(61*time.Minute)) {
		t.Fatal("code two windows old must be rejected")
	}
	if !VerifyCode(secret, " "+code[:4]+"-"+code[4:]+" ", t0) {
		t.Fatal("spaces and dashes must be ignored")
	}
	if VerifyCode([]byte("other secret"), code, t0) || VerifyCode(secret, "AAAAAAAA", t0) || VerifyCode(secret, "", t0) {
		t.Fatal("wrong secret or code must fail")
	}
}

type env struct {
	svc  *Service
	db   *sql.DB
	now  time.Time
	keys map[string]*ecdsa.PrivateKey
}

func newEnv(t *testing.T) *env {
	t.Helper()
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "g.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	sl, _ := seal.New(make([]byte, 32))
	e := &env{db: db, now: time.Unix(1_765_436_400, 0), keys: map[string]*ecdsa.PrivateKey{}}
	e.svc = NewService(db, sl)
	e.svc.Now = func() time.Time { return e.now }
	return e
}

// device registers a new device and returns its id.
func (e *env) device(t *testing.T) string {
	t.Helper()
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	id := auth.DeviceID(&k.PublicKey)
	raw, _ := k.PublicKey.Bytes()
	if _, err := e.db.Exec(`INSERT INTO devices (device_id, pubkey, created_at, last_seen) VALUES (?, ?, 0, 0)`, id, raw); err != nil {
		t.Fatal(err)
	}
	e.keys[id] = k
	return id
}

func (e *env) code(t *testing.T, member, groupID string) string {
	t.Helper()
	c, _, err := e.svc.Invite(context.Background(), member, groupID)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func (e *env) join(t *testing.T, device, groupID, code string) *Group {
	t.Helper()
	g, err := e.svc.Join(context.Background(), device, JoinRequest{GroupID: groupID, Code: code})
	if err != nil {
		t.Fatal(err)
	}
	return g
}

var ctx = context.Background()

func TestCreateJoinAndPrivacy(t *testing.T) {
	e := newEnv(t)
	a, b, stranger := e.device(t), e.device(t), e.device(t)

	g, err := e.svc.Create(ctx, a, "Keluarga Pak RT", "")
	if err != nil {
		t.Fatal(err)
	}
	if len(g.Members) != 1 || g.Members[0].DisplayName != DefaultDisplayName(a) {
		t.Fatalf("creator member = %+v", g.Members)
	}
	if g.Secret == "" || g.SecretVersion != 1 {
		t.Fatal("members must receive the secret")
	}

	if _, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Code: "WRONG123"}); !errors.Is(err, ErrInvalidCode) {
		t.Fatalf("wrong code: %v", err)
	}
	if _, err := e.svc.Join(ctx, b, JoinRequest{GroupID: "nosuchgrp0", Code: "WRONG123"}); !errors.Is(err, ErrInvalidCode) {
		t.Fatalf("unknown group must look like a wrong code: %v", err)
	}
	if _, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID}); !errors.Is(err, ErrMissingProof) {
		t.Fatalf("no proof: %v", err)
	}

	g2, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Code: e.code(t, a, g.ID), DisplayName: "  Ibu   Ani "})
	if err != nil {
		t.Fatal(err)
	}
	if len(g2.Members) != 2 || g2.Members[1].DisplayName != "Ibu Ani" {
		t.Fatalf("members = %+v", g2.Members)
	}
	// Joining twice is a no-op.
	if g3 := e.join(t, b, g.ID, e.code(t, a, g.ID)); len(g3.Members) != 2 {
		t.Fatal("double join must not duplicate")
	}

	// Any member (not only the creator) can produce the invite code.
	if e.code(t, b, g.ID) != e.code(t, a, g.ID) {
		t.Fatal("all members must see the same code")
	}

	if _, err := e.svc.Get(ctx, stranger, g.ID); !errors.Is(err, ErrNotFound) {
		t.Fatal("non-member must not see the group")
	}
	if _, _, err := e.svc.Invite(ctx, stranger, g.ID); !errors.Is(err, ErrNotFound) {
		t.Fatal("non-member must not get the code")
	}

	mine, _ := e.svc.Mine(ctx, b)
	if len(mine) != 1 || mine[0].MemberCount != 2 {
		t.Fatalf("mine = %+v", mine)
	}
}

func TestDisplayNameValidation(t *testing.T) {
	e := newEnv(t)
	a := e.device(t)
	if _, err := e.svc.Create(ctx, a, "", ""); !errors.Is(err, ErrInvalidName) {
		t.Fatal("empty group name must fail")
	}
	if _, err := e.svc.Create(ctx, a, "G", "nama yang sangat panjang sekali lebih"); !errors.Is(err, ErrInvalidName) {
		t.Fatal("name > 24 chars must fail")
	}
	if _, err := e.svc.Create(ctx, a, "G", "bad\x00name"); !errors.Is(err, ErrInvalidName) {
		t.Fatal("control chars must fail")
	}
}

func TestKickTwoMembersNeedsOneVote(t *testing.T) {
	e := newEnv(t)
	a, b := e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "Dua", "A")
	e.join(t, b, g.ID, e.code(t, a, g.ID))

	res, err := e.svc.Kick(ctx, a, g.ID, b)
	if err != nil || !res.Kicked || res.Needed != 1 {
		t.Fatalf("res=%+v err=%v", res, err)
	}
}

func TestKickNeedsTwoVotesAndRotatesSecret(t *testing.T) {
	e := newEnv(t)
	a, b, c, d := e.device(t), e.device(t), e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "Dusun", "A")
	for _, dev := range []string{b, c, d} {
		e.join(t, dev, g.ID, e.code(t, a, g.ID))
	}
	oldCode := e.code(t, a, g.ID)

	if _, err := e.svc.Kick(ctx, a, g.ID, a); !errors.Is(err, ErrSelfKick) {
		t.Fatal("self kick must fail")
	}

	res, _ := e.svc.Kick(ctx, a, g.ID, d)
	if res.Kicked || res.Votes != 1 || res.Needed != 2 {
		t.Fatalf("first vote: %+v", res)
	}
	// Same voter twice does not count twice.
	res, _ = e.svc.Kick(ctx, a, g.ID, d)
	if res.Kicked || res.Votes != 1 {
		t.Fatalf("repeat vote: %+v", res)
	}
	res, _ = e.svc.Kick(ctx, b, g.ID, d)
	if !res.Kicked {
		t.Fatalf("second voter must kick: %+v", res)
	}

	if _, err := e.svc.Get(ctx, d, g.ID); !errors.Is(err, ErrNotFound) {
		t.Fatal("kicked member must lose access")
	}
	got, _ := e.svc.Get(ctx, a, g.ID)
	if got.SecretVersion != 2 {
		t.Fatalf("secret must rotate, version=%d", got.SecretVersion)
	}
	if _, err := e.svc.Join(ctx, d, JoinRequest{GroupID: g.ID, Code: oldCode}); !errors.Is(err, ErrInvalidCode) {
		t.Fatal("old code must stop working after a kick")
	}

	events, _ := e.svc.Events(ctx, a, g.ID, 0)
	last := events[len(events)-1]
	if last.Type != "kick" || last.Target != d || last.Actor != b {
		t.Fatalf("last event = %+v", last)
	}
}

func TestKickVotesExpire(t *testing.T) {
	e := newEnv(t)
	a, b, c := e.device(t), e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "G", "A")
	e.join(t, b, g.ID, e.code(t, a, g.ID))
	e.join(t, c, g.ID, e.code(t, a, g.ID))

	e.svc.Kick(ctx, a, g.ID, c)
	e.now = e.now.Add(KickVoteTTL + time.Minute)
	res, _ := e.svc.Kick(ctx, b, g.ID, c)
	if res.Kicked || res.Votes != 1 {
		t.Fatalf("expired vote must not count: %+v", res)
	}
}

func TestLeaveAndDeleteEmptyGroup(t *testing.T) {
	e := newEnv(t)
	a, b := e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "G", "A")
	e.join(t, b, g.ID, e.code(t, a, g.ID))

	if err := e.svc.Leave(ctx, a, g.ID); err != nil {
		t.Fatal(err)
	}
	got, _ := e.svc.Get(ctx, b, g.ID)
	if len(got.Members) != 1 || got.SecretVersion != 2 {
		t.Fatalf("after leave: %+v", got)
	}
	if err := e.svc.Leave(ctx, b, g.ID); err != nil {
		t.Fatal(err)
	}
	var n int
	e.db.QueryRow(`SELECT COUNT(*) FROM user_groups WHERE id = ?`, g.ID).Scan(&n)
	if n != 0 {
		t.Fatal("empty group must be deleted")
	}
}

func (e *env) voucher(t *testing.T, by, groupID, newDevice string, ts int64) *Voucher {
	t.Helper()
	digest := sha256.Sum256([]byte(VoucherString(groupID, newDevice, ts)))
	sig, err := ecdsa.SignASN1(rand.Reader, e.keys[by], digest[:])
	if err != nil {
		t.Fatal(err)
	}
	return &Voucher{By: by, TS: ts, Sig: base64.StdEncoding.EncodeToString(sig)}
}

func TestOfflineVoucherJoin(t *testing.T) {
	e := newEnv(t)
	a, b, outsider := e.device(t), e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "G", "A")

	// a admits b face to face while offline; b syncs 10 hours later.
	signedAt := e.now.Unix()
	v := e.voucher(t, a, g.ID, b, signedAt)
	e.now = e.now.Add(10 * time.Hour)
	got, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Voucher: v})
	if err != nil || len(got.Members) != 2 {
		t.Fatalf("voucher join: %v", err)
	}

	// Voucher for someone else cannot be reused.
	if _, err := e.svc.Join(ctx, outsider, JoinRequest{GroupID: g.ID, Voucher: v}); !errors.Is(err, ErrBadVoucher) {
		t.Fatalf("reused voucher: %v", err)
	}
	// Voucher signed by a non-member fails.
	v2 := e.voucher(t, outsider, g.ID, outsider, e.now.Unix())
	if _, err := e.svc.Join(ctx, outsider, JoinRequest{GroupID: g.ID, Voucher: v2}); !errors.Is(err, ErrBadVoucher) {
		t.Fatalf("non-member voucher: %v", err)
	}
	// Expired voucher fails.
	v3 := e.voucher(t, a, g.ID, outsider, e.now.Add(-VoucherTTL-time.Hour).Unix())
	if _, err := e.svc.Join(ctx, outsider, JoinRequest{GroupID: g.ID, Voucher: v3}); !errors.Is(err, ErrBadVoucher) {
		t.Fatalf("expired voucher: %v", err)
	}
}

func TestVoucherLosesToLaterKick(t *testing.T) {
	e := newEnv(t)
	a, b := e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "G", "A")
	e.join(t, b, g.ID, e.code(t, a, g.ID))

	v := e.voucher(t, a, g.ID, b, e.now.Unix()) // issued while b was a member
	e.now = e.now.Add(time.Minute)
	if res, _ := e.svc.Kick(ctx, a, g.ID, b); !res.Kicked {
		t.Fatal("kick failed")
	}
	if _, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Voucher: v}); !errors.Is(err, ErrBadVoucher) {
		t.Fatalf("kicked member must not rejoin with an older voucher: %v", err)
	}
}

func TestGroupLimits(t *testing.T) {
	e := newEnv(t)
	a := e.device(t)
	for range MaxGroupsPerDevice {
		if _, err := e.svc.Create(ctx, a, "G", ""); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := e.svc.Create(ctx, a, "G", ""); !errors.Is(err, ErrTooMany) {
		t.Fatalf("limit: %v", err)
	}
}

func TestRenameLogsEvent(t *testing.T) {
	e := newEnv(t)
	a := e.device(t)
	g, _ := e.svc.Create(ctx, a, "G", "Lama")
	if err := e.svc.Rename(ctx, a, g.ID, "Baru"); err != nil {
		t.Fatal(err)
	}
	got, _ := e.svc.Get(ctx, a, g.ID)
	if got.Members[0].DisplayName != "Baru" {
		t.Fatal("rename not applied")
	}
	events, _ := e.svc.Events(ctx, a, g.ID, 0)
	if last := events[len(events)-1]; last.Type != "rename" || last.ActorName != "Lama" || last.TargetName != "Baru" {
		t.Fatalf("event = %+v", last)
	}
}

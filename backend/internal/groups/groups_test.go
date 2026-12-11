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
	"strings"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/seal"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

func TestCodeWindows(t *testing.T) {
	secret := []byte("0123456789abcdef0123456789abcdef")
	t0 := time.Unix(1_765_436_400, 0)
	if windowOf(t0)*int64(CodeWindow/time.Second) != t0.Unix() {
		t.Fatal("test start must sit on a window boundary")
	}
	if CodeWindow != 10*time.Minute {
		t.Fatalf("CodeWindow = %v, want 10m", CodeWindow)
	}

	code, until := Code(secret, t0)
	if len(code) != 6 || !until.Equal(t0.Add(CodeWindow)) {
		t.Fatalf("code=%q until=%v", code, until)
	}
	if c2, _ := Code(secret, t0.Add(9*time.Minute)); c2 != code {
		t.Fatal("code must stay the same inside a window")
	}
	next, _ := Code(secret, t0.Add(CodeWindow))
	if next == code {
		t.Fatal("code must change when the window rolls over")
	}
	if !VerifyCode(secret, code, t0.Add(15*time.Minute)) {
		t.Fatal("previous window's code must still be accepted")
	}
	if VerifyCode(secret, code, t0.Add(21*time.Minute)) {
		t.Fatal("code two windows old must be rejected")
	}
	if !VerifyCode(secret, next, t0.Add(15*time.Minute)) || VerifyCode(secret, next, t0) {
		t.Fatal("the current window's code must work, a future one must not")
	}
	if !VerifyCode(secret, " "+strings.ToLower(code[:3])+"-"+code[3:]+" ", t0) {
		t.Fatal("case, spaces and dashes must be ignored")
	}
	if VerifyCode([]byte("other secret"), code, t0) || VerifyCode(secret, "AAAAAA", t0) || VerifyCode(secret, "", t0) ||
		VerifyCode(secret, code+"A", t0) || VerifyCode(secret, code[:5], t0) {
		t.Fatal("wrong secret, wrong length or wrong code must fail")
	}
}

func TestCodeAlphabet(t *testing.T) {
	if len(CodeAlphabet) != 32 || strings.ContainsAny(CodeAlphabet, "IO01") {
		t.Fatalf("alphabet = %q", CodeAlphabet)
	}
	secret := []byte("0123456789abcdef0123456789abcdef")
	seen := map[string]bool{}
	for w := range int64(500) {
		c := codeForWindow(secret, w)
		if !ValidCodeFormat(c) {
			t.Fatalf("window %d: code %q outside the alphabet", w, c)
		}
		seen[c] = true
	}
	if len(seen) < 495 {
		t.Fatalf("only %d distinct codes in 500 windows", len(seen))
	}

	if got := NormalizeCode("  ab c-d2 3 4 "); got != "ABCD234" {
		t.Fatalf("NormalizeCode = %q", got)
	}
	for _, ok := range []string{"ABC234", "ZZZZZZ", "222222", "HJKLMN"} {
		if !ValidCodeFormat(ok) {
			t.Errorf("%q must be valid", ok)
		}
	}
	for _, bad := range []string{"", "ABC23", "ABC2345", "ABCDE0", "ABCDE1", "ABCDEI", "ABCDEO", "abc234", "ABC-34", "ABC 34", "ABCDE\u00c9"} {
		if ValidCodeFormat(bad) {
			t.Errorf("%q must be invalid", bad)
		}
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
	inv, err := e.svc.Invite(context.Background(), member, groupID)
	if err != nil {
		t.Fatal(err)
	}
	return inv.Code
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
	if g.CodeMode != CodeModeRotating {
		t.Fatalf("default code mode = %q", g.CodeMode)
	}
	if g.Secret == "" || g.SecretVersion != 1 {
		t.Fatal("members must receive the secret")
	}

	if _, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Code: "WRONG1"}); !errors.Is(err, ErrInvalidCode) {
		t.Fatalf("wrong code: %v", err)
	}
	if _, err := e.svc.Join(ctx, b, JoinRequest{GroupID: "nosuchgrp0", Code: "WRONG1"}); !errors.Is(err, ErrInvalidCode) {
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

	if g3 := e.join(t, b, g.ID, e.code(t, a, g.ID)); len(g3.Members) != 2 {
		t.Fatal("double join must not duplicate")
	}

	if e.code(t, b, g.ID) != e.code(t, a, g.ID) {
		t.Fatal("all members must see the same code")
	}

	if _, err := e.svc.Get(ctx, stranger, g.ID); !errors.Is(err, ErrNotFound) {
		t.Fatal("non-member must not see the group")
	}
	if _, err := e.svc.Invite(ctx, stranger, g.ID); !errors.Is(err, ErrNotFound) {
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

	if _, err := e.svc.Kick(ctx, b, g.ID, a); !errors.Is(err, ErrNobodyOlder) {
		t.Fatalf("the oldest member must be unkickable: %v", err)
	}
	if got, _ := e.svc.Get(ctx, a, g.ID); len(got.Members) != 2 {
		t.Fatal("failed kick must not remove anyone")
	}
	res, err := e.svc.Kick(ctx, a, g.ID, b)
	if err != nil || !res.Kicked || res.Needed != 1 || res.Votes != 1 {
		t.Fatalf("res=%+v err=%v", res, err)
	}
}

func TestKickOnlyOlderMembersVote(t *testing.T) {
	e := newEnv(t)
	a, b, c, d := e.device(t), e.device(t), e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "Dusun", "A")
	for _, dev := range []string{b, c, d} {
		e.join(t, dev, g.ID, e.code(t, a, g.ID))
	}

	for _, tc := range []struct{ voter, target string }{{b, a}, {c, a}, {d, a}, {c, b}, {d, b}, {d, c}} {
		if _, err := e.svc.Kick(ctx, tc.voter, g.ID, tc.target); !errors.Is(err, ErrNobodyOlder) && !errors.Is(err, ErrVoterNotOlder) {
			t.Errorf("newer member %s kicking older %s: %v", tc.voter, tc.target, err)
		}
	}
	if _, err := e.svc.Kick(ctx, b, g.ID, a); !errors.Is(err, ErrNobodyOlder) {
		t.Fatalf("oldest member: %v", err)
	}
	if _, err := e.svc.Kick(ctx, d, g.ID, c); !errors.Is(err, ErrVoterNotOlder) {
		t.Fatalf("newest voting on the one before: %v", err)
	}
	if _, err := e.svc.Kick(ctx, c, g.ID, c); !errors.Is(err, ErrSelfKick) {
		t.Fatalf("self kick: %v", err)
	}
	if _, err := e.svc.Kick(ctx, a, g.ID, "nosuchdevice"); !errors.Is(err, ErrNotMember) {
		t.Fatalf("unknown target: %v", err)
	}
	var votes int
	e.db.QueryRow(`SELECT COUNT(*) FROM group_kick_votes WHERE group_id = ?`, g.ID).Scan(&votes)
	if votes != 0 {
		t.Fatalf("rejected votes must not be stored, got %d", votes)
	}
	if got, _ := e.svc.Get(ctx, a, g.ID); len(got.Members) != 4 {
		t.Fatal("nobody may be removed by rejected votes")
	}

	res, err := e.svc.Kick(ctx, a, g.ID, b)
	if err != nil || !res.Kicked || res.Needed != 1 {
		t.Fatalf("one older member for b: %+v %v", res, err)
	}
}

func TestKickTwoOlderMembersRemoveNewer(t *testing.T) {
	e := newEnv(t)
	a, b, c := e.device(t), e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "Tiga", "A")
	e.join(t, b, g.ID, e.code(t, a, g.ID))
	e.join(t, c, g.ID, e.code(t, a, g.ID))

	res, err := e.svc.Kick(ctx, a, g.ID, c)
	if err != nil || res.Kicked || res.Votes != 1 || res.Needed != 2 {
		t.Fatalf("first older vote: %+v %v", res, err)
	}
	res, err = e.svc.Kick(ctx, b, g.ID, c)
	if err != nil || !res.Kicked || res.Votes != 2 || res.Needed != 2 {
		t.Fatalf("second older vote: %+v %v", res, err)
	}
	if _, err := e.svc.Get(ctx, c, g.ID); !errors.Is(err, ErrNotFound) {
		t.Fatal("kicked member must lose access")
	}
}

func TestKickTieOnJoinedAtUsesInsertionOrder(t *testing.T) {
	e := newEnv(t)
	a, b, c := e.device(t), e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "Tie", "A")
	e.join(t, b, g.ID, e.code(t, a, g.ID))
	e.join(t, c, g.ID, e.code(t, a, g.ID))
	var distinct int
	e.db.QueryRow(`SELECT COUNT(DISTINCT joined_at) FROM group_members WHERE group_id = ?`, g.ID).Scan(&distinct)
	if distinct != 1 {
		t.Fatalf("setup: members must share joined_at, got %d distinct", distinct)
	}

	if _, err := e.svc.Kick(ctx, c, g.ID, b); !errors.Is(err, ErrVoterNotOlder) {
		t.Fatalf("c (inserted later) kicking b: %v", err)
	}
	if _, err := e.svc.Kick(ctx, b, g.ID, a); !errors.Is(err, ErrNobodyOlder) {
		t.Fatalf("b kicking a: %v", err)
	}
	for range 3 {
		res, err := e.svc.Kick(ctx, a, g.ID, c)
		if err != nil || res.Needed != 2 || res.Votes != 1 {
			t.Fatalf("repeated vote must be stable: %+v %v", res, err)
		}
	}

	if _, err := e.db.Exec(`UPDATE group_members SET joined_at = joined_at - 100 WHERE group_id = ? AND device_id = ?`, g.ID, c); err != nil {
		t.Fatal(err)
	}
	if _, err := e.svc.Kick(ctx, a, g.ID, c); !errors.Is(err, ErrNobodyOlder) {
		t.Fatalf("c is now the oldest: %v", err)
	}

	res, err := e.svc.Kick(ctx, c, g.ID, a)
	if err != nil || res.Needed != 1 || !res.Kicked {
		t.Fatalf("c voting on a: %+v %v", res, err)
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

	signedAt := e.now.Unix()
	v := e.voucher(t, a, g.ID, b, signedAt)
	e.now = e.now.Add(10 * time.Hour)
	got, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Voucher: v})
	if err != nil || len(got.Members) != 2 {
		t.Fatalf("voucher join: %v", err)
	}

	if _, err := e.svc.Join(ctx, outsider, JoinRequest{GroupID: g.ID, Voucher: v}); !errors.Is(err, ErrBadVoucher) {
		t.Fatalf("reused voucher: %v", err)
	}

	v2 := e.voucher(t, outsider, g.ID, outsider, e.now.Unix())
	if _, err := e.svc.Join(ctx, outsider, JoinRequest{GroupID: g.ID, Voucher: v2}); !errors.Is(err, ErrBadVoucher) {
		t.Fatalf("non-member voucher: %v", err)
	}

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

	v := e.voucher(t, a, g.ID, b, e.now.Unix())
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

func TestNamesRejectSpoofingCharacters(t *testing.T) {
	e := newEnv(t)
	a := e.device(t)
	for name, in := range map[string]string{
		"bidi override": "Budi\u202eisreveR",
		"zero width":    "Bu\u200bdi",
		"braille blank": "\u2800\u2800",
		"hangul filler": "\u3164",
	} {
		if _, err := e.svc.Create(ctx, a, "G", in); !errors.Is(err, ErrInvalidName) {
			t.Errorf("display name %s: %v", name, err)
		}
		if _, err := e.svc.Create(ctx, a, in, "A"); !errors.Is(err, ErrInvalidName) {
			t.Errorf("group name %s: %v", name, err)
		}
	}
	g, err := e.svc.Create(ctx, a, "Keluarga \U0001F468\u200d\U0001F469\u200d\U0001F467", "Pak   Budi")
	if err != nil || g.Members[0].DisplayName != "Pak Budi" {
		t.Fatalf("normal names must pass: %+v %v", g, err)
	}
	if err := e.svc.Rename(ctx, a, g.ID, "Bu\u202edi"); !errors.Is(err, ErrInvalidName) {
		t.Fatalf("rename to a bidi name: %v", err)
	}
}

package groups

import (
	"bytes"
	"errors"
	"testing"
	"time"
)

func TestCreateWithFixedCode(t *testing.T) {
	e := newEnv(t)
	a, b, c := e.device(t), e.device(t), e.device(t)

	for _, bad := range []string{"ABC23", "ABC2345", "ABCDE0", "ABCDE1", "ABCDEI", "ABCDEO", "ABC_34", "ÀBC234"} {
		if _, err := e.svc.CreateWithCode(ctx, a, "Keluarga", "", bad); !errors.Is(err, ErrCodeFormat) {
			t.Errorf("code %q: %v, want ErrCodeFormat", bad, err)
		}
	}
	var n int
	e.db.QueryRow(`SELECT COUNT(*) FROM user_groups`).Scan(&n)
	if n != 0 {
		t.Fatalf("a rejected code must not create a group, got %d", n)
	}

	g, err := e.svc.CreateWithCode(ctx, a, "Keluarga", "", " abc-234 ")
	if err != nil {
		t.Fatal(err)
	}
	if g.CodeMode != CodeModeFixed {
		t.Fatalf("code mode = %q", g.CodeMode)
	}

	inv, err := e.svc.Invite(ctx, a, g.ID)
	if err != nil || inv.Mode != CodeModeFixed || inv.Code != "ABC234" || !inv.ValidUntil.IsZero() {
		t.Fatalf("invite = %+v err=%v", inv, err)
	}
	if other, _ := e.svc.Invite(ctx, a, g.ID); other.Code != inv.Code {
		t.Fatal("a fixed code must not change")
	}

	var enc []byte
	e.db.QueryRow(`SELECT code_enc FROM user_groups WHERE id = ?`, g.ID).Scan(&enc)
	if len(enc) == 0 || bytes.Contains(enc, []byte("ABC234")) || bytes.Contains(enc, []byte("abc234")) {
		t.Fatalf("fixed code must be stored sealed, got %x", enc)
	}

	if got := e.join(t, b, g.ID, "abc 234"); len(got.Members) != 2 || got.CodeMode != CodeModeFixed {
		t.Fatalf("join by fixed code: %+v", got)
	}

	e.now = e.now.Add(72 * time.Hour)
	if got := e.join(t, c, g.ID, "ABC234"); len(got.Members) != 3 {
		t.Fatal("a fixed code must keep working across rotation windows")
	}

	d := e.device(t)
	secret, _, _ := e.svc.secret(ctx, e.db, g.ID)
	rolling, _ := Code(secret, e.now)
	if rolling != "ABC234" {
		if _, err := e.svc.Join(ctx, d, JoinRequest{GroupID: g.ID, Code: rolling}); !errors.Is(err, ErrInvalidCode) {
			t.Fatalf("the rotating code must not work for a fixed group: %v", err)
		}
	}
	if _, err := e.svc.Join(ctx, d, JoinRequest{GroupID: g.ID, Code: "ABC235"}); !errors.Is(err, ErrInvalidCode) {
		t.Fatalf("wrong fixed code: %v", err)
	}
	if _, err := e.svc.Join(ctx, d, JoinRequest{GroupID: g.ID, Code: "ABC23"}); !errors.Is(err, ErrInvalidCode) {
		t.Fatalf("short code: %v", err)
	}
}

func TestFixedCodeRespectsInvitesSwitch(t *testing.T) {
	e := newEnv(t)
	a, b, c := e.device(t), e.device(t), e.device(t)
	g, _ := e.svc.CreateWithCode(ctx, a, "Keluarga", "", "KELUAR")
	e.join(t, b, g.ID, "KELUAR")

	if err := e.svc.SetInvites(ctx, a, g.ID, false); err != nil {
		t.Fatal(err)
	}
	if _, err := e.svc.Join(ctx, c, JoinRequest{GroupID: g.ID, Code: "KELUAR"}); !errors.Is(err, ErrInvitesOff) {
		t.Fatalf("fixed code while invites are off: %v", err)
	}
	if _, err := e.svc.Invite(ctx, a, g.ID); !errors.Is(err, ErrInvitesOff) {
		t.Fatalf("invite while off: %v", err)
	}
	if again, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Code: "KELUAR"}); err != nil || len(again.Members) != 2 {
		t.Fatalf("existing member re-join: %v", err)
	}
	e.svc.SetInvites(ctx, a, g.ID, true)
	if got := e.join(t, c, g.ID, "KELUAR"); len(got.Members) != 3 {
		t.Fatal("fixed code must work again once invites are on")
	}
}

func TestSetCodeSwitchesMode(t *testing.T) {
	e := newEnv(t)
	a, b, stranger := e.device(t), e.device(t), e.device(t)
	g, _ := e.svc.Create(ctx, a, "Keluarga", "")
	e.join(t, b, g.ID, e.code(t, a, g.ID))

	if _, err := e.svc.SetCode(ctx, stranger, g.ID, "ABC234"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("non-member: %v", err)
	}
	if _, err := e.svc.SetCode(ctx, b, g.ID, "ABC2"); !errors.Is(err, ErrCodeFormat) {
		t.Fatalf("bad format: %v", err)
	}
	if got, _ := e.svc.Get(ctx, a, g.ID); got.CodeMode != CodeModeRotating {
		t.Fatal("a rejected change must not alter the mode")
	}

	mode, err := e.svc.SetCode(ctx, b, g.ID, "xyz-789")
	if err != nil || mode != CodeModeFixed {
		t.Fatalf("set fixed: %q %v", mode, err)
	}
	if inv, _ := e.svc.Invite(ctx, a, g.ID); inv.Mode != CodeModeFixed || inv.Code != "XYZ789" || !inv.ValidUntil.IsZero() {
		t.Fatalf("invite after switch: %+v", inv)
	}
	c := e.device(t)
	if got := e.join(t, c, g.ID, "XYZ789"); len(got.Members) != 3 {
		t.Fatal("join by the new fixed code")
	}

	if _, err := e.svc.SetCode(ctx, a, g.ID, "xyz789"); err != nil {
		t.Fatal(err)
	}
	if _, err := e.svc.SetCode(ctx, a, g.ID, "QRS456"); err != nil {
		t.Fatal(err)
	}
	if inv, _ := e.svc.Invite(ctx, a, g.ID); inv.Code != "QRS456" {
		t.Fatalf("changing the fixed code: %+v", inv)
	}
	d := e.device(t)
	if _, err := e.svc.Join(ctx, d, JoinRequest{GroupID: g.ID, Code: "XYZ789"}); !errors.Is(err, ErrInvalidCode) {
		t.Fatalf("replaced fixed code must stop working: %v", err)
	}

	mode, err = e.svc.SetCode(ctx, a, g.ID, "")
	if err != nil || mode != CodeModeRotating {
		t.Fatalf("back to rotating: %q %v", mode, err)
	}
	inv, _ := e.svc.Invite(ctx, a, g.ID)
	if inv.Mode != CodeModeRotating || len(inv.Code) != CodeLen || inv.ValidUntil.IsZero() {
		t.Fatalf("rotating invite: %+v", inv)
	}
	if _, err := e.svc.Join(ctx, d, JoinRequest{GroupID: g.ID, Code: "QRS456"}); !errors.Is(err, ErrInvalidCode) {
		t.Fatalf("old fixed code after going back to rotating: %v", err)
	}
	var enc []byte
	e.db.QueryRow(`SELECT code_enc FROM user_groups WHERE id = ?`, g.ID).Scan(&enc)
	if len(enc) != 0 {
		t.Fatal("rotating group must not keep a sealed code")
	}
	if got := e.join(t, d, g.ID, inv.Code); len(got.Members) != 4 {
		t.Fatal("join by the rotating code")
	}

	before, _ := e.svc.Events(ctx, a, g.ID, 0)
	if _, err := e.svc.SetCode(ctx, a, g.ID, ""); err != nil {
		t.Fatal(err)
	}
	after, _ := e.svc.Events(ctx, a, g.ID, 0)
	if len(after) != len(before) {
		t.Fatal("no-op switch must not log an event")
	}

	changes := 0
	for _, ev := range after {
		if ev.Type != "code_change" {
			continue
		}
		changes++
		if ev.Target != "" || ev.TargetName != "" {
			t.Fatalf("code_change event must carry no code or target: %+v", ev)
		}
	}
	if changes != 3 {
		t.Fatalf("code_change events = %d, want 3 (to fixed, new fixed code, back to rotating)", changes)
	}
}

func TestKickFallsBackToRotatingCode(t *testing.T) {
	e := newEnv(t)
	a, b := e.device(t), e.device(t)
	g, _ := e.svc.CreateWithCode(ctx, a, "Keluarga", "", "KELUAR")
	e.join(t, b, g.ID, "KELUAR")
	if res, err := e.svc.Kick(ctx, a, g.ID, b); err != nil || !res.Kicked {
		t.Fatalf("kick: %+v %v", res, err)
	}
	if got, _ := e.svc.Get(ctx, a, g.ID); got.CodeMode != CodeModeRotating {
		t.Fatalf("mode after kick = %q", got.CodeMode)
	}
	if _, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Code: "KELUAR"}); !errors.Is(err, ErrInvalidCode) {
		t.Fatalf("kicked member must not rejoin with the old fixed code: %v", err)
	}
}

func TestExistingGroupsDefaultToRotating(t *testing.T) {
	e := newEnv(t)
	a := e.device(t)
	sealed := e.svc.seal.Seal(make([]byte, 32), []byte("oldgroup01"))

	if _, err := e.db.Exec(`INSERT INTO user_groups (id, name, secret_enc, secret_version, created_by, created_at) VALUES ('oldgroup01', 'Lama', ?, 1, ?, 0)`, sealed, a); err != nil {
		t.Fatal(err)
	}
	if _, err := e.db.Exec(`INSERT INTO group_members (group_id, device_id, display_name, joined_at) VALUES ('oldgroup01', ?, 'A', 0)`, a); err != nil {
		t.Fatal(err)
	}
	g, err := e.svc.Get(ctx, a, "oldgroup01")
	if err != nil || g.CodeMode != CodeModeRotating {
		t.Fatalf("legacy group: %+v %v", g, err)
	}
	if inv, err := e.svc.Invite(ctx, a, "oldgroup01"); err != nil || len(inv.Code) != CodeLen || inv.ValidUntil.IsZero() {
		t.Fatalf("legacy invite: %+v %v", inv, err)
	}
}

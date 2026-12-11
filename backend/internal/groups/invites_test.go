package groups

import (
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"strings"
	"testing"
)

func TestInvitesSwitch(t *testing.T) {
	e := newEnv(t)
	a, b, c := e.device(t), e.device(t), e.device(t)
	g, err := e.svc.Create(ctx, a, "Keluarga", "")
	if err != nil {
		t.Fatal(err)
	}
	if !g.InvitesEnabled {
		t.Fatal("invites must be on by default")
	}
	code := e.code(t, a, g.ID)
	e.join(t, b, g.ID, code)

	if err := e.svc.SetInvites(ctx, c, g.ID, false); !errors.Is(err, ErrNotFound) {
		t.Fatalf("non-member switching invites: %v", err)
	}
	if err := e.svc.SetInvites(ctx, b, g.ID, false); err != nil {
		t.Fatal(err)
	}
	if got, _ := e.svc.Get(ctx, a, g.ID); got.InvitesEnabled {
		t.Fatal("group must report invites off")
	}
	if _, _, err := e.svc.Invite(ctx, a, g.ID); !errors.Is(err, ErrInvitesOff) {
		t.Fatalf("invite while off: %v", err)
	}
	if _, err := e.svc.Join(ctx, c, JoinRequest{GroupID: g.ID, Code: code}); !errors.Is(err, ErrInvitesOff) {
		t.Fatalf("join by code while off: %v", err)
	}

	ts := e.now.Unix()
	digest := sha256.Sum256([]byte(VoucherString(g.ID, c, ts)))
	sig, _ := ecdsa.SignASN1(rand.Reader, e.keys[a], digest[:])
	voucher := &Voucher{By: a, TS: ts, Sig: base64.StdEncoding.EncodeToString(sig)}
	if _, err := e.svc.Join(ctx, c, JoinRequest{GroupID: g.ID, Voucher: voucher}); !errors.Is(err, ErrInvitesOff) {
		t.Fatalf("join by voucher while off: %v", err)
	}
	if again, err := e.svc.Join(ctx, b, JoinRequest{GroupID: g.ID, Code: "WHATEVER"}); err != nil || len(again.Members) != 2 {
		t.Fatalf("existing member re-join while off: %v", err)
	}

	if err := e.svc.SetInvites(ctx, a, g.ID, true); err != nil {
		t.Fatal(err)
	}
	if got := e.join(t, c, g.ID, e.code(t, a, g.ID)); len(got.Members) != 3 {
		t.Fatal("join must work again once invites are back on")
	}

	events, _ := e.svc.Events(ctx, a, g.ID, 0)
	var types []string
	for _, ev := range events {
		types = append(types, ev.Type)
	}
	want := "create join invites_off invites_on join"
	if got := strings.Join(types, " "); got != want {
		t.Fatalf("events = %q, want %q", got, want)
	}
}

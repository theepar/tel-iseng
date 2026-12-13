package routes

import (
	"crypto/ecdsa"
	"net/http"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/account"
	"github.com/theepar/tel-iseng/backend/internal/community"
)

type myPosko struct {
	ID          string `json:"id"`
	State       string `json:"state"`
	ForumID     string `json:"forum_id"`
	InheritedAt int64  `json:"inherited_at"`
}

func (ts *testServer) createPosko(key *ecdsa.PrivateKey, requestID, kind string) myPosko {
	ts.t.Helper()
	p := newProposal(requestID, -7.6, 110.42)
	p.Kind = kind
	var out myPosko
	code := ts.call("POST", "/api/regions/"+forumRegion+"/poskos",
		poskoRequest{Proposal: p, ConfirmHazard: true}, key, &out)
	if code != http.StatusOK {
		ts.t.Fatalf("create posko: HTTP %d", code)
	}
	return out
}

type poskoRequest struct {
	community.Proposal
	ConfirmHazard bool `json:"confirm_hazard"`
}

func (ts *testServer) minePoskos(key *ecdsa.PrivateKey) []myPosko {
	ts.t.Helper()
	var out struct {
		Poskos []myPosko `json:"poskos"`
	}
	if code := ts.call("GET", "/api/poskos/mine", nil, key, &out); code != http.StatusOK {
		ts.t.Fatalf("mine: HTTP %d", code)
	}
	return out.Poskos
}

func (ts *testServer) deleteAccount(key *ecdsa.PrivateKey) account.Result {
	ts.t.Helper()
	var out account.Result
	if code := ts.call("DELETE", "/api/devices/me", nil, key, &out); code != http.StatusOK {
		ts.t.Fatalf("delete account: HTTP %d", code)
	}
	return out
}

func TestDeletingAccountHandsPoskoToTheEarliestParticipant(t *testing.T) {
	ts, clock := forumServer(t)
	owner, ownerID := ts.newDevice()
	first, _ := ts.newDevice()
	second, _ := ts.newDevice()
	posko := ts.createPosko(owner, "9f92c86a-be1b-47a0-ba82-2710ffd94201", "posko")

	clock.advance(time.Minute)
	if code, _ := ts.postForumMessage(owner, posko.ForumID, "owner-msg-1", "Posko buka"); code != http.StatusCreated {
		t.Fatalf("owner message: HTTP %d", code)
	}
	clock.advance(time.Minute)
	location := map[string]any{"share": true, "lat": -7.6, "lng": 110.42}
	if code := ts.call("PUT", "/api/forums/"+posko.ForumID+"/presence", location, first, nil); code >= 300 {
		t.Fatalf("presence: HTTP %d", code)
	}
	clock.advance(time.Minute)
	ts.postForumMessage(second, posko.ForumID, "second-msg-1", "Butuh air")
	clock.advance(time.Minute)
	ts.call("PUT", "/api/forums/"+posko.ForumID+"/presence", location, first, nil)

	got := ts.deleteAccount(owner)
	if got.PoskosTransferred != 1 || got.PoskosClosed != 0 {
		t.Fatalf("result: %+v", got)
	}
	heir := ts.minePoskos(first)
	if len(heir) != 1 || heir[0].ID != posko.ID || heir[0].State != "published" || heir[0].InheritedAt == 0 {
		t.Fatalf("heir poskos: %+v", heir)
	}
	if others := ts.minePoskos(second); len(others) != 0 {
		t.Fatalf("later participant got the posko: %+v", others)
	}

	var page struct {
		Items []forumMessageJSON `json:"items"`
	}
	ts.call("GET", "/api/forums/"+posko.ForumID+"/messages", nil, nil, &page)
	if len(page.Items) != 2 || page.Items[0].Name != "Akun dihapus" || page.Items[0].Tag != "" ||
		page.Items[0].Text != "Posko buka" {
		t.Fatalf("messages: %+v", page.Items)
	}
	var members struct {
		Items []struct {
			Tag string `json:"tag"`
		} `json:"items"`
	}
	ts.call("GET", "/api/forums/"+posko.ForumID+"/members", nil, first, &members)
	if len(members.Items) != 2 {
		t.Fatalf("members: %+v", members.Items)
	}

	if code, e := ts.errorCode("GET", "/api/poskos/mine", nil, owner); code != http.StatusUnauthorized || e != "device_not_registered" {
		t.Fatalf("deleted device: HTTP %d %s", code, e)
	}
	if again := ts.registerDevice(owner); again != ownerID {
		t.Fatalf("device id: %s", again)
	}
	if left := ts.minePoskos(owner); len(left) != 0 {
		t.Fatalf("new account still owns: %+v", left)
	}
}

func TestDeletingAccountClosesPoskosNobodyElseJoined(t *testing.T) {
	ts, _ := forumServer(t)
	owner, _ := ts.newDevice()
	posko := ts.createPosko(owner, "9f92c86a-be1b-47a0-ba82-2710ffd94202", "posko")
	ts.createPosko(owner, "9f92c86a-be1b-47a0-ba82-2710ffd94203", "assembly_point")
	ts.postForumMessage(owner, posko.ForumID, "owner-msg-1", "Posko buka")

	got := ts.deleteAccount(owner)
	if got.PoskosTransferred != 0 || got.PoskosClosed != 2 {
		t.Fatalf("result: %+v", got)
	}
	for _, f := range ts.forumList().Items {
		if f.ID == posko.ForumID && f.Status == "open" {
			t.Fatalf("forum still open: %+v", f)
		}
	}
}

func TestDeletingAccountWithdrawsItsRoadReports(t *testing.T) {
	ts := newTestServer(t, false)
	reporter, _ := ts.newDevice()
	other, _ := ts.newDevice()
	var alone, shared struct {
		ID string `json:"id"`
	}
	report := func(key *ecdsa.PrivateKey, lat float64, out any) {
		t.Helper()
		body := map[string]any{"kind": "flood", "lat": lat, "lng": 110.42}
		if code := ts.call("POST", "/api/regions/"+forumRegion+"/closures", body, key, out); code != http.StatusOK {
			t.Fatalf("report: HTTP %d", code)
		}
	}
	report(reporter, -7.60, &alone)
	report(reporter, -7.62, &shared)
	report(other, -7.62, nil)

	ts.deleteAccount(reporter)

	var list struct {
		Items []struct {
			ID            string `json:"id"`
			Confirmations int    `json:"confirmations"`
			Level         int    `json:"level"`
		} `json:"items"`
	}
	ts.call("GET", "/api/regions/"+forumRegion+"/closures", nil, nil, &list)
	if len(list.Items) != 1 || list.Items[0].ID != shared.ID || list.Items[0].Confirmations != 1 || list.Items[0].Level != 1 {
		t.Fatalf("closures: %+v (withdrawn %s)", list.Items, alone.ID)
	}
}

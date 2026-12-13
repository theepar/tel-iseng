package routes

import (
	"net/http"
	"slices"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

const (
	safeLat, safeLng     = -7.6, 110.42
	dangerLat, dangerLng = -7.541, 110.446
)

func newProposal(requestID string, lat, lng float64) community.Proposal {
	return community.Proposal{
		RequestID: requestID, RegionSlug: "magelang-sleman",
		Name: "Community Hall", Kind: "posko", Lat: &lat, Lng: &lng,
		Details: community.Details{Description: "Main hall", Needs: "Drinking water", Capacity: 30},
	}
}

func TestPoskoCreatedOutsideDangerIsPublishedAtOnce(t *testing.T) {
	ts := newTestServer(t, false)
	owner, _ := ts.newDevice()
	stranger, _ := ts.newDevice()
	create := "/api/regions/magelang-sleman/poskos"
	packPath := "/api/pack/magelang-sleman"
	proposal := newProposal("eaa5ff7d-27b2-4cdf-9058-e4a519be6826", safeLat, safeLng)

	if code := ts.call(http.MethodPost, create, proposal, nil, nil); code != http.StatusUnauthorized {
		t.Fatalf("unsigned create: %d", code)
	}
	var baseline region.Pack
	if code := ts.call(http.MethodGet, packPath, nil, nil, &baseline); code != http.StatusOK {
		t.Fatalf("get original pack: %d", code)
	}

	var site, retry community.Shelter
	if code := ts.call(http.MethodPost, create, proposal, owner, &site); code != http.StatusOK || site.State != "published" {
		t.Fatalf("create: %d %+v", code, site)
	}
	if code := ts.call(http.MethodPost, create, proposal, owner, &retry); code != http.StatusOK || retry.ID != site.ID {
		t.Fatalf("retry is idempotent: %d %+v", code, retry)
	}

	var published region.Pack
	if code := ts.call(http.MethodGet, packPath+"?since="+baseline.DataVersion, nil, nil, &published); code != http.StatusOK || !published.Changed {
		t.Fatalf("fetch published site: %d %+v", code, published)
	}
	i := slices.IndexFunc(published.Shelters, func(s region.Shelter) bool { return s.ID == site.ID })
	if i < 0 || published.Shelters[i].Source != "community" || published.Shelters[i].Type != "posko" {
		t.Fatalf("published site missing: %+v", published.Shelters)
	}

	changed := community.Details{Description: "Enter from the north gate", Needs: "Blankets", Capacity: 25}
	sitePath := "/api/poskos/" + site.ID
	if code := ts.call(http.MethodPut, sitePath, changed, stranger, nil); code != http.StatusNotFound {
		t.Fatalf("only the creator updates: %d", code)
	}
	if code := ts.call(http.MethodPost, sitePath+"/archive", nil, stranger, nil); code != http.StatusNotFound {
		t.Fatalf("only the creator archives: %d", code)
	}
	if code := ts.call(http.MethodPut, sitePath, changed, owner, nil); code != http.StatusOK {
		t.Fatalf("update details: %d", code)
	}
	var updated region.Pack
	ts.call(http.MethodGet, packPath+"?since="+published.DataVersion, nil, nil, &updated)
	if i := slices.IndexFunc(updated.Shelters, func(s region.Shelter) bool { return s.ID == site.ID }); i < 0 || updated.Shelters[i].Needs != "Blankets" {
		t.Fatalf("updated needs: %+v", updated.Shelters)
	}

	var mine struct {
		Poskos []community.Shelter `json:"poskos"`
	}
	if code := ts.call(http.MethodGet, "/api/poskos/mine", nil, owner, &mine); code != http.StatusOK || len(mine.Poskos) != 1 {
		t.Fatalf("mine: %d %+v", code, mine)
	}
	var none struct {
		Poskos []community.Shelter `json:"poskos"`
	}
	if code := ts.call(http.MethodGet, "/api/poskos/mine", nil, stranger, &none); code != http.StatusOK || len(none.Poskos) != 0 {
		t.Fatalf("others do not see it: %d %+v", code, none)
	}

	if code := ts.call(http.MethodPost, sitePath+"/archive", nil, owner, &site); code != http.StatusOK || site.State != "archived" {
		t.Fatalf("archive: %d %+v", code, site)
	}
	var afterArchive region.Pack
	if code := ts.call(http.MethodGet, packPath+"?since="+updated.DataVersion, nil, nil, &afterArchive); code != http.StatusOK ||
		!afterArchive.Changed || len(afterArchive.Shelters) != len(baseline.Shelters) {
		t.Fatalf("archive public pack: %d %+v", code, afterArchive)
	}
}

func TestPoskoInsideDangerNeedsConfirmation(t *testing.T) {
	ts := newTestServer(t, false)
	owner, _ := ts.newDevice()
	create := "/api/regions/magelang-sleman/poskos"
	proposal := newProposal("9f92c86a-be1b-47a0-ba82-2710ffd942bd", dangerLat, dangerLng)

	var conflict struct {
		Code    string `json:"error"`
		Message string `json:"message"`
		Hazards []struct {
			Kind string `json:"kind"`
		} `json:"hazards"`
	}
	if code := ts.call(http.MethodPost, create, proposal, owner, &conflict); code != http.StatusConflict ||
		conflict.Code != "inside_hazard_zone" || conflict.Message == "" || len(conflict.Hazards) == 0 {
		t.Fatalf("a warning comes first: %d %+v", code, conflict)
	}
	var mine struct {
		Poskos []community.Shelter `json:"poskos"`
	}
	ts.call(http.MethodGet, "/api/poskos/mine", nil, owner, &mine)
	if len(mine.Poskos) != 0 {
		t.Fatalf("nothing is created before the confirmation: %+v", mine)
	}

	confirmed := struct {
		community.Proposal
		ConfirmHazard bool `json:"confirm_hazard"`
	}{proposal, true}
	var site community.Shelter
	if code := ts.call(http.MethodPost, create, confirmed, owner, &site); code != http.StatusOK || site.State != "published" {
		t.Fatalf("confirmed create: %d %+v", code, site)
	}
}

func TestHazardCheckIsPublic(t *testing.T) {
	ts := newTestServer(t, false)
	base := "/api/regions/magelang-sleman/hazard-check"
	var danger, safe struct {
		Inside  bool `json:"inside_hazard"`
		Hazards []struct {
			Kind string `json:"kind"`
		} `json:"hazards"`
		Message string `json:"message"`
	}
	if code := ts.call(http.MethodGet, base+"?lat=-7.541&lng=110.446", nil, nil, &danger); code != http.StatusOK || !danger.Inside || len(danger.Hazards) == 0 || danger.Message == "" {
		t.Fatalf("inside: %d %+v", code, danger)
	}
	if code := ts.call(http.MethodGet, base+"?lat=-7.6&lng=110.42", nil, nil, &safe); code != http.StatusOK || safe.Inside || len(safe.Hazards) != 0 {
		t.Fatalf("outside: %d %+v", code, safe)
	}
	if code := ts.call(http.MethodGet, base+"?lat=x&lng=1", nil, nil, nil); code != http.StatusBadRequest {
		t.Fatalf("bad location: %d", code)
	}
	if code := ts.call(http.MethodGet, base+"?lat=0&lng=0", nil, nil, nil); code != http.StatusBadRequest {
		t.Fatalf("outside the region: %d", code)
	}
	var elsewhere struct {
		Error string `json:"error"`
	}
	if code := ts.call(http.MethodGet, base+"?lat=-6.2&lng=106.8", nil, nil, &elsewhere); code == http.StatusOK || elsewhere.Error != "hazard_data_unavailable" {
		t.Fatalf("no zone data outside the pack: %d %+v", code, elsewhere)
	}
	if code := ts.call(http.MethodGet, "/api/regions/nowhere/hazard-check?lat=1&lng=1", nil, nil, nil); code != http.StatusNotFound {
		t.Fatalf("unknown region: %d", code)
	}
}

func TestPoskoCreationIsLimited(t *testing.T) {
	ts := newTestServer(t, false)
	owner, _ := ts.newDevice()
	create := "/api/regions/magelang-sleman/poskos"
	ids := []string{
		"11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222",
		"33333333-3333-4333-8333-333333333333", "44444444-4444-4444-8444-444444444444",
		"55555555-5555-4555-8555-555555555555", "66666666-6666-4666-8666-666666666666",
	}
	for i, id := range ids {
		code := ts.call(http.MethodPost, create, newProposal(id, safeLat, safeLng), owner, nil)
		want := http.StatusOK
		if i == len(ids)-1 {
			want = http.StatusTooManyRequests
		}
		if code != want {
			t.Fatalf("creation %d: %d, want %d", i, code, want)
		}
	}
}

func TestSOSSummaryDeduplicatesRelays(t *testing.T) {
	ts := newTestServer(t, false)
	first, _ := ts.newDevice()
	second, _ := ts.newDevice()
	base := "/api/regions/magelang-sleman"
	path := base + "/sos-summaries/9f92c86a-be1b-47a0-ba82-2710ffd942bd"
	if code := ts.call(http.MethodPut, path, nil, first, nil); code != http.StatusNoContent {
		t.Fatalf("first relay: %d", code)
	}
	if code := ts.call(http.MethodPut, path, nil, second, nil); code != http.StatusNoContent {
		t.Fatalf("second relay: %d", code)
	}
	var count map[string]int
	if code := ts.call(http.MethodGet, base+"/sos-summary", nil, nil, &count); code != http.StatusOK || count["received_last_24h"] != 1 {
		t.Fatalf("summary: %d %+v", code, count)
	}
}

func TestNewPoskoForumIsUsableRightAway(t *testing.T) {
	ts, _ := forumServer(t)
	owner, _ := ts.newDevice()
	ts.forumList()

	var site struct {
		community.Shelter
		ForumID string `json:"forum_id"`
	}
	if code := ts.call(http.MethodPost, "/api/regions/magelang-sleman/poskos", newProposal("0b8d3f5e-6a41-4c7e-9d2a-5f1c8e7b3a90", safeLat, safeLng), owner, &site); code != http.StatusOK {
		t.Fatalf("create: %d", code)
	}
	if site.ForumID != "magelang-sleman:"+site.ID {
		t.Fatalf("forum id in the response: %q", site.ForumID)
	}
	if code, _ := ts.postForumMessage(owner, site.ForumID, "client-0001", "Kami buka sekarang"); code != http.StatusCreated {
		t.Fatalf("post right after create: %d", code)
	}
	var page forumPageJSON
	if code := ts.call(http.MethodGet, "/api/forums/"+site.ForumID+"/messages", nil, nil, &page); code != http.StatusOK || len(page.Items) != 1 {
		t.Fatalf("read right after create: %d %+v", code, page)
	}

	var closed struct {
		ForumID string `json:"forum_id"`
		State   string `json:"state"`
	}
	if code := ts.call(http.MethodPost, "/api/poskos/"+site.ID+"/archive", nil, owner, &closed); code != http.StatusOK || closed.ForumID != site.ForumID || closed.State != "archived" {
		t.Fatalf("archive: %d %+v", code, closed)
	}
	if code, e := ts.errorCode(http.MethodPost, "/api/forums/"+site.ForumID+"/messages", map[string]any{"client_id": "client-0002", "text": "halo"}, owner); code != http.StatusConflict || e != "forum_closed" {
		t.Fatalf("post right after archive: %d %q", code, e)
	}
}

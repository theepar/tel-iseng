package routes

import (
	"context"
	"net/http"
	"slices"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

func TestCommunitySheltersPublishAndArchive(t *testing.T) {
	ts := newTestServer(t, false)
	member, _ := ts.newDevice()
	outsider, _ := ts.newDevice()
	var group groups.Group
	if code := ts.call(http.MethodPost, "/api/groups", map[string]string{"name": "Evacuation team"}, member, &group); code != http.StatusCreated {
		t.Fatalf("create group: %d", code)
	}

	groupPath := "/api/groups/" + group.ID + "/shelters"
	packPath := "/api/pack/magelang-sleman"
	lat, lng := -7.6, 110.42
	proposal := community.Proposal{
		RequestID: "eaa5ff7d-27b2-4cdf-9058-e4a519be6826", RegionSlug: "magelang-sleman",
		Name: "Community Hall", Kind: "posko", Lat: &lat, Lng: &lng,
		Details: community.Details{Description: "Main hall", Needs: "Drinking water", Capacity: 30},
	}
	if code := ts.call(http.MethodPost, groupPath, proposal, outsider, nil); code != http.StatusNotFound {
		t.Fatalf("outsider submitted a shelter: %d", code)
	}
	var baseline region.Pack
	if code := ts.call(http.MethodGet, packPath, nil, nil, &baseline); code != http.StatusOK {
		t.Fatalf("get original pack: %d", code)
	}
	var site, retry community.Shelter
	if code := ts.call(http.MethodPost, groupPath, proposal, member, &site); code != http.StatusOK || site.State != "pending" {
		t.Fatalf("submit: %d %+v", code, site)
	}
	if code := ts.call(http.MethodPost, groupPath, proposal, member, &retry); code != http.StatusOK || retry.ID != site.ID {
		t.Fatalf("retry: %d %+v", code, retry)
	}
	var pending region.Pack
	if code := ts.call(http.MethodGet, packPath+"?since="+baseline.DataVersion, nil, nil, &pending); code != http.StatusOK || pending.Changed || pending.DataVersion != baseline.DataVersion {
		t.Fatalf("pending shelter changed public pack: %d %+v", code, pending)
	}
	if _, err := ts.sites.Publish(context.Background(), site.ID); err != nil {
		t.Fatal(err)
	}

	changed := community.Details{Description: "Enter from the north gate", Needs: "Blankets", Capacity: 25}
	sitePath := groupPath + "/" + site.ID
	if code := ts.call(http.MethodPut, sitePath, changed, outsider, nil); code != http.StatusNotFound {
		t.Fatalf("outsider updated: %d", code)
	}
	if code := ts.call(http.MethodPut, sitePath, changed, member, nil); code != http.StatusOK {
		t.Fatalf("update details: %d", code)
	}
	var published region.Pack
	if code := ts.call(http.MethodGet, packPath+"?since="+baseline.DataVersion, nil, nil, &published); code != http.StatusOK || !published.Changed {
		t.Fatalf("fetch published site: %d %+v", code, published)
	}
	i := slices.IndexFunc(published.Shelters, func(s region.Shelter) bool { return s.ID == site.ID })
	if i < 0 || published.Shelters[i].Needs != "Blankets" || published.Shelters[i].Source != "community" {
		t.Fatalf("published site missing current details: %+v", published.Shelters)
	}

	if code := ts.call(http.MethodPost, sitePath+"/archive", nil, member, &site); code != http.StatusOK || site.State != "archived" {
		t.Fatalf("archive: %d %+v", code, site)
	}
	var afterArchive region.Pack
	if code := ts.call(http.MethodGet, packPath+"?since="+published.DataVersion, nil, nil, &afterArchive); code != http.StatusOK ||
		!afterArchive.Changed || len(afterArchive.Shelters) != len(baseline.Shelters) {
		t.Fatalf("archive public pack: %d %+v", code, afterArchive)
	}
	var list struct {
		Shelters []community.Shelter `json:"shelters"`
	}
	if code := ts.call(http.MethodGet, groupPath, nil, member, &list); code != http.StatusOK ||
		len(list.Shelters) != 1 || list.Shelters[0].State != "archived" {
		t.Fatalf("group archive: %d %+v", code, list)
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

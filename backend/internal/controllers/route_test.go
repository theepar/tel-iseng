package controllers

import (
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/routing"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

func routeHandler(t *testing.T) Routes {
	t.Helper()
	regions, err := region.Load("../testdata")
	if err != nil {
		t.Fatal(err)
	}
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "c.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	adv := routing.NewAdvisor(community.NewStore(db, regions), closures.NewStore(db, regions), routing.NewClient("http://127.0.0.1:1"))
	return Routes{Advisor: adv, Log: slog.New(slog.DiscardHandler)}
}

func adviceStatus(c Routes, query string) (int, string) {
	req := httptest.NewRequest(http.MethodGet, "/api/regions/nowhere/route-advice"+query, nil)
	req.SetPathValue("slug", "nowhere")
	rec := httptest.NewRecorder()
	c.Advice(rec, req)
	var body struct {
		Error string `json:"error"`
	}
	json.Unmarshal(rec.Body.Bytes(), &body)
	return rec.Code, body.Error
}

func TestAdviceValidatesPeopleNeedsAndHeading(t *testing.T) {
	c := routeHandler(t)
	base := "?lat=-7.62&lng=110.42"
	bad := []struct{ query, err string }{
		{"&people=0", "bad_people"},
		{"&people=-3", "bad_people"},
		{"&people=501", "bad_people"},
		{"&people=x", "bad_people"},
		{"&people=2.5", "bad_people"},
		{"&needs=", "bad_needs"},
		{"&needs=wifi", "bad_needs"},
		{"&needs=water,", "bad_needs"},
		{"&needs=water,,power", "bad_needs"},
		{"&needs=water,wifi", "bad_needs"},
		{"&heading=-1", "bad_heading"},
		{"&heading=360.5", "bad_heading"},
		{"&heading=361", "bad_heading"},
		{"&heading=north", "bad_heading"},
		{"&heading=NaN", "bad_heading"},
		{"&heading=Inf", "bad_heading"},
	}
	for _, tc := range bad {
		if code, e := adviceStatus(c, base+tc.query); code != http.StatusBadRequest || e != tc.err {
			t.Errorf("%q: HTTP %d %q, want 400 %q", tc.query, code, e, tc.err)
		}
	}
	good := []string{
		"", "&people=1", "&people=500", "&people=", "&heading=0", "&heading=360", "&heading=359.9", "&heading=",
		"&needs=accessible", "&needs=Water,water,TOILET", "&needs=accessible,water,toilet,kitchen,power,medical",
		"&people=120&needs=medical,accessible&heading=271.5&mode=pedestrian&limit=2",
	}
	for _, q := range good {
		if code, e := adviceStatus(c, base+q); code != http.StatusNotFound || e != "region_not_found" {
			t.Errorf("%q: HTTP %d %q, want the request to pass validation and reach the region lookup", q, code, e)
		}
	}
}

func TestAdviceChecksParametersInOrder(t *testing.T) {
	c := routeHandler(t)
	cases := []struct{ query, err string }{
		{"?lat=x&lng=1&people=0&needs=x&heading=x", "bad_location"},
		{"?lat=1&lng=1&mode=boat&people=0", "bad_mode"},
		{"?lat=1&lng=1&limit=9&people=0", "bad_limit"},
		{"?lat=1&lng=1&people=0&needs=x&heading=x", "bad_people"},
		{"?lat=1&lng=1&people=1&needs=x&heading=x", "bad_needs"},
		{"?lat=1&lng=1&people=1&needs=water&heading=x", "bad_heading"},
	}
	for _, tc := range cases {
		if code, e := adviceStatus(c, tc.query); code != http.StatusBadRequest || e != tc.err {
			t.Errorf("%q: HTTP %d %q, want 400 %q", tc.query, code, e, tc.err)
		}
	}
}

package magma

import (
	"context"
	"encoding/json"
	"net/url"
	"testing"
	"time"
)

type pagedAPI struct{ calls map[string]int }

func (p *pagedAPI) Get(_ context.Context, path string, query url.Values) (any, error) {
	p.calls[path+"?"+query.Get("page")]++
	var doc any
	body := `{"data":[]}`
	switch query.Get("page") {
	case "1", "2":
		body = `{"data":[{"id":"` + path + query.Get("page") + `","local_datetime":"2026-12-0` + query.Get("page") + `","latitude":"-7.5","longitude":"110.4","kabupaten_kota":"SLEMAN"}]}`
	}
	err := json.Unmarshal([]byte(body), &doc)
	return doc, err
}

func TestMapBackfillsOnceAndSurvivesOutage(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	api := &pagedAPI{calls: map[string]int{}}
	a.API = api

	if _, err := a.Map(ctx); err == nil {
		t.Fatal("no data yet")
	}
	if err := a.RefreshMap(ctx); err != nil {
		t.Fatal(err)
	}
	if err := a.RefreshMap(ctx); err != nil || api.calls[pathMovementList+"?1"] != 1 {
		t.Fatalf("must not refetch early: %v %v", err, api.calls)
	}
	e.now = e.now.Add(MapEvery)
	if err := a.RefreshMap(ctx); err != nil {
		t.Fatal(err)
	}
	if api.calls[pathMovementList+"?1"] != 2 || api.calls[pathMovementList+"?2"] != 1 {
		t.Fatalf("older pages must be fetched once: %v", api.calls)
	}

	e.now = e.now.Add(48 * time.Hour)
	data, err := a.Map(ctx)
	if err != nil || !data.Stale {
		t.Fatalf("want stale saved data, got %+v %v", data, err)
	}
	if len(data.GroundMovements) != 2 || data.GroundMovements[0].Datetime != "2026-12-02" || data.GroundMovements[0].Title != "SLEMAN" {
		t.Fatalf("movements = %+v", data.GroundMovements)
	}
}

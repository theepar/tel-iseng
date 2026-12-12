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

type historyAPI struct{}

func (historyAPI) Get(_ context.Context, path string, query url.Values) (any, error) {
	body := `{"data":[]}`
	if query.Get("page") == "1" {
		switch path {
		case pathMovementList:
			body = `{"data":[{"id":"m","judul":"Laporan","local_datetime":"2025-01-02 10:00:00","time_zone":"WIB","latitude":0,"longitude":0,"kecamatan":"BATAHAN"}]}`
		case pathQuakeList:
			body = `{"data":[{"id":"q","lokasi":"X","magnitude":5.4,"kedalaman":10,"local_datetime":"2026-11-22 14:00:00","time_zone":"WIT","latitude":3.1,"longitude":126.5,"deskripsi":"<p>Analisis</p>","rekomendasi":"Pusat gempa berjarak 297 km dari kota"}]}`
		case pathVenList:
			body = `{"data":[{"id":"new","nama_gunung_api":"Ibu","iso_datetime":"2026-12-09T00:00:00Z","latitude":1.4,"longitude":127.6,"tingkat_aktivitas":"Level II (Waspada)","deskripsi":{"visual":"Kolom abu"},"rekomendasi":["Tidak beraktivitas dalam radius 2 km.","Sektor utara sejauh 3,5 km."]},{"id":"old","nama_gunung_api":"Ibu","iso_datetime":"2020-01-01T00:00:00Z","latitude":1.4,"longitude":127.6}]}`
		}
	}
	var doc any
	err := json.Unmarshal([]byte(body), &doc)
	return doc, err
}

func TestHistoryKeepsDetailAndDropsBadPoints(t *testing.T) {
	e := newEnv(t)
	e.now = time.Date(2026, 12, 12, 0, 0, 0, 0, time.UTC)
	a := e.aggregator()
	a.API = historyAPI{}
	if err := a.RefreshMap(ctx); err != nil {
		t.Fatal(err)
	}

	h, err := a.History(ctx)
	if err != nil || len(h.Events) != 3 {
		t.Fatalf("history = %+v %v", h, err)
	}
	ven, quake, move := h.Events[0], h.Events[1], h.Events[2]
	if ven.ID != "new" || ven.Level != 2 || ven.Detail != "Kolom abu" || ven.Kind != "eruption" {
		t.Fatalf("eruption = %+v", ven)
	}
	if quake.Datetime != "2026-11-22T14:00:00+09:00" || *quake.Magnitude != 5.4 || *quake.DepthKm != 10 || quake.Detail != "Analisis" {
		t.Fatalf("earthquake = %+v", quake)
	}
	if move.Lat != nil || move.Title != "Laporan" || move.Location != "BATAHAN" || move.Advice != "" {
		t.Fatalf("movement = %+v", move)
	}
	data, err := a.Map(ctx)
	if err != nil || len(data.GroundMovements) != 0 || len(data.Earthquakes) != 1 {
		t.Fatalf("map = %+v %v", data, err)
	}
	if ven.DangerRadiusKm == nil || *ven.DangerRadiusKm != 3.5 || quake.DangerRadiusKm != nil || move.DangerRadiusKm != nil {
		t.Fatalf("history radius: eruption %v earthquake %v movement %v", ven.DangerRadiusKm, quake.DangerRadiusKm, move.DangerRadiusKm)
	}
	if len(data.Eruptions) != 1 || data.Eruptions[0].DangerRadiusKm == nil || *data.Eruptions[0].DangerRadiusKm != 3.5 || data.Earthquakes[0].DangerRadiusKm != nil {
		t.Fatalf("map radius: eruptions %+v earthquakes %+v", data.Eruptions, data.Earthquakes)
	}
}

func TestMapTakesRadiusOfQuietVolcanoFromReportList(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	a.storeVolcanoes(ctx, []VolcanoLevel{{Code: "KLD", Level: 1}, {Code: "CIR", Level: 1}})
	reports := []byte(`[{"gunung_api":{"code":"KLD"},"laporan_terakhir":{"rekomendasi":["Tidak memasuki kawah dalam radius 500 meter."]}},{"gunung_api":{"code":"CIR"},"laporan_terakhir":{"rekomendasi":"Waspada gas."}}]`)
	if err := a.Cache.Put(ctx, keyFeed+"reports", reports, e.now.Add(feedFresh), e.now.Add(MapRetain)); err != nil {
		t.Fatal(err)
	}

	data, err := a.Map(ctx)
	if err != nil || len(data.Volcanoes) != 2 {
		t.Fatalf("map = %+v %v", data, err)
	}
	stated, silent := data.Volcanoes[0].DangerRadiusKm, data.Volcanoes[1].DangerRadiusKm
	if stated == nil || *stated != 0.5 || silent != nil {
		t.Fatalf("radius: stated %v silent %v", stated, silent)
	}
}

type calmVolcanoAPI struct{}

func (calmVolcanoAPI) Get(_ context.Context, path string, _ url.Values) (any, error) {
	body := `{"data":[]}`
	if path == pathVolcanoList {
		body = `{"data":[{"ga_code":"XYZ","ga_nama_gapi":"Uji","ga_status":2,"ga_lat_gapi":1.4,"ga_lon_gapi":127.6}]}`
	}
	var doc any
	err := json.Unmarshal([]byte(body), &doc)
	return doc, err
}

func TestStatusKeepsRadiusOfLevelTwoVolcanoFromItsReport(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	a.API = calmVolcanoAPI{}
	report := []byte(`{"code":"XYZ","rekomendasi":"Tidak mendekati kawah dalam radius 2 km."}`)
	if err := a.Cache.Put(ctx, keyVarPref+"XYZ", report, e.now.Add(VarFresh), e.now.Add(MapRetain)); err != nil {
		t.Fatal(err)
	}

	st, err := a.refresh(ctx)
	if err != nil || st == nil || len(st.VolcanoLevels) != 1 {
		t.Fatalf("status = %+v %v", st, err)
	}
	if got := st.VolcanoLevels[0].DangerRadiusKm; got == nil || *got != 2 {
		t.Fatalf("radius = %v", got)
	}
}

func TestMovementLocationComesFromReportTitle(t *testing.T) {
	r := Record{}
	movementDetail(map[string]any{
		"judul": "Laporan Gerakan Tanah Di Kecamatan Keo Tengah, Kabupaten Nagekeo, Provinsi NTT",
		"rekomendasi": []any{"<p>Waspada saat hujan</p>"},
	}, &r)
	if r.Location != "Kecamatan Keo Tengah, Kabupaten Nagekeo, Provinsi NTT" || r.Title != "Kabupaten Nagekeo" || r.Advice != "Waspada saat hujan" {
		t.Fatalf("record = %+v", r)
	}
}

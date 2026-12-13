package routes

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/region"
)

func TestBasemapOverHTTP(t *testing.T) {
	var path string
	ts := newTestServer(t, true, func(d *Deps) {
		path = d.Regions.TilesPath(region.BasemapSlug)
		if err := os.WriteFile(path, bytes.Repeat([]byte("b"), 500), 0o644); err != nil {
			t.Fatal(err)
		}
	})

	var index struct {
		Basemap *region.Basemap `json:"basemap"`
	}
	if code := ts.call("GET", "/api/regions", nil, nil, &index); code != http.StatusOK {
		t.Fatalf("regions: HTTP %d", code)
	}
	if index.Basemap == nil || index.Basemap.TilesSizeBytes != 500 || index.Basemap.TilesURL != "/tiles/indonesia.mbtiles" {
		t.Fatalf("basemap = %+v", index.Basemap)
	}

	var first syncBody
	if code := ts.call("GET", syncPath(nil), nil, nil, &first); code != http.StatusOK {
		t.Fatalf("sync: HTTP %d", code)
	}
	if first.BaseTiles == nil || first.BaseTiles.Version == "" || first.BaseTiles.Version != index.Basemap.TilesVersion || first.BaseTiles.SizeBytes != 500 ||
		first.BaseTiles.URL != "/tiles/indonesia.mbtiles" {
		t.Fatalf("base_tiles = %+v", first.BaseTiles)
	}
	if first.Tiles == nil || first.Tiles.SizeBytes != 1000 {
		t.Fatalf("region tiles must stay independent: %+v", first.Tiles)
	}

	var again syncBody
	ts.call("GET", syncPath(url.Values{"pack": {first.Pack.DataVersion}, "tiles": {first.Tiles.Version},
		"base_tiles": {first.BaseTiles.Version}, "forums": {strconv.FormatInt(first.Forums.Cursor, 10)}}), nil, nil, &again)
	if again.BaseTiles != nil {
		t.Fatalf("installed version is current: %+v", again.BaseTiles)
	}
	replacedAt := time.Now().Add(-time.Hour)
	if err := os.Chtimes(path, replacedAt, replacedAt); err != nil {
		t.Fatal(err)
	}
	if code := ts.call("GET", syncPath(url.Values{"base_tiles": {first.BaseTiles.Version}}), nil, nil, &again); code != http.StatusOK {
		t.Fatalf("sync with previous basemap version: HTTP %d", code)
	}
	if again.BaseTiles == nil || again.BaseTiles.Version == first.BaseTiles.Version {
		t.Fatalf("same-size replacement did not change the version: %+v", again.BaseTiles)
	}

	req, _ := http.NewRequest("GET", ts.URL+"/tiles/indonesia.mbtiles", nil)
	req.Header.Set("Range", "bytes=400-")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusPartialContent || len(b) != 100 {
		t.Fatalf("basemap range: %d len=%d", resp.StatusCode, len(b))
	}
}

func TestNoBasemapNoField(t *testing.T) {
	ts := newTestServer(t, true)
	var raw map[string]json.RawMessage
	if code := ts.call("GET", "/api/regions", nil, nil, &raw); code != http.StatusOK {
		t.Fatalf("regions: HTTP %d", code)
	}
	if _, has := raw["basemap"]; has {
		t.Fatal("no basemap file: the field must be absent")
	}
	if code := ts.call("GET", "/tiles/indonesia.mbtiles", nil, nil, nil); code != http.StatusNotFound {
		t.Fatalf("missing basemap: HTTP %d, want 404", code)
	}
}

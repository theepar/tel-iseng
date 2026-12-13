package controllers

import (
	"bytes"
	"database/sql"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/region"
)

func TestVectorTilesUseTMSRowsAndSkipUncoveredTiles(t *testing.T) {
	root := t.TempDir()
	for _, name := range []string{"regions", "tiles"} {
		if err := os.Mkdir(filepath.Join(root, name), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	store, err := region.Load(root)
	if err != nil {
		t.Fatal(err)
	}
	path := store.TilesPath(region.VectorArchive)
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`
		CREATE TABLE metadata (name TEXT, value TEXT);
		INSERT INTO metadata VALUES ('format', 'pbf');
		CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB);
		INSERT INTO tiles VALUES (2, 1, 3, x'1f8b08');
	`); err != nil {
		t.Fatal(err)
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	api := NewVectorMaps(store, slog.Default())
	if api.db == nil {
		t.Fatal("expected vector archive to open")
	}
	defer api.db.Close()
	mux := http.NewServeMux()
	mux.HandleFunc("GET /tiles/vector/{z}/{x}/{file}", api.Tile)
	for _, entry := range []struct {
		path string
		want int
	}{
		{"/tiles/vector/2/1/0.pbf", http.StatusOK},
		{"/tiles/vector/2/1/3.pbf", http.StatusNoContent},
		{"/tiles/vector/2/4/0.pbf", http.StatusBadRequest},
		{"/tiles/vector/2/1/0.pbf?v=old", http.StatusNotFound},
	} {
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, httptest.NewRequest(http.MethodGet, entry.path, nil))
		if w.Code != entry.want {
			t.Fatalf("%s: status %d, want %d", entry.path, w.Code, entry.want)
		}
		if w.Code == http.StatusOK && (w.Header().Get("Content-Encoding") != "gzip" ||
			!bytes.Equal(w.Body.Bytes(), []byte{0x1f, 0x8b, 8})) {
			t.Fatal("PBF tile did not preserve compressed representation")
		}
	}
}

package region

import (
	"database/sql"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strings"

	_ "modernc.org/sqlite"
)

const VectorArchive = "vector-indonesia-z14"

type VectorPack struct {
	Slug      string `json:"slug"`
	Name      string `json:"name"`
	URL       string `json:"url"`
	Version   string `json:"version"`
	SizeBytes int64  `json:"size_bytes"`
	MinZoom   int    `json:"min_zoom"`
	MaxZoom   int    `json:"max_zoom"`
}

var vectorPacks = []struct{ slug, name string }{
	{"vector-indonesia", "Indonesia"},
	{"vector-sumatra", "Sumatra"},
	{"vector-jawa-bali", "Jawa dan Bali"},
	{"vector-kalimantan", "Kalimantan"},
	{"vector-sulawesi", "Sulawesi"},
	{"vector-nusa-tenggara", "Nusa Tenggara"},
	{"vector-maluku", "Maluku"},
	{"vector-papua", "Papua"},
}

func (s *Store) VectorPacks() []VectorPack {
	var packs []VectorPack
	for _, entry := range vectorPacks {
		info, err := os.Stat(s.TilesPath(entry.slug))
		if err != nil || !info.Mode().IsRegular() || info.Size() == 0 {
			continue
		}
		minZoom, maxZoom := 10, 14
		if entry.slug == "vector-indonesia" {
			minZoom, maxZoom = 0, 9
		}
		packs = append(packs, VectorPack{
			Slug: entry.slug, Name: entry.name, URL: "/tiles/" + entry.slug + ".mbtiles",
			Version: VectorVersion(info), SizeBytes: info.Size(), MinZoom: minZoom, MaxZoom: maxZoom,
		})
	}
	return packs
}

func (s *Store) OpenVectorArchive() (*sql.DB, string, error) {
	path, err := filepath.Abs(s.TilesPath(VectorArchive))
	if err != nil {
		return nil, "", err
	}
	info, err := os.Stat(path)
	if err != nil {
		return nil, "", err
	}
	path = "/" + strings.TrimPrefix(filepath.ToSlash(path), "/")
	uri := url.URL{Scheme: "file", Path: path, RawQuery: "mode=ro&immutable=1"}
	db, err := sql.Open("sqlite", uri.String())
	if err != nil {
		return nil, "", err
	}
	db.SetMaxOpenConns(8)
	var format string
	err = db.QueryRow("SELECT value FROM metadata WHERE name = 'format'").Scan(&format)
	if err != nil || format != "pbf" {
		db.Close()
		return nil, "", fmt.Errorf("invalid vector archive format %q: %v", format, err)
	}
	return db, VectorVersion(info), nil
}

func VectorVersion(info os.FileInfo) string {
	return fmt.Sprintf("%x-%x", info.ModTime().UnixNano(), info.Size())
}

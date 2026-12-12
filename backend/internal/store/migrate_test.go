package store

import (
	"database/sql"
	"path/filepath"
	"strings"
	"testing"
)

func TestOpenPoskosMigrationKeepsPublishedShelters(t *testing.T) {
	db, err := sql.Open("sqlite", filepath.Join(t.TempDir(), "m.db")+"?_pragma=foreign_keys(1)")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	db.SetMaxOpenConns(1)

	names, err := migrationsFS.ReadDir("migrations")
	if err != nil {
		t.Fatal(err)
	}
	apply := func(prefix string) {
		for _, n := range names {
			if !strings.HasPrefix(n.Name(), prefix) {
				continue
			}
			body, err := migrationsFS.ReadFile("migrations/" + n.Name())
			if err != nil {
				t.Fatal(err)
			}
			if _, err := db.Exec(string(body)); err != nil {
				t.Fatalf("%s: %v", n.Name(), err)
			}
		}
	}
	for _, p := range []string{"0001", "0002", "0003", "0004", "0005", "0006", "0007", "0008"} {
		apply(p)
	}
	for _, q := range []string{
		`INSERT INTO devices (device_id, pubkey, created_at, last_seen) VALUES ('aaaaaaaaaaaaaaaa', x'01', 1, 1)`,
		`INSERT INTO user_groups (id, name, secret_enc, created_by, created_at) VALUES ('g1', 'Relawan', x'00', 'aaaaaaaaaaaaaaaa', 1)`,
		`INSERT INTO community_shelters (id, group_id, request_id, region_slug, name, kind, address, latitude, longitude, capacity, description, needs, state, updated_at)
		 VALUES ('s-pub', 'g1', 'r1', 'x', 'Balai', 'posko', 'Jl', -7.6, 110.4, 10, 'd', 'n', 'published', 5),
		        ('s-old', 'g1', 'r2', 'x', 'Lama', 'posko', 'Jl', -7.6, 110.4, 10, 'd', 'n', 'archived', 6),
		        ('s-pend', 'g1', 'r3', 'x', 'Tunggu', 'posko', 'Jl', -7.6, 110.4, 10, 'd', 'n', 'pending', 7)`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	apply("0009")

	rows, err := db.Query(`SELECT id, device_id, state FROM poskos ORDER BY id`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var got []string
	for rows.Next() {
		var id, dev, state string
		if err := rows.Scan(&id, &dev, &state); err != nil {
			t.Fatal(err)
		}
		got = append(got, id+":"+dev+":"+state)
	}
	if strings.Join(got, ",") != "s-old:aaaaaaaaaaaaaaaa:archived,s-pub:aaaaaaaaaaaaaaaa:published" {
		t.Fatalf("poskos after migration: %v", got)
	}
	var tables int
	db.QueryRow(`SELECT COUNT(*) FROM sqlite_master WHERE name IN ('user_groups', 'group_members', 'community_shelters')`).Scan(&tables)
	if tables != 0 {
		t.Fatalf("group tables must be gone: %d", tables)
	}
}

func TestForumNamesMigrationKeepsTheNewestName(t *testing.T) {
	db, err := sql.Open("sqlite", filepath.Join(t.TempDir(), "m.db")+"?_pragma=foreign_keys(1)")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	db.SetMaxOpenConns(1)

	names, err := migrationsFS.ReadDir("migrations")
	if err != nil {
		t.Fatal(err)
	}
	run := func(q string) {
		t.Helper()
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	apply := func(n string) {
		t.Helper()
		body, err := migrationsFS.ReadFile("migrations/" + n)
		if err != nil {
			t.Fatal(err)
		}
		run(string(body))
	}
	var newer []string
	for _, n := range names {
		if n.Name() < "0012" {
			apply(n.Name())
		} else {
			newer = append(newer, n.Name())
		}
	}
	run(`INSERT INTO forums (id, region_slug, posko_id, name, lat, lng, status, created_at, updated_at)
		VALUES ('f1', 'x', 'p1', 'Posko', -7.6, 110.4, 'open', 1, 1)`)
	run(`INSERT INTO forum_messages (forum_id, device_id, client_id, name, text, created_at)
		VALUES ('f1', 'aaaa', 'c1', 'Raisa', 'satu', 1), ('f1', 'bbbb', 'c2', 'Dep', 'dua', 2),
		       ('f1', 'aaaa', 'c3', 'Raisa-123', 'tiga', 3)`)
	for _, n := range newer {
		apply(n)
	}

	var got string
	if err := db.QueryRow(`SELECT group_concat(name) FROM (SELECT name FROM forum_messages ORDER BY id)`).Scan(&got); err != nil {
		t.Fatal(err)
	}
	if got != "Raisa-123,Dep,Raisa-123" {
		t.Fatalf("names after migration: %s", got)
	}
}

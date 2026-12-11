package hazard

import (
	"encoding/json"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/region"
)

const square = `{"type":"Polygon","coordinates":[[[110.0,-7.0],[110.2,-7.0],[110.2,-7.2],[110.0,-7.2],[110.0,-7.0]]]}`

func zones() []region.HazardZone {
	return []region.HazardZone{
		{ID: "a", Name: "KRB III", Kind: "krb3", Geometry: json.RawMessage(square)},
		{ID: "b", Name: "KRB II", Kind: "krb2", Geometry: json.RawMessage(`{"type":"MultiPolygon","coordinates":[[[[111.0,-7.0],[111.2,-7.0],[111.2,-7.2],[111.0,-7.2],[111.0,-7.0]]]]}`)},
	}
}

func TestPointInRing(t *testing.T) {
	ring := ClosureRing(-7.6, 110.4)
	if !InRing(ring, -7.6, 110.4) || InRing(ring, -7.6, 110.41) || InRing(ring, -7.61, 110.4) {
		t.Fatal("point in ring")
	}
}

func TestRingsFilterByKind(t *testing.T) {
	if n := len(Rings(zones(), RouteKinds)); n != 1 {
		t.Fatalf("routing avoids krb3 only: %d", n)
	}
	if n := len(Rings(zones(), PoskoKinds)); n != 2 {
		t.Fatalf("a posko also avoids krb2: %d", n)
	}
}

func TestCheckReportsEveryZoneThePointIsIn(t *testing.T) {
	hits := Check(zones(), PoskoKinds, -7.1, 110.1)
	if len(hits) != 1 || hits[0].Kind != "krb3" || hits[0].Name != "KRB III" {
		t.Fatalf("inside krb3: %+v", hits)
	}
	if hits := Check(zones(), PoskoKinds, -7.1, 111.1); len(hits) != 1 || hits[0].Kind != "krb2" {
		t.Fatalf("inside krb2 multipolygon: %+v", hits)
	}
	if hits := Check(zones(), PoskoKinds, -7.1, 112); len(hits) != 0 {
		t.Fatalf("outside: %+v", hits)
	}
	if hits := Check(zones(), RouteKinds, -7.1, 111.1); len(hits) != 0 {
		t.Fatalf("kind filter: %+v", hits)
	}
}

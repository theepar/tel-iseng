package community

import "testing"

func TestZoneErrorMessageIsStable(t *testing.T) {
	var err error = &ZoneError{}
	if err.Error() != "inside_hazard_zone" {
		t.Fatalf("unexpected message %q", err.Error())
	}
}

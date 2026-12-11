package seal

import (
	"bytes"
	"testing"
)

func TestSealRoundTrip(t *testing.T) {
	s, err := New(bytes.Repeat([]byte{7}, 32))
	if err != nil {
		t.Fatal(err)
	}
	ct := s.Seal([]byte("group secret"), []byte("grp1"))
	got, err := s.Open(ct, []byte("grp1"))
	if err != nil || string(got) != "group secret" {
		t.Fatalf("open: %q %v", got, err)
	}
	if _, err := s.Open(ct, []byte("grp2")); err == nil {
		t.Fatal("ciphertext must be bound to its group id")
	}
	ct[len(ct)-1] ^= 1
	if _, err := s.Open(ct, []byte("grp1")); err == nil {
		t.Fatal("tampered ciphertext must fail")
	}
	if _, err := New([]byte("short")); err == nil {
		t.Fatal("short key must fail")
	}
}

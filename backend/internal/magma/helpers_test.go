package magma

import (
	"context"
	"encoding/json"
	"net/http"
	"testing"
	"time"
)

func TestRetryAfterReadsSecondsDatesAndFallsBack(t *testing.T) {
	now := time.Date(2026, 12, 12, 10, 0, 0, 0, time.UTC)
	fallback := 7 * time.Second
	if got := retryAfter("30", now, fallback); got != 30*time.Second {
		t.Fatalf("seconds: %v", got)
	}
	date := now.Add(90 * time.Second).UTC().Format(http.TimeFormat)
	if got := retryAfter(date, now, fallback); got != 90*time.Second {
		t.Fatalf("http date: %v", got)
	}
	past := now.Add(-time.Minute).UTC().Format(http.TimeFormat)
	for _, h := range []string{"", "soon", "0", "-5", past} {
		if got := retryAfter(h, now, fallback); got != fallback {
			t.Fatalf("%q: %v", h, got)
		}
	}
}

func TestLoginExpiryAcceptsKnownLayouts(t *testing.T) {
	want := time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC)
	for _, in := range []string{"2026-12-12", "2026-12-12 08:30:00"} {
		if got := loginExpiry(in); !got.Equal(want) {
			t.Fatalf("%q: %v", in, got)
		}
	}
	if got := loginExpiry("2026-12-12T08:30:00Z"); !got.Equal(time.Date(2026, 12, 12, 8, 30, 0, 0, time.UTC)) {
		t.Fatalf("rfc3339: %v", got)
	}
	if got := loginExpiry("not a date"); !got.IsZero() {
		t.Fatalf("garbage: %v", got)
	}
}

func TestWaitForHonoursContext(t *testing.T) {
	if err := waitFor(context.Background(), time.Millisecond); err != nil {
		t.Fatal(err)
	}
	cancelled, cancel := context.WithCancel(context.Background())
	cancel()
	if err := waitFor(cancelled, time.Hour); err == nil {
		t.Fatal("expected the context error")
	}
}

func TestParseBoolUnderstandsMixedPayloads(t *testing.T) {
	cases := []struct {
		in   any
		want bool
	}{
		{true, true}, {false, false},
		{json.Number("1"), true}, {json.Number("0"), false},
		{float64(2), true}, {float64(0), false},
		{"Ya", true}, {"false", false}, {"0", false}, {"  ", false},
		{"Tidak ada", false}, {nil, false}, {[]int{1}, false},
	}
	for _, c := range cases {
		if got := parseBool(c.in); got != c.want {
			t.Errorf("%#v: got %v", c.in, got)
		}
	}
}

func TestNumParsesStringsNumbersAndRejectsRest(t *testing.T) {
	m := map[string]any{
		"a": json.Number("4.5"), "b": float64(3), "c": "2,5 km",
		"d": "   ", "e": "abc", "f": true,
	}
	for key, want := range map[string]float64{"a": 4.5, "b": 3, "c": 2.5} {
		got := num(m, []string{key})
		if got == nil || *got != want {
			t.Errorf("%s: %v", key, got)
		}
	}
	for _, key := range []string{"d", "e", "f", "missing"} {
		if got := num(m, []string{key}); got != nil {
			t.Errorf("%s should be nil, got %v", key, *got)
		}
	}
}

func TestCachePurgeExpiredDropsOnlyStaleEntries(t *testing.T) {
	e := newEnv(t)
	cache := NewCache(e.db)
	cache.Now = e.clock
	if err := cache.Put(ctx, "short", []byte("1"), e.now.Add(time.Minute), e.now.Add(time.Minute)); err != nil {
		t.Fatal(err)
	}
	if err := cache.Put(ctx, "long", []byte("2"), e.now.Add(time.Hour), e.now.Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	e.now = e.now.Add(10 * time.Minute)
	n, err := cache.PurgeExpired(ctx)
	if err != nil || n != 1 {
		t.Fatalf("purge: %d %v", n, err)
	}
	if got, _ := cache.Get(ctx, "long"); got == nil {
		t.Fatal("fresh entry removed")
	}
}

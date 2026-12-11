package ratelimit

import (
	"testing"
	"time"
)

func TestLimiter(t *testing.T) {
	now := time.Unix(1_000_000, 0)
	l := New(2, time.Minute)
	l.Now = func() time.Time { return now }

	for i := range 2 {
		if ok, _ := l.Allow("a"); !ok {
			t.Fatalf("call %d must pass", i)
		}
	}
	ok, retry := l.Allow("a")
	if ok || retry != time.Minute {
		t.Fatalf("3rd call: ok=%v retry=%v", ok, retry)
	}
	if ok, _ := l.Allow("b"); !ok {
		t.Fatal("other key must pass")
	}

	now = now.Add(time.Minute)
	if ok, _ := l.Allow("a"); !ok {
		t.Fatal("new window must pass")
	}
}

func TestBlockedAndHit(t *testing.T) {
	now := time.Unix(1_000_000, 0)
	l := New(2, time.Minute)
	l.Now = func() time.Time { return now }

	for i := range 5 {
		if blocked, _ := l.Blocked("a"); blocked {
			t.Fatalf("peek %d must not block and must not consume", i)
		}
	}
	l.Hit("a")
	if blocked, _ := l.Blocked("a"); blocked {
		t.Fatal("one hit of two must not block")
	}
	l.Hit("a")
	blocked, retry := l.Blocked("a")
	if !blocked || retry != time.Minute {
		t.Fatalf("after two hits: blocked=%v retry=%v", blocked, retry)
	}
	l.Hit("a")
	if blocked, _ := l.Blocked("b"); blocked {
		t.Fatal("other key must not block")
	}
	now = now.Add(time.Minute)
	if blocked, _ := l.Blocked("a"); blocked {
		t.Fatal("new window must not block")
	}
}

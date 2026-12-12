package alerts

import (
	"context"
	"sync"
	"testing"
	"time"
)

func TestPurgeExpiredKeepsLiveAlerts(t *testing.T) {
	ctx := context.Background()
	s, _ := newStore(t)
	now := time.Unix(1_765_436_400, 0)
	s.Now = func() time.Time { return now }
	if _, err := s.Add(ctx, Alert{Kind: "eruption"}); err != nil {
		t.Fatal(err)
	}
	n, err := s.PurgeExpired(ctx)
	if err != nil || n != 0 {
		t.Fatalf("live alert purged: %d %v", n, err)
	}
	now = now.Add(TTL + time.Minute)
	n, err = s.PurgeExpired(ctx)
	if err != nil || n != 1 {
		t.Fatalf("expired alert kept: %d %v", n, err)
	}
}

func TestPurgeAllRemovesEverything(t *testing.T) {
	ctx := context.Background()
	s, _ := newStore(t)
	for range 3 {
		if _, err := s.Add(ctx, Alert{Kind: "eruption"}); err != nil {
			t.Fatal(err)
		}
	}
	n, err := s.PurgeAll(ctx)
	if err != nil || n != 3 {
		t.Fatalf("purge all: %d %v", n, err)
	}
	n, err = s.PurgeAll(ctx)
	if err != nil || n != 0 {
		t.Fatalf("second purge: %d %v", n, err)
	}
}

func TestPushRunWakesOnNewAlertAndStopsWithContext(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	s, _ := newStore(t)
	var mu sync.Mutex
	var topics []string
	woke := make(chan struct{}, 4)
	send := func(_ context.Context, topic string, _ time.Duration) (time.Duration, error) {
		mu.Lock()
		topics = append(topics, topic)
		mu.Unlock()
		woke <- struct{}{}
		return 0, nil
	}
	push, err := s.NewPush(ctx, "tel-iseng", []string{"region-a"}, send)
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan struct{})
	go func() {
		push.Run(ctx, discardLogger())
		close(done)
	}()
	if _, err := s.Add(ctx, Alert{Kind: "eruption"}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-woke:
	case <-time.After(3 * time.Second):
		t.Fatal("no wake after a new alert")
	}
	cancel()
	select {
	case <-done:
	case <-time.After(3 * time.Second):
		t.Fatal("Run did not stop with its context")
	}
	mu.Lock()
	defer mu.Unlock()
	if len(topics) != 1 || topics[0] != "region-a" {
		t.Fatalf("unexpected wakes: %v", topics)
	}
}

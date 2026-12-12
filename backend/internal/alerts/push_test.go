package alerts

import (
	"context"
	"errors"
	"reflect"
	"testing"
	"time"
)

func TestPushResumesFailedTopicsWithoutSendingHistory(t *testing.T) {
	ctx := context.Background()
	s, _ := newStore(t)
	now := s.Now()
	s.Now = func() time.Time { return now }
	add := func() {
		t.Helper()
		if _, err := s.Add(ctx, Alert{Kind: "eruption"}); err != nil {
			t.Fatal(err)
		}
	}
	add()

	topics := []string{"region-magelang-sleman", "region-other"}
	var sent []string
	fail := true
	send := func(_ context.Context, topic string, ttl time.Duration) (time.Duration, error) {
		if ttl <= 0 || ttl > TTL {
			t.Fatalf("unexpected wake lifetime: %v", ttl)
		}
		sent = append(sent, topic)
		if fail && topic == topics[1] {
			return 2 * time.Minute, errors.New("temporary failure")
		}
		return 0, nil
	}
	restart := func() *Push {
		t.Helper()
		push, err := s.NewPush(ctx, "tel-iseng", topics, send)
		if err != nil {
			t.Fatal(err)
		}
		return push
	}
	push := restart()
	if err := push.flush(ctx); err != nil || len(sent) != 0 {
		t.Fatalf("pushed existing alerts: %v, %v", sent, err)
	}
	add()
	add()
	if err := push.flush(ctx); err == nil || !reflect.DeepEqual(sent, topics) {
		t.Fatalf("expected one wake per topic and one retry: %v, %v", sent, err)
	}
	now = now.Add(time.Minute)
	if err := push.flush(ctx); err != nil || len(sent) != len(topics) {
		t.Fatalf("retried before Retry-After: %v, %v", sent, err)
	}

	fail = false
	now = now.Add(time.Minute)
	push = restart()
	if err := push.flush(ctx); err != nil {
		t.Fatal(err)
	}
	if want := []string{topics[0], topics[1], topics[1]}; !reflect.DeepEqual(sent, want) {
		t.Fatalf("after restart got %v, want %v", sent, want)
	}
}

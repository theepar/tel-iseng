package ratelimit

import (
	"sync"
	"time"
)

type window struct {
	start time.Time
	count int
}

type Limiter struct {
	mu     sync.Mutex
	limit  int
	period time.Duration
	hits   map[string]*window
	calls  int
	Now    func() time.Time
}

func New(limit int, period time.Duration) *Limiter {
	return &Limiter{limit: limit, period: period, hits: map[string]*window{}, Now: time.Now}
}

func (l *Limiter) Allow(key string) (ok bool, retryAfter time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()

	now := l.Now()
	l.calls++
	if l.calls%1024 == 0 {
		for k, w := range l.hits {
			if now.Sub(w.start) >= l.period {
				delete(l.hits, k)
			}
		}
	}

	w := l.hits[key]
	if w == nil || now.Sub(w.start) >= l.period {
		l.hits[key] = &window{start: now, count: 1}
		return true, 0
	}
	if w.count >= l.limit {
		return false, w.start.Add(l.period).Sub(now)
	}
	w.count++
	return true, 0
}

func (l *Limiter) Blocked(key string) (blocked bool, retryAfter time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.Now()
	w := l.hits[key]
	if w == nil || now.Sub(w.start) >= l.period || w.count < l.limit {
		return false, 0
	}
	return true, w.start.Add(l.period).Sub(now)
}

func (l *Limiter) Hit(key string) {
	l.Allow(key)
}

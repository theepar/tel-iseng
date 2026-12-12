package forum

import (
	"context"
	"database/sql"
	"errors"
	"sync"
)

const (
	MaxSubscribers   = 3000
	subscriberBuffer = 64
)

var ErrTooManySubscribers = errors.New("too_many_subscribers")

type Event struct {
	Message *Message
	Rename  *Rename
}

type Rename struct {
	Name string
	IDs  []int64
}

type subscription struct {
	ch chan Event
}

type hub struct {
	mu    sync.Mutex
	subs  map[string]map[*subscription]struct{}
	total int
}

func (h *hub) subscribe(forumID string) (*subscription, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.total >= MaxSubscribers {
		return nil, ErrTooManySubscribers
	}
	if h.subs == nil {
		h.subs = map[string]map[*subscription]struct{}{}
	}
	if h.subs[forumID] == nil {
		h.subs[forumID] = map[*subscription]struct{}{}
	}
	sub := &subscription{ch: make(chan Event, subscriberBuffer)}
	h.subs[forumID][sub] = struct{}{}
	h.total++
	return sub, nil
}

func (h *hub) drop(forumID string, sub *subscription) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if _, ok := h.subs[forumID][sub]; !ok {
		return
	}
	delete(h.subs[forumID], sub)
	if len(h.subs[forumID]) == 0 {
		delete(h.subs, forumID)
	}
	h.total--
	close(sub.ch)
}

func (h *hub) publish(forumID string, ev Event) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for sub := range h.subs[forumID] {
		select {
		case sub.ch <- ev:
		default:
			delete(h.subs[forumID], sub)
			h.total--
			close(sub.ch)
		}
	}
	if len(h.subs[forumID]) == 0 {
		delete(h.subs, forumID)
	}
}

type Subscription struct {
	C      <-chan Event
	cancel func()
}

func (s *Subscription) Cancel() { s.cancel() }

func (s *Store) Subscribe(forumID string) (*Subscription, error) {
	sub, err := s.hub.subscribe(forumID)
	if err != nil {
		return nil, err
	}
	return &Subscription{C: sub.ch, cancel: func() { s.hub.drop(forumID, sub) }}, nil
}

func (s *Store) Subscribers() int {
	s.hub.mu.Lock()
	defer s.hub.mu.Unlock()
	return s.hub.total
}

func (s *Store) IsOpen(ctx context.Context, forumID string) (bool, error) {
	if err := s.syncRegion(ctx, regionOf(forumID)); err != nil {
		return false, err
	}
	var status string
	err := s.db.QueryRowContext(ctx, `SELECT status FROM forums WHERE id = ?`, forumID).Scan(&status)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	return status == "open", err
}

func (s *Store) Refresh(slug string) {
	s.mu.Lock()
	delete(s.synced, slug)
	s.mu.Unlock()
}

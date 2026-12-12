package controllers

import (
	"encoding/json"
	"errors"
	"net/http"
	"sync"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/wsock"
)

const (
	DefaultPingEvery    = 25 * time.Second
	DefaultSocketsPerIP = 2000
	backlogPages        = 3
)

type SocketGuard struct {
	Max   int
	mu    sync.Mutex
	perIP map[string]int
}

func (g *SocketGuard) acquire(ip string) bool {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.perIP == nil {
		g.perIP = map[string]int{}
	}
	limit := g.Max
	if limit <= 0 {
		limit = DefaultSocketsPerIP
	}
	if g.perIP[ip] >= limit {
		return false
	}
	g.perIP[ip]++
	return true
}

func (g *SocketGuard) release(ip string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.perIP[ip] <= 1 {
		delete(g.perIP, ip)
		return
	}
	g.perIP[ip]--
}

type socketEvent struct {
	Type    string         `json:"type"`
	Message *forum.Message `json:"message,omitempty"`
	More    bool           `json:"more,omitempty"`
	Name    string         `json:"name,omitempty"`
	IDs     []int64        `json:"ids,omitempty"`
}

func (c Forums) Socket(w http.ResponseWriter, r *http.Request) {
	if !wsock.IsUpgrade(r) {
		w.Header().Set("Upgrade", "websocket")
		httpx.Error(w, http.StatusUpgradeRequired, "upgrade_required", "")
		return
	}
	after, ok := parseCursor(r.URL.Query().Get("after"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "bad_cursor", "")
		return
	}
	ip := httpx.ClientIP(r, c.TrustProxy)
	if !allowLimits(w, r, c.TrustProxy, nil, c.ConnectLimit, "") {
		return
	}
	if c.Sockets == nil || !c.Sockets.acquire(ip) {
		w.Header().Set("Retry-After", "30")
		httpx.Error(w, http.StatusTooManyRequests, "too_many_connections", "")
		return
	}
	defer c.Sockets.release(ip)

	id := r.PathValue("id")
	sub, err := c.Store.Subscribe(id)
	if errors.Is(err, forum.ErrTooManySubscribers) {
		w.Header().Set("Retry-After", "30")
		httpx.Error(w, http.StatusServiceUnavailable, "realtime_busy", "")
		return
	}
	if err != nil {
		c.fail(w, err)
		return
	}
	defer sub.Cancel()

	last := after
	var backlog []forum.Message
	more := false
	for range backlogPages {
		page, err := c.Store.Messages(r.Context(), id, last, forum.MaxPage)
		if err != nil {
			c.fail(w, err)
			return
		}
		backlog = append(backlog, page.Items...)
		if len(page.Items) > 0 {
			last = page.Items[len(page.Items)-1].ID
		}
		more = page.More
		if !page.More {
			break
		}
	}

	conn, err := wsock.Upgrade(w, r)
	if err != nil {
		if !errors.Is(err, wsock.ErrNotUpgrade) {
			c.Log.Warn("forum socket upgrade", "err", err)
		}
		return
	}
	defer conn.Close(wsock.CloseGoing)

	sent := after
	send := func(ev socketEvent) error {
		raw, err := json.Marshal(ev)
		if err != nil {
			return err
		}
		return conn.WriteText(raw)
	}
	deliver := func(m forum.Message) error {
		if m.ID <= sent {
			return nil
		}
		sent = m.ID
		return send(socketEvent{Type: "message", Message: &m})
	}
	for _, m := range backlog {
		if err := deliver(m); err != nil {
			return
		}
	}
	if err := send(socketEvent{Type: "ready", More: more}); err != nil {
		return
	}

	done := make(chan struct{})
	go func() {
		conn.Drain()
		close(done)
	}()

	every := c.PingEvery
	if every <= 0 {
		every = DefaultPingEvery
	}
	ticker := time.NewTicker(every)
	defer ticker.Stop()
	for {
		select {
		case ev, ok := <-sub.C:
			if !ok {
				conn.Close(wsock.CloseTryLater)
				return
			}
			var err error
			switch {
			case ev.Message != nil:
				err = deliver(*ev.Message)
			case ev.Rename != nil:
				err = send(socketEvent{Type: "renamed", Name: ev.Rename.Name, IDs: ev.Rename.IDs})
			}
			if err != nil {
				return
			}
		case <-ticker.C:
			if err := conn.Ping(); err != nil {
				return
			}
			open, err := c.Store.IsOpen(r.Context(), id)
			if err == nil && !open {
				send(socketEvent{Type: "closed"})
				conn.Close(wsock.CloseNormal)
				return
			}
		case <-done:
			return
		}
	}
}

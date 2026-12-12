package alerts

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log/slog"
	"time"
)

const pushRetryInterval = time.Minute

type pushTopic struct {
	name      string
	seq       int64
	nextRetry time.Time
}

type pushFunc func(context.Context, string, time.Duration) (time.Duration, error)

type Push struct {
	store   *Store
	project string
	topics  []pushTopic
	send    pushFunc
}

func (s *Store) NewPush(ctx context.Context, project string, topics []string, send pushFunc) (*Push, error) {
	push := &Push{store: s, project: project, send: send}
	for _, topic := range topics {
		if _, err := s.db.ExecContext(ctx, `
			INSERT INTO alert_push_cursors (project, topic, seq)
			VALUES (?, ?, (SELECT COALESCE(MAX(id), 0) FROM alerts))
			ON CONFLICT (project, topic) DO NOTHING`, project, topic); err != nil {
			return nil, fmt.Errorf("initialize push cursor: %w", err)
		}
		entry := pushTopic{name: topic}
		if err := s.db.QueryRowContext(ctx, `
			SELECT seq FROM alert_push_cursors WHERE project = ? AND topic = ?`,
			project, topic).Scan(&entry.seq); err != nil {
			return nil, fmt.Errorf("load push cursor: %w", err)
		}
		push.topics = append(push.topics, entry)
	}
	return push, nil
}

func (p *Push) Run(ctx context.Context, log *slog.Logger) {
	ticker := time.NewTicker(pushRetryInterval)
	defer ticker.Stop()
	for ctx.Err() == nil {
		if err := p.flush(ctx); err != nil && ctx.Err() == nil {
			log.Warn("alert push", "err", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-p.store.changed:
		case <-ticker.C:
		}
	}
}

func (p *Push) flush(ctx context.Context) error {
	now := p.store.Now()
	var seq, expires int64
	err := p.store.db.QueryRowContext(ctx, `
		SELECT id, expires_at FROM alerts
		WHERE expires_at > ? ORDER BY id DESC LIMIT 1`, now.Unix()).Scan(&seq, &expires)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	var sendErrors error
	for i := range p.topics {
		topic := &p.topics[i]
		if seq <= topic.seq || now.Before(topic.nextRetry) {
			continue
		}
		ttl := time.Unix(expires, 0).Sub(p.store.Now())
		if ttl <= 0 {
			break
		}
		retry, err := p.send(ctx, topic.name, ttl)
		if err == nil {
			_, err = p.store.db.ExecContext(ctx, `
				UPDATE alert_push_cursors SET seq = ? WHERE project = ? AND topic = ?`,
				seq, p.project, topic.name)
		}
		if err != nil {
			topic.nextRetry = p.store.Now().Add(max(retry, pushRetryInterval))
			sendErrors = errors.Join(sendErrors, fmt.Errorf("%s: %w", topic.name, err))
			continue
		}
		topic.seq = seq
		topic.nextRetry = time.Time{}
	}
	return sendErrors
}

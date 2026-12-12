package forum

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"errors"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/theepar/tel-iseng/backend/internal/textsafe"
)

const (
	MaxText        = 500
	MaxDisplayName = 24

	quoteRunes = 120

	DefaultPage = 50
	MaxPage     = 100

	SameTextWindow = 10 * time.Second
)

var (
	ErrBadMessage    = errors.New("bad_message")
	ErrDuplicateText = errors.New("duplicate_text")
)

type Message struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Tag       string `json:"tag"`
	Text      string `json:"text"`
	CreatedAt int64  `json:"created_at"`
	ReplyTo   *Quote `json:"reply_to,omitempty"`
}

type Quote struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
	Tag  string `json:"tag"`
	Text string `json:"text"`
}

type querier interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

func newQuote(id int64, device, name, text string) *Quote {
	if r := []rune(text); len(r) > quoteRunes {
		text = string(r[:quoteRunes]) + "…"
	}
	return &Quote{ID: id, Name: name, Tag: Tag(device), Text: text}
}

func quoteOf(ctx context.Context, q querier, forumID string, id, cutoff int64) (*Quote, error) {
	if id <= 0 {
		return nil, nil
	}
	var device, name, text string
	err := q.QueryRowContext(ctx, `SELECT device_id, name, text FROM forum_messages
		WHERE id = ? AND forum_id = ? AND created_at > ?`, id, forumID, cutoff).Scan(&device, &name, &text)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return newQuote(id, device, name, text), nil
}

type Page struct {
	Items []Message `json:"items"`
	More  bool      `json:"more"`
}

type NewMessage struct {
	ClientID    string
	DisplayName string
	Text        string
	ReplyTo     int64
}

func Tag(deviceID string) string {
	r := []rune(strings.ToUpper(deviceID))
	if len(r) > 4 {
		r = r[:4]
	}
	return string(r)
}

func validID(id string) bool {
	if len(id) < 8 || len(id) > 64 {
		return false
	}
	for _, r := range id {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_') {
			return false
		}
	}
	return true
}

func cleanName(s string) (string, error) {
	out, err := textsafe.Line(s, 0, MaxDisplayName, textsafe.NeedVisible)
	if err != nil {
		return "", ErrBadMessage
	}
	return out, nil
}

func (s *Store) Post(ctx context.Context, deviceID, forumID string, in NewMessage) (*Message, error) {
	if !validID(in.ClientID) {
		return nil, ErrBadMessage
	}
	text := strings.TrimSpace(in.Text)
	for _, r := range text {
		if textsafe.UnsafeRune(r, false) {
			return nil, ErrBadMessage
		}
	}
	text = strings.Join(strings.Fields(text), " ")
	if n := utf8.RuneCountInString(text); n < 1 || n > MaxText || !textsafe.Visible(text) {
		return nil, ErrBadMessage
	}
	name, err := cleanName(in.DisplayName)
	if err != nil {
		return nil, err
	}
	chosen := name != ""
	if !chosen {
		name = defaultDisplayName(deviceID)
	}
	if err := s.syncRegion(ctx, regionOf(forumID)); err != nil {
		return nil, err
	}
	nowT := s.Now()
	now := nowT.Unix()
	if err := s.sweep(ctx, now, false); err != nil {
		return nil, err
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	var status string
	err = tx.QueryRowContext(ctx, `SELECT status FROM forums WHERE id = ?`, forumID).Scan(&status)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}

	cutoff := now - int64(MessageRetention/time.Second)
	var own Message
	var ownReply sql.NullInt64
	err = tx.QueryRowContext(ctx, `SELECT id, name, text, created_at, reply_to FROM forum_messages
		WHERE forum_id = ? AND device_id = ? AND client_id = ?`, forumID, deviceID, in.ClientID).
		Scan(&own.ID, &own.Name, &own.Text, &own.CreatedAt, &ownReply)
	if err == nil {
		own.Tag = Tag(deviceID)
		if own.ReplyTo, err = quoteOf(ctx, tx, forumID, ownReply.Int64, cutoff); err != nil {
			return nil, err
		}
		return &own, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}

	if status != "open" {
		return nil, ErrClosed
	}
	if s.recent.seen(deviceID, text, nowT) {
		return nil, ErrDuplicateText
	}

	quote, err := quoteOf(ctx, tx, forumID, in.ReplyTo, cutoff)
	if err != nil {
		return nil, err
	}
	var replyTo sql.NullInt64
	if quote != nil {
		replyTo = sql.NullInt64{Int64: quote.ID, Valid: true}
	}
	res, err := tx.ExecContext(ctx, `INSERT INTO forum_messages (forum_id, device_id, client_id, name, text, created_at, reply_to)
		VALUES (?, ?, ?, ?, ?, ?, ?)`, forumID, deviceID, in.ClientID, name, text, now, replyTo)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	trimmed, err := trimForum(ctx, tx, forumID, s.MaxMessagesPerForum)
	if err != nil {
		return nil, err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE forums SET message_count = message_count + 1 - ? WHERE id = ?`,
		trimmed, forumID); err != nil {
		return nil, err
	}
	var renamed map[string][]int64
	if chosen {
		if renamed, err = rename(ctx, tx, deviceID, name); err != nil {
			return nil, err
		}
		if quote != nil && quote.Tag == Tag(deviceID) {
			if quote, err = quoteOf(ctx, tx, forumID, quote.ID, cutoff); err != nil {
				return nil, err
			}
		}
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	s.recent.remember(deviceID, text, nowT)
	msg := Message{ID: id, Name: name, Tag: Tag(deviceID), Text: text, CreatedAt: now, ReplyTo: quote}
	published := msg
	s.hub.publish(forumID, Event{Message: &published})
	s.announceRename(name, renamed)
	return &msg, nil
}

func (s *Store) Rename(ctx context.Context, deviceID, displayName string) error {
	name, err := cleanName(displayName)
	if err != nil || name == "" {
		return ErrBadMessage
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	renamed, err := rename(ctx, tx, deviceID, name)
	if err != nil {
		return err
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	s.announceRename(name, renamed)
	return nil
}

func rename(ctx context.Context, tx *sql.Tx, deviceID, name string) (map[string][]int64, error) {
	rows, err := tx.QueryContext(ctx, `UPDATE forum_messages SET name = ? WHERE device_id = ? AND name <> ?
		RETURNING forum_id, id`, name, deviceID, name)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	renamed := map[string][]int64{}
	for rows.Next() {
		var forumID string
		var id int64
		if err := rows.Scan(&forumID, &id); err != nil {
			return nil, err
		}
		renamed[forumID] = append(renamed[forumID], id)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if err := rows.Close(); err != nil {
		return nil, err
	}
	_, err = tx.ExecContext(ctx, `UPDATE forum_presence SET name = ? WHERE device_id = ?`, name, deviceID)
	return renamed, err
}

func (s *Store) announceRename(name string, renamed map[string][]int64) {
	for forumID, ids := range renamed {
		slices.Sort(ids)
		s.hub.publish(forumID, Event{Rename: &Rename{Name: name, IDs: ids}})
	}
}

func trimForum(ctx context.Context, tx *sql.Tx, forumID string, max int) (int64, error) {
	if max <= 0 {
		return 0, nil
	}
	res, err := tx.ExecContext(ctx, `DELETE FROM forum_messages WHERE forum_id = ? AND id <=
		(SELECT id FROM forum_messages WHERE forum_id = ? ORDER BY id DESC LIMIT 1 OFFSET ?)`, forumID, forumID, max)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

func (s *Store) Messages(ctx context.Context, forumID string, after int64, limit int) (*Page, error) {
	limit = min(max(limit, 1), MaxPage)
	if err := s.syncRegion(ctx, regionOf(forumID)); err != nil {
		return nil, err
	}
	now := s.Now().Unix()

	var one int
	err := s.db.QueryRowContext(ctx, `SELECT 1 FROM forums WHERE id = ?
		AND NOT (status = 'closed' AND closed_at <= ?)`, forumID, now-int64(ClosedRetain/time.Second)).Scan(&one)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}

	cutoff := now - int64(MessageRetention/time.Second)
	rows, err := s.db.QueryContext(ctx, `SELECT m.id, m.device_id, m.name, m.text, m.created_at,
		q.id, q.device_id, q.name, q.text FROM forum_messages m
		LEFT JOIN forum_messages q ON q.id = m.reply_to AND q.forum_id = m.forum_id AND q.created_at > ?
		WHERE m.forum_id = ? AND m.id > ? AND m.created_at > ? ORDER BY m.id LIMIT ?`,
		cutoff, forumID, max(after, 0), cutoff, limit+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	page := &Page{Items: []Message{}}
	for rows.Next() {
		var m Message
		var device string
		var quoteID sql.NullInt64
		var quoteDevice, quoteName, quoteText sql.NullString
		if err := rows.Scan(&m.ID, &device, &m.Name, &m.Text, &m.CreatedAt,
			&quoteID, &quoteDevice, &quoteName, &quoteText); err != nil {
			return nil, err
		}
		if len(page.Items) == limit {
			page.More = true
			break
		}
		m.Tag = Tag(device)
		if quoteID.Valid {
			m.ReplyTo = newQuote(quoteID.Int64, quoteDevice.String, quoteName.String, quoteText.String)
		}
		page.Items = append(page.Items, m)
	}
	return page, rows.Err()
}

type recentTexts struct {
	mu    sync.Mutex
	sent  map[[32]byte]time.Time
	calls int
}

func textKey(deviceID, text string) [32]byte {
	return sha256.Sum256([]byte(deviceID + "\x00" + strings.ToLower(text)))
}

func (r *recentTexts) seen(deviceID, text string, now time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	at, ok := r.sent[textKey(deviceID, text)]
	return ok && now.Sub(at) >= 0 && now.Sub(at) < SameTextWindow
}

func (r *recentTexts) remember(deviceID, text string, now time.Time) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.sent == nil {
		r.sent = map[[32]byte]time.Time{}
	}
	r.calls++
	if r.calls%256 == 0 {
		for k, at := range r.sent {
			if d := now.Sub(at); d >= SameTextWindow || d < 0 {
				delete(r.sent, k)
			}
		}
	}
	r.sent[textKey(deviceID, text)] = now
}

func defaultDisplayName(deviceID string) string {
	if len(deviceID) < 4 {
		return "Warga"
	}
	return "Warga-" + strings.ToUpper(deviceID[:4])
}

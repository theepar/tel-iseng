package forum

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"errors"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/textsafe"
)

const (
	MaxText        = 500
	MaxDisplayName = groups.MaxDisplayName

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
}

type Page struct {
	Items []Message `json:"items"`
	More  bool      `json:"more"`
}

type NewMessage struct {
	ClientID    string
	DisplayName string
	Text        string
}

type body struct {
	Name string `json:"n"`
	Text string `json:"t"`
}

func Tag(deviceID string) string {
	r := []rune(strings.ToUpper(deviceID))
	if len(r) > 4 {
		r = r[:4]
	}
	return string(r)
}

func aad(forumID, deviceID, clientID string) []byte {
	return []byte(strings.Join([]string{"tel-iseng-v1", "forum-msg", forumID, deviceID, clientID}, "\n"))
}

func (s *Store) Post(ctx context.Context, deviceID, forumID string, in NewMessage) (*Message, error) {
	if !validID(in.ClientID) {
		return nil, ErrBadMessage
	}
	text := strings.TrimSpace(in.Text)
	for _, r := range text {
		if unsafeRune(r, false) {
			return nil, ErrBadMessage
		}
	}
	text = strings.Join(strings.Fields(text), " ")
	if n := utf8.RuneCountInString(text); n < 1 || n > MaxText || !textsafe.Visible(text) {
		return nil, ErrBadMessage
	}
	name, err := cleanLine(in.DisplayName, 0, MaxDisplayName, textsafe.NeedVisible)
	if err != nil {
		return nil, ErrBadMessage
	}
	if name == "" {
		name = groups.DefaultDisplayName(deviceID)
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

	var status, creator string
	var activity int64
	err = tx.QueryRowContext(ctx, `SELECT status, last_activity_at, device_id FROM forums WHERE id = ?`, forumID).
		Scan(&status, &activity, &creator)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}

	if m, err := s.readOwn(ctx, tx, forumID, deviceID, in.ClientID); err == nil {
		return m, nil
	} else if !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}

	if status != "open" || activity <= now-int64(IdleClose/time.Second) {
		return nil, ErrClosed
	}
	if s.recent.seen(deviceID, text, nowT) {
		return nil, ErrDuplicateText
	}

	sealed := s.seal.Seal(mustJSON(body{Name: name, Text: text}), aad(forumID, deviceID, in.ClientID))
	res, err := tx.ExecContext(ctx, `INSERT INTO forum_messages (forum_id, device_id, client_id, body, created_at)
		VALUES (?, ?, ?, ?, ?)`, forumID, deviceID, in.ClientID, sealed, now)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	refresh, err := countsAsActivity(ctx, tx, deviceID, creator, now)
	if err != nil {
		return nil, err
	}
	trimmed, err := trimForum(ctx, tx, forumID, s.MaxMessagesPerForum)
	if err != nil {
		return nil, err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE forums SET message_count = message_count + 1 - ?,
		last_activity_at = CASE WHEN ? THEN ? ELSE last_activity_at END WHERE id = ?`,
		trimmed, refresh, now, forumID); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	s.recent.remember(deviceID, text, nowT)
	return &Message{ID: id, Name: name, Tag: Tag(deviceID), Text: text, CreatedAt: now}, nil
}

func countsAsActivity(ctx context.Context, tx *sql.Tx, deviceID, creator string, now int64) (bool, error) {
	if deviceID == creator {
		return false, nil
	}
	var created int64
	err := tx.QueryRowContext(ctx, `SELECT created_at FROM devices WHERE device_id = ?`, deviceID).Scan(&created)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return now-created >= int64(MinActivityDeviceAge/time.Second), nil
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

func (s *Store) readOwn(ctx context.Context, tx *sql.Tx, forumID, deviceID, clientID string) (*Message, error) {
	var m Message
	var sealed []byte
	err := tx.QueryRowContext(ctx, `SELECT id, body, created_at FROM forum_messages
		WHERE forum_id = ? AND device_id = ? AND client_id = ?`, forumID, deviceID, clientID).Scan(&m.ID, &sealed, &m.CreatedAt)
	if err != nil {
		return nil, err
	}
	if !s.open(&m, sealed, forumID, deviceID, clientID) {
		return nil, errors.New("forum: stored message cannot be opened")
	}
	return &m, nil
}

func (s *Store) open(m *Message, sealed []byte, forumID, deviceID, clientID string) bool {
	plain, err := s.seal.Open(sealed, aad(forumID, deviceID, clientID))
	if err != nil {
		return false
	}
	var b body
	if json.Unmarshal(plain, &b) != nil {
		return false
	}
	m.Name, m.Text, m.Tag = b.Name, b.Text, Tag(deviceID)
	return true
}

func (s *Store) Messages(ctx context.Context, forumID string, after int64, limit int) (*Page, error) {
	limit = min(max(limit, 1), MaxPage)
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

	rows, err := s.db.QueryContext(ctx, `SELECT id, device_id, client_id, body, created_at FROM forum_messages
		WHERE forum_id = ? AND id > ? AND created_at > ? ORDER BY id LIMIT ?`,
		forumID, max(after, 0), now-int64(MessageRetention/time.Second), limit+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	page := &Page{Items: []Message{}}
	n := 0
	for rows.Next() {
		var m Message
		var device, client string
		var sealed []byte
		if err := rows.Scan(&m.ID, &device, &client, &sealed, &m.CreatedAt); err != nil {
			return nil, err
		}
		n++
		if n > limit {
			page.More = true
			break
		}
		if s.open(&m, sealed, forumID, device, client) {
			page.Items = append(page.Items, m)
		}
	}
	return page, rows.Err()
}

func mustJSON(v any) []byte {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return b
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

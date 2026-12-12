package routes

import (
	"bufio"
	"crypto/rand"
	"crypto/sha1"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/forum"
)

type wsClient struct {
	t  *testing.T
	c  net.Conn
	br *bufio.Reader
}

type wsEvent struct {
	Type    string            `json:"type"`
	Message *forumMessageJSON `json:"message"`
	More    bool              `json:"more"`
	Name    string            `json:"name"`
	IDs     []int64           `json:"ids"`
}

func dialSocket(t *testing.T, ts *testServer, path string) (*wsClient, int) {
	t.Helper()
	u, _ := url.Parse(ts.URL)
	conn, err := net.Dial("tcp", u.Host)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	raw := make([]byte, 16)
	rand.Read(raw)
	key := base64.StdEncoding.EncodeToString(raw)
	fmt.Fprintf(conn, "GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nAccept-Encoding: gzip\r\n\r\n",
		path, u.Host, key)
	br := bufio.NewReader(conn)
	resp, err := http.ReadResponse(br, nil)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusSwitchingProtocols {
		resp.Body.Close()
		return nil, resp.StatusCode
	}
	sum := sha1.Sum([]byte(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))
	if resp.Header.Get("Sec-WebSocket-Accept") != base64.StdEncoding.EncodeToString(sum[:]) {
		t.Fatalf("bad accept key: %q", resp.Header.Get("Sec-WebSocket-Accept"))
	}
	return &wsClient{t: t, c: conn, br: br}, resp.StatusCode
}

func (w *wsClient) frame(timeout time.Duration) (byte, []byte, error) {
	w.c.SetReadDeadline(time.Now().Add(timeout))
	var hdr [2]byte
	if _, err := io.ReadFull(w.br, hdr[:]); err != nil {
		return 0, nil, err
	}
	n := int(hdr[1] & 0x7F)
	switch n {
	case 126:
		var ext [2]byte
		io.ReadFull(w.br, ext[:])
		n = int(binary.BigEndian.Uint16(ext[:]))
	case 127:
		var ext [8]byte
		io.ReadFull(w.br, ext[:])
		n = int(binary.BigEndian.Uint64(ext[:]))
	}
	payload := make([]byte, n)
	if _, err := io.ReadFull(w.br, payload); err != nil {
		return 0, nil, err
	}
	return hdr[0] & 0x0F, payload, nil
}

func (w *wsClient) event(timeout time.Duration) wsEvent {
	w.t.Helper()
	deadline := time.Now().Add(timeout)
	for {
		op, payload, err := w.frame(time.Until(deadline))
		if err != nil {
			w.t.Fatalf("read frame: %v", err)
		}
		switch op {
		case 0x1:
			var ev wsEvent
			if err := json.Unmarshal(payload, &ev); err != nil {
				w.t.Fatalf("event %q: %v", payload, err)
			}
			return ev
		case 0x8:
			w.t.Fatalf("closed by the server: %v", payload)
		}
	}
}

func (w *wsClient) send(op byte, payload []byte) {
	hdr := []byte{0x80 | op, 0x80 | byte(len(payload))}
	mask := []byte{1, 2, 3, 4}
	out := append(hdr, mask...)
	for i, b := range payload {
		out = append(out, b^mask[i%4])
	}
	w.c.Write(out)
}

func TestForumSocketPushesBacklogAndLiveMessages(t *testing.T) {
	ts, _ := forumServer(t)
	a, _ := ts.newDevice()
	b, _ := ts.newDevice()

	_, first := ts.postForumMessage(a, officialPosko, "client-0001", "pesan lama")

	ws, code := dialSocket(t, ts, "/api/forums/"+officialPosko+"/ws")
	if ws == nil {
		t.Fatalf("handshake: HTTP %d", code)
	}
	if ev := ws.event(2 * time.Second); ev.Type != "message" || ev.Message.ID != first.ID || ev.Message.Text != "pesan lama" {
		t.Fatalf("backlog: %+v", ev)
	}
	if ev := ws.event(2 * time.Second); ev.Type != "ready" || ev.More {
		t.Fatalf("ready: %+v", ev)
	}

	if code, _ := ts.postForumMessage(b, officialPosko, "client-0002", "Logistik tiba"); code != http.StatusCreated {
		t.Fatalf("post: %d", code)
	}
	ev := ws.event(2 * time.Second)
	if ev.Type != "message" || ev.Message.Text != "Logistik tiba" || ev.Message.Tag == "" || ev.Message.ID <= first.ID {
		t.Fatalf("live message: %+v %+v", ev, ev.Message)
	}

	ts.postForumMessage(b, officialPosko, "client-0002", "Logistik tiba")
	ts.postForumMessage(a, officialPosko, "client-0003", "Terima kasih")
	if ev := ws.event(2 * time.Second); ev.Message == nil || ev.Message.Text != "Terima kasih" {
		t.Fatalf("an idempotent retry is not pushed twice: %+v", ev)
	}

	ws.send(0x9, []byte("hi"))
	op, payload, err := ws.frame(2 * time.Second)
	if err != nil || op != 0xA || string(payload) != "hi" {
		t.Fatalf("pong: %d %q %v", op, payload, err)
	}
	ws.send(0x8, []byte{0x03, 0xE8})
	if op, _, err := ws.frame(2 * time.Second); err != nil || op != 0x8 {
		t.Fatalf("close reply: %d %v", op, err)
	}
}

func TestForumSocketAnnouncesANewName(t *testing.T) {
	ts, _ := forumServer(t)
	a, _ := ts.newDevice()
	_, first := ts.postForumMessage(a, officialPosko, "client-0001", "satu")

	ws, code := dialSocket(t, ts, "/api/forums/"+officialPosko+"/ws?after="+itoa(first.ID))
	if ws == nil {
		t.Fatalf("handshake: HTTP %d", code)
	}
	if ev := ws.event(2 * time.Second); ev.Type != "ready" {
		t.Fatalf("ready: %+v", ev)
	}
	if code := ts.call("PUT", "/api/forums/name", map[string]any{"display_name": "Raisa"}, a, nil); code != http.StatusNoContent {
		t.Fatalf("rename: %d", code)
	}
	if ev := ws.event(2 * time.Second); ev.Type != "renamed" || ev.Name != "Raisa" || len(ev.IDs) != 1 || ev.IDs[0] != first.ID {
		t.Fatalf("renamed: %+v", ev)
	}
	if code, e := ts.errorCode("PUT", "/api/forums/name", map[string]any{"display_name": " "}, a); code != http.StatusBadRequest || e != "bad_message" {
		t.Fatalf("empty name: %d %s", code, e)
	}
}

func TestForumSocketResumesAfterCursor(t *testing.T) {
	ts, _ := forumServer(t)
	a, _ := ts.newDevice()
	_, first := ts.postForumMessage(a, officialPosko, "client-0001", "satu")
	ts.postForumMessage(a, officialPosko, "client-0002", "dua beda")

	ws, code := dialSocket(t, ts, "/api/forums/"+officialPosko+"/ws?after="+itoa(first.ID))
	if ws == nil {
		t.Fatalf("handshake: HTTP %d", code)
	}
	if ev := ws.event(2 * time.Second); ev.Type != "message" || ev.Message.Text != "dua beda" {
		t.Fatalf("only newer messages: %+v", ev)
	}
}

func TestForumSocketRejectsBadRequests(t *testing.T) {
	ts, _ := forumServer(t)
	if code := ts.call("GET", "/api/forums/"+officialPosko+"/ws", nil, nil, nil); code != http.StatusUpgradeRequired {
		t.Fatalf("plain GET: %d", code)
	}
	if _, code := dialSocket(t, ts, "/api/forums/"+forumRegion+":nope/ws"); code != http.StatusNotFound {
		t.Fatalf("unknown forum: %d", code)
	}
	if _, code := dialSocket(t, ts, "/api/forums/"+officialPosko+"/ws?after=x"); code != http.StatusBadRequest {
		t.Fatalf("bad cursor: %d", code)
	}
}

func TestForumSocketsArePerIPCapped(t *testing.T) {
	ts, _ := forumServer(t, func(d *Deps) { d.SocketsPerIP = 8 })
	for i := 0; i < 8; i++ {
		if ws, code := dialSocket(t, ts, "/api/forums/"+officialPosko+"/ws"); ws == nil {
			t.Fatalf("connection %d: %d", i, code)
		}
	}
	if _, code := dialSocket(t, ts, "/api/forums/"+officialPosko+"/ws"); code != http.StatusTooManyRequests {
		t.Fatalf("ninth connection: %d", code)
	}
}

func TestForumSocketTellsWhenThePoskoCloses(t *testing.T) {
	clock := &forumClock{}
	clock.unix.Store(time.Now().Unix())
	ts := newTestServer(t, false, func(d *Deps) {
		d.Forum = forum.NewStore(d.DB, d.Regions, PoskoSource(community.NewStore(d.DB, d.Regions)))
		d.Forum.Now = clock.now
		d.SocketPing = 40 * time.Millisecond
	})
	owner, _ := ts.newDevice()
	lat, lng := safeLat, safeLng
	var site community.Shelter
	if code := ts.call("POST", "/api/regions/"+forumRegion+"/poskos", newProposal("eaa5ff7d-27b2-4cdf-9058-e4a519be6826", lat, lng), owner, &site); code != http.StatusOK {
		t.Fatalf("create: %d", code)
	}
	clock.advance(forum.SyncEvery + time.Second)
	id := forumRegion + ":" + site.ID
	ws, code := dialSocket(t, ts, "/api/forums/"+id+"/ws")
	if ws == nil {
		t.Fatalf("handshake: HTTP %d", code)
	}
	if ev := ws.event(2 * time.Second); ev.Type != "ready" {
		t.Fatalf("ready: %+v", ev)
	}
	if code := ts.call("POST", "/api/poskos/"+site.ID+"/archive", nil, owner, nil); code != http.StatusOK {
		t.Fatalf("archive: %d", code)
	}
	clock.advance(forum.SyncEvery + time.Second)
	if ev := ws.event(3 * time.Second); ev.Type != "closed" {
		t.Fatalf("closed: %+v", ev)
	}
}

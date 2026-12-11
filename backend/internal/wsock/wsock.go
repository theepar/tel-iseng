package wsock

import (
	"bufio"
	"crypto/sha1"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

const (
	guid         = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
	WriteTimeout = 10 * time.Second
	maxDiscard   = 1 << 16

	opText  = 0x1
	opClose = 0x8
	opPing  = 0x9
	opPong  = 0xA

	CloseNormal   = 1000
	CloseGoing    = 1001
	CloseTooBig   = 1009
	CloseInternal = 1011
	CloseTryLater = 1013
)

var (
	ErrNotUpgrade = errors.New("not a websocket upgrade request")
	ErrClosed     = errors.New("websocket closed")
)

type Conn struct {
	c      net.Conn
	br     *bufio.Reader
	mu     sync.Mutex
	closed bool
}

func IsUpgrade(r *http.Request) bool {
	return r.Method == http.MethodGet &&
		headerHasToken(r.Header, "Connection", "upgrade") &&
		headerHasToken(r.Header, "Upgrade", "websocket") &&
		r.Header.Get("Sec-WebSocket-Version") == "13" &&
		len(r.Header.Get("Sec-WebSocket-Key")) > 0
}

func headerHasToken(h http.Header, name, token string) bool {
	for _, v := range h.Values(name) {
		for part := range strings.SplitSeq(v, ",") {
			if strings.EqualFold(strings.TrimSpace(part), token) {
				return true
			}
		}
	}
	return false
}

func acceptKey(key string) string {
	sum := sha1.Sum([]byte(key + guid))
	return base64.StdEncoding.EncodeToString(sum[:])
}

func Upgrade(w http.ResponseWriter, r *http.Request) (*Conn, error) {
	if !IsUpgrade(r) {
		return nil, ErrNotUpgrade
	}
	rc := http.NewResponseController(w)
	conn, rw, err := rc.Hijack()
	if err != nil {
		return nil, err
	}
	conn.SetDeadline(time.Time{})
	head := "HTTP/1.1 101 Switching Protocols\r\n" +
		"Upgrade: websocket\r\n" +
		"Connection: Upgrade\r\n" +
		"Sec-WebSocket-Accept: " + acceptKey(r.Header.Get("Sec-WebSocket-Key")) + "\r\n\r\n"
	conn.SetWriteDeadline(time.Now().Add(WriteTimeout))
	if _, err := io.WriteString(conn, head); err != nil {
		conn.Close()
		return nil, err
	}
	conn.SetWriteDeadline(time.Time{})
	return &Conn{c: conn, br: rw.Reader}, nil
}

func appendHeader(dst []byte, op byte, n int) []byte {
	dst = append(dst, 0x80|op)
	switch {
	case n < 126:
		dst = append(dst, byte(n))
	case n <= 0xFFFF:
		dst = append(dst, 126, byte(n>>8), byte(n))
	default:
		dst = append(dst, 127)
		dst = binary.BigEndian.AppendUint64(dst, uint64(n))
	}
	return dst
}

func (c *Conn) write(op byte, payload []byte) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return ErrClosed
	}
	frame := append(appendHeader(make([]byte, 0, len(payload)+10), op, len(payload)), payload...)
	c.c.SetWriteDeadline(time.Now().Add(WriteTimeout))
	if _, err := c.c.Write(frame); err != nil {
		c.closed = true
		c.c.Close()
		return err
	}
	return nil
}

func (c *Conn) WriteText(b []byte) error { return c.write(opText, b) }

func (c *Conn) Ping() error { return c.write(opPing, nil) }

func (c *Conn) Close(code uint16) {
	c.mu.Lock()
	if !c.closed {
		c.closed = true
		payload := []byte{byte(code >> 8), byte(code)}
		c.c.SetWriteDeadline(time.Now().Add(time.Second))
		c.c.Write(append(appendHeader(nil, opClose, len(payload)), payload...))
		c.c.Close()
	}
	c.mu.Unlock()
}

func (c *Conn) Drain() error {
	for {
		op, payload, err := c.readFrame()
		if err != nil {
			c.Close(CloseGoing)
			return err
		}
		switch op {
		case opPing:
			if err := c.write(opPong, payload); err != nil {
				return err
			}
		case opClose:
			c.Close(CloseNormal)
			return io.EOF
		}
	}
}

func (c *Conn) readFrame() (byte, []byte, error) {
	var hdr [2]byte
	if _, err := io.ReadFull(c.br, hdr[:]); err != nil {
		return 0, nil, err
	}
	op := hdr[0] & 0x0F
	masked := hdr[1]&0x80 != 0
	n := uint64(hdr[1] & 0x7F)
	switch n {
	case 126:
		var ext [2]byte
		if _, err := io.ReadFull(c.br, ext[:]); err != nil {
			return 0, nil, err
		}
		n = uint64(binary.BigEndian.Uint16(ext[:]))
	case 127:
		var ext [8]byte
		if _, err := io.ReadFull(c.br, ext[:]); err != nil {
			return 0, nil, err
		}
		n = binary.BigEndian.Uint64(ext[:])
	}
	if !masked {
		c.Close(1002)
		return 0, nil, errors.New("unmasked client frame")
	}
	if op >= 0x8 && n > 125 {
		c.Close(1002)
		return 0, nil, errors.New("oversized control frame")
	}
	if n > maxDiscard {
		c.Close(CloseTooBig)
		return 0, nil, errors.New("frame too large")
	}
	var mask [4]byte
	if _, err := io.ReadFull(c.br, mask[:]); err != nil {
		return 0, nil, err
	}
	payload := make([]byte, n)
	if _, err := io.ReadFull(c.br, payload); err != nil {
		return 0, nil, err
	}
	for i := range payload {
		payload[i] ^= mask[i%4]
	}
	return op, payload, nil
}

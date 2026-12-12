package wsock

import (
	"bufio"
	"bytes"
	"encoding/binary"
	"io"
	"net"
	"testing"
	"time"
)

func clientFrame(op byte, payload []byte, masked bool) []byte {
	b := []byte{0x80 | op}
	maskBit := byte(0)
	if masked {
		maskBit = 0x80
	}
	switch n := len(payload); {
	case n < 126:
		b = append(b, maskBit|byte(n))
	case n <= 0xFFFF:
		b = append(b, maskBit|126, byte(n>>8), byte(n))
	default:
		b = append(b, maskBit|127)
		b = binary.BigEndian.AppendUint64(b, uint64(n))
	}
	if !masked {
		return append(b, payload...)
	}
	key := []byte{1, 2, 3, 4}
	b = append(b, key...)
	for i, c := range payload {
		b = append(b, c^key[i%4])
	}
	return b
}

func connFor(t *testing.T, data []byte) (*Conn, net.Conn) {
	t.Helper()
	server, client := net.Pipe()
	t.Cleanup(func() { server.Close(); client.Close() })
	return &Conn{c: server, br: bufio.NewReader(bytes.NewReader(data))}, client
}

func drainClose(client net.Conn) <-chan []byte {
	out := make(chan []byte, 1)
	go func() {
		client.SetReadDeadline(time.Now().Add(2 * time.Second))
		b, _ := io.ReadAll(client)
		out <- b
	}()
	return out
}

func TestReadFrameUnmasksShortMediumAndLongPayloads(t *testing.T) {
	for _, size := range []int{5, 300, maxDiscard} {
		payload := bytes.Repeat([]byte{'x'}, size)
		conn, _ := connFor(t, clientFrame(opText, payload, true))
		op, got, err := conn.readFrame()
		if err != nil || op != opText || !bytes.Equal(got, payload) {
			t.Fatalf("size %d: op=%d err=%v equal=%v", size, op, err, bytes.Equal(got, payload))
		}
	}
}

func TestReadFrameRejectsUnmaskedAndOversizedControlFrames(t *testing.T) {
	conn, client := connFor(t, clientFrame(opText, []byte("hi"), false))
	closed := drainClose(client)
	if _, _, err := conn.readFrame(); err == nil {
		t.Fatal("unmasked frame accepted")
	}
	if b := <-closed; len(b) < 4 || binary.BigEndian.Uint16(b[2:4]) != 1002 {
		t.Fatalf("expected close code 1002, got %v", b)
	}

	conn, client = connFor(t, clientFrame(opPing, bytes.Repeat([]byte{'p'}, 200), true))
	closed = drainClose(client)
	if _, _, err := conn.readFrame(); err == nil {
		t.Fatal("oversized control frame accepted")
	}
	<-closed
}

func TestReadFrameRejectsFramesBeyondTheDiscardLimit(t *testing.T) {
	header := []byte{0x80 | opText, 0x80 | 127}
	header = binary.BigEndian.AppendUint64(header, uint64(maxDiscard)+1)
	conn, client := connFor(t, header)
	closed := drainClose(client)
	if _, _, err := conn.readFrame(); err == nil {
		t.Fatal("huge frame accepted")
	}
	if b := <-closed; len(b) < 4 || binary.BigEndian.Uint16(b[2:4]) != CloseTooBig {
		t.Fatalf("expected close code %d, got %v", CloseTooBig, b)
	}
}

func TestReadFrameReportsTruncatedInput(t *testing.T) {
	full := clientFrame(opText, []byte("hello world"), true)
	for _, cut := range []int{1, 3, 5, len(full) - 2} {
		conn, _ := connFor(t, full[:cut])
		if _, _, err := conn.readFrame(); err == nil {
			t.Fatalf("cut at %d accepted", cut)
		}
	}
}

func TestAppendHeaderEncodesEveryLengthClass(t *testing.T) {
	cases := map[int]int{10: 2, 125: 2, 126: 4, 65_535: 4, 65_536: 10}
	for n, want := range cases {
		if got := len(appendHeader(nil, opText, n)); got != want {
			t.Errorf("length %d: header %d bytes, want %d", n, got, want)
		}
	}
}

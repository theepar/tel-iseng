package groups

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/binary"
	"strings"
	"time"
)

const (
	CodeWindow = 10 * time.Minute

	CodeLen = 6

	CodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
)

const (
	CodeModeRotating = "rotating"
	CodeModeFixed    = "fixed"
)

func codeForWindow(secret []byte, window int64) string {
	var msg [8]byte
	binary.BigEndian.PutUint64(msg[:], uint64(window))
	mac := hmac.New(sha256.New, secret)
	mac.Write(msg[:])
	bits := binary.BigEndian.Uint32(mac.Sum(nil)[:4])
	var out [CodeLen]byte
	for i := range out {
		out[i] = CodeAlphabet[(bits>>(5*(CodeLen-1-i)))&31]
	}
	return string(out[:])
}

func windowOf(t time.Time) int64 {
	return t.Unix() / int64(CodeWindow/time.Second)
}

func Code(secret []byte, t time.Time) (code string, validUntil time.Time) {
	w := windowOf(t)
	return codeForWindow(secret, w), time.Unix((w+1)*int64(CodeWindow/time.Second), 0)
}

func NormalizeCode(code string) string {
	r := strings.NewReplacer(" ", "", "-", "")
	return strings.ToUpper(r.Replace(strings.TrimSpace(code)))
}

func ValidCodeFormat(code string) bool {
	if len(code) != CodeLen {
		return false
	}
	for i := range len(code) {
		if strings.IndexByte(CodeAlphabet, code[i]) < 0 {
			return false
		}
	}
	return true
}

func VerifyCode(secret []byte, code string, now time.Time) bool {
	code = NormalizeCode(code)
	if len(code) != CodeLen {
		return false
	}
	w := windowOf(now)
	ok := false
	for _, win := range []int64{w, w - 1} {
		if hmac.Equal([]byte(codeForWindow(secret, win)), []byte(code)) {
			ok = true
		}
	}
	return ok
}

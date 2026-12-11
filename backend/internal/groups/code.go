package groups

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base32"
	"encoding/binary"
	"strings"
	"time"
)

const CodeWindow = 30 * time.Minute

var b32 = base32.StdEncoding.WithPadding(base32.NoPadding)

func codeForWindow(secret []byte, window int64) string {
	var msg [8]byte
	binary.BigEndian.PutUint64(msg[:], uint64(window))
	mac := hmac.New(sha256.New, secret)
	mac.Write(msg[:])
	return b32.EncodeToString(mac.Sum(nil)[:5])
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

func VerifyCode(secret []byte, code string, now time.Time) bool {
	code = NormalizeCode(code)
	if len(code) != 8 {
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

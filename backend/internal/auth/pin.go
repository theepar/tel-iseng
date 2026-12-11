package auth

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"fmt"
	"strconv"
	"strings"
)

const pinIterations = 210_000

var rawB64 = base64.RawStdEncoding

// HashPIN returns "pbkdf2$<iter>$<salt>$<hash>" for a volunteer PIN. The format
// has no "=" or ",", so it fits in the VOLUNTEER_PINS env var.
func HashPIN(pin string) (string, error) {
	salt := make([]byte, 16)
	rand.Read(salt)
	key, err := pbkdf2.Key(sha256.New, pin, salt, pinIterations, 32)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("pbkdf2$%d$%s$%s", pinIterations, rawB64.EncodeToString(salt), rawB64.EncodeToString(key)), nil
}

// VerifyPIN checks pin against a HashPIN result in constant time.
func VerifyPIN(encoded, pin string) bool {
	parts := strings.Split(encoded, "$")
	if len(parts) != 4 || parts[0] != "pbkdf2" {
		return false
	}
	iter, err := strconv.Atoi(parts[1])
	if err != nil || iter < 1 {
		return false
	}
	salt, err1 := rawB64.DecodeString(parts[2])
	want, err2 := rawB64.DecodeString(parts[3])
	if err1 != nil || err2 != nil {
		return false
	}
	got, err := pbkdf2.Key(sha256.New, pin, salt, iter, len(want))
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare(got, want) == 1
}

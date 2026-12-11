package textsafe

import (
	"errors"
	"strings"
	"testing"
)

func TestUnsafeRune(t *testing.T) {
	unsafe := []rune{0, '\n', '\t', '\u202e', '\u200b', '\u2028', '\u2029', '\u3164', '\u2800', '\u115f', '\u1160', '\uffa0', '\ufffd'}
	for _, r := range unsafe {
		if !UnsafeRune(r, false) {
			t.Errorf("U+%04X must be unsafe", r)
		}
	}
	if UnsafeRune('\n', true) {
		t.Error("newline must be allowed when asked")
	}
	if !UnsafeRune('\u2028', true) {
		t.Error("U+2028 must stay unsafe even when newlines are allowed")
	}
	for _, r := range []rune{'a', ' ', 'é', '\u200d', '\U0001F468', '\ufe0f'} {
		if UnsafeRune(r, false) {
			t.Errorf("U+%04X must be safe", r)
		}
	}
}

func TestLine(t *testing.T) {
	if got, err := Line("  Posko   Dukuh ", 3, 80, NeedAlnum); err != nil || got != "Posko Dukuh" {
		t.Fatalf("normal line: %q %v", got, err)
	}
	if got, err := Line("", 0, 24, NeedVisible); err != nil || got != "" {
		t.Fatalf("empty allowed line: %q %v", got, err)
	}
	bad := map[string]string{
		"braille blank":  "\u2800\u2800\u2800",
		"hangul filler":  "ab\u3164c",
		"only marks":     "\u0301\u0301\u0301",
		"line separator": "ab\u2028\u2800",
		"bidi":           "ab\u202ec",
		"only symbols":   "!!!",
	}
	for name, in := range bad {
		need := NeedAlnum
		if name == "only marks" {
			need = NeedVisible
		}
		if _, err := Line(in, 3, 80, need); !errors.Is(err, ErrInvalid) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if _, err := Line("\U0001F64F", 1, 10, NeedVisible); err != nil {
		t.Errorf("emoji only with NeedVisible: %v", err)
	}
	if _, err := Line("\U0001F64F", 1, 10, NeedAlnum); !errors.Is(err, ErrInvalid) {
		t.Errorf("emoji only with NeedAlnum: %v", err)
	}
	if _, err := Line(strings.Repeat("a", 81), 3, 80, NeedNone); !errors.Is(err, ErrInvalid) {
		t.Errorf("too long: %v", err)
	}
}

func TestBlock(t *testing.T) {
	if got, err := Block("a\r\nb ", 10, NeedVisible); err != nil || got != "a\nb" {
		t.Fatalf("block: %q %v", got, err)
	}
	if _, err := Block("a\u2028b", 10, NeedVisible); !errors.Is(err, ErrInvalid) {
		t.Fatalf("U+2028 in block: %v", err)
	}
	if _, err := Block("\u2800\u2800", 10, NeedVisible); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invisible block: %v", err)
	}
	if got, err := Block("", 10, NeedVisible); err != nil || got != "" {
		t.Fatalf("empty block: %q %v", got, err)
	}
}

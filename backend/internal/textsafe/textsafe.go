package textsafe

import (
	"errors"
	"strings"
	"unicode"
	"unicode/utf8"
)

var ErrInvalid = errors.New("invalid_text")

type Need int

const (
	NeedNone Need = iota
	NeedVisible
	NeedAlnum
)

func invisibleFiller(r rune) bool {
	switch r {
	case '\u115f', '\u1160', '\u3164', '\uffa0', '\u2800', '\u17b4', '\u17b5', '\u034f':
		return true
	}
	return false
}

func UnsafeRune(r rune, allowNewline bool) bool {
	switch {
	case r == '\n' && allowNewline:
		return false
	case r == utf8.RuneError, unicode.IsControl(r), invisibleFiller(r):
		return true
	case unicode.Is(unicode.Zl, r), unicode.Is(unicode.Zp, r):
		return true
	}
	return unicode.Is(unicode.Cf, r) && r != '\u200d'
}

func Visible(s string) bool {
	for _, r := range s {
		if unicode.IsLetter(r) || unicode.IsNumber(r) || unicode.IsSymbol(r) || unicode.IsPunct(r) {
			return true
		}
	}
	return false
}

func HasLetterOrDigit(s string) bool {
	for _, r := range s {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			return true
		}
	}
	return false
}

func satisfies(s string, need Need) bool {
	if s == "" {
		return true
	}
	switch need {
	case NeedVisible:
		return Visible(s)
	case NeedAlnum:
		return HasLetterOrDigit(s)
	}
	return true
}

func Line(s string, min, max int, need Need) (string, error) {
	s = strings.Join(strings.Fields(s), " ")
	n := utf8.RuneCountInString(s)
	if n < min || n > max {
		return "", ErrInvalid
	}
	for _, r := range s {
		if UnsafeRune(r, false) {
			return "", ErrInvalid
		}
	}
	if !satisfies(s, need) {
		return "", ErrInvalid
	}
	return s, nil
}

func Block(s string, max int, need Need) (string, error) {
	s = strings.TrimSpace(strings.ReplaceAll(s, "\r\n", "\n"))
	if utf8.RuneCountInString(s) > max {
		return "", ErrInvalid
	}
	for _, r := range s {
		if UnsafeRune(r, true) {
			return "", ErrInvalid
		}
	}
	if !satisfies(s, need) {
		return "", ErrInvalid
	}
	return s, nil
}

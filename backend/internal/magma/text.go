package magma

import (
	"html"
	"regexp"
	"strings"
)

var (
	hiddenHTMLRe = regexp.MustCompile(`(?is)<!--.*?-->|<style[^>]*>.*?</style>|<script[^>]*>.*?</script>`)
	breakHTMLRe  = regexp.MustCompile(`(?i)<br[^>]*>|</(?:p|li|div|tr|h[1-6]|ol|ul|table)\s*>`)
	itemHTMLRe   = regexp.MustCompile(`(?i)<li[^>]*>`)
	tagHTMLRe    = regexp.MustCompile(`</?[a-zA-Z][^<>]*>`)
)

func plainText(s string) string {
	if !strings.ContainsAny(s, "<&") {
		return strings.TrimSpace(s)
	}
	s = hiddenHTMLRe.ReplaceAllString(s, "")
	if tagHTMLRe.MatchString(s) {
		s = strings.NewReplacer("\r", " ", "\n", " ").Replace(s)
	}
	s = breakHTMLRe.ReplaceAllString(s, "\n")
	s = itemHTMLRe.ReplaceAllString(s, "- ")
	s = html.UnescapeString(tagHTMLRe.ReplaceAllString(s, ""))
	var lines []string
	for line := range strings.SplitSeq(s, "\n") {
		if line = strings.Join(strings.Fields(line), " "); line != "" {
			lines = append(lines, line)
		}
	}
	return strings.Join(lines, "\n")
}

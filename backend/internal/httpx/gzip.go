package httpx

import (
	"compress/gzip"
	"io"
	"net/http"
	"strings"
	"sync"
)

// GzipMinBytes is the smallest body worth compressing. Smaller bodies grow
// once the gzip header and trailer are added.
const GzipMinBytes = 512

var gzipPool = sync.Pool{New: func() any {
	w, _ := gzip.NewWriterLevel(io.Discard, gzip.DefaultCompression)
	return w
}}

// Gzip compresses text responses (JSON, HTML, JS) for clients that accept
// gzip. Paths under skipPrefixes (already-compressed downloads served with
// Range support) pass through untouched.
func Gzip(next http.Handler, skipPrefixes ...string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		for _, p := range skipPrefixes {
			if strings.HasPrefix(r.URL.Path, p) {
				next.ServeHTTP(w, r)
				return
			}
		}
		w.Header().Add("Vary", "Accept-Encoding")
		if r.Method == http.MethodHead || !acceptsGzip(r.Header.Get("Accept-Encoding")) {
			next.ServeHTTP(w, r)
			return
		}
		gw := &gzipWriter{ResponseWriter: w, status: http.StatusOK}
		defer gw.finish()
		next.ServeHTTP(gw, r)
	})
}

func acceptsGzip(header string) bool {
	for part := range strings.SplitSeq(header, ",") {
		coding, params, _ := strings.Cut(strings.TrimSpace(part), ";")
		coding = strings.ToLower(strings.TrimSpace(coding))
		if coding != "gzip" && coding != "*" {
			continue
		}
		q := strings.ReplaceAll(strings.ToLower(params), " ", "")
		if q == "q=0" || q == "q=0.0" || q == "q=0.00" || q == "q=0.000" {
			return false
		}
		return true
	}
	return false
}

func compressible(contentType string) bool {
	ct, _, _ := strings.Cut(strings.ToLower(contentType), ";")
	ct = strings.TrimSpace(ct)
	return ct == "application/json" || ct == "application/javascript" ||
		ct == "image/svg+xml" || strings.HasPrefix(ct, "text/")
}

// gzipWriter buffers the start of a body. Bodies under GzipMinBytes, and
// responses that are not compressible, go out unchanged.
type gzipWriter struct {
	http.ResponseWriter
	status      int
	headerSet   bool // handler called WriteHeader (or Write)
	passthrough bool // decided: send as is
	buf         []byte
	gz          *gzip.Writer
}

func (g *gzipWriter) WriteHeader(code int) {
	if g.headerSet || g.passthrough || g.gz != nil {
		return
	}
	if code >= 100 && code < 200 {
		g.ResponseWriter.WriteHeader(code)
		return
	}
	g.headerSet = true
	g.status = code
	h := g.Header()
	if code == http.StatusNoContent || code == http.StatusNotModified ||
		h.Get("Content-Encoding") != "" || h.Get("Content-Range") != "" ||
		!compressible(h.Get("Content-Type")) {
		g.passthrough = true
		g.ResponseWriter.WriteHeader(code)
	}
}

func (g *gzipWriter) Write(p []byte) (int, error) {
	if !g.headerSet && !g.passthrough && g.gz == nil {
		if g.Header().Get("Content-Type") == "" {
			g.Header().Set("Content-Type", http.DetectContentType(p))
		}
		g.WriteHeader(http.StatusOK)
	}
	switch {
	case g.passthrough:
		return g.ResponseWriter.Write(p)
	case g.gz != nil:
		return g.gz.Write(p)
	}
	g.buf = append(g.buf, p...)
	if len(g.buf) >= GzipMinBytes {
		if err := g.startGzip(); err != nil {
			return 0, err
		}
	}
	return len(p), nil
}

func (g *gzipWriter) startGzip() error {
	h := g.Header()
	h.Set("Content-Encoding", "gzip")
	h.Del("Content-Length")
	if etag := h.Get("ETag"); etag != "" && !strings.HasPrefix(etag, "W/") {
		// The compressed bytes differ from the identity body, so the tag is weak.
		h.Set("ETag", "W/"+etag)
	}
	g.ResponseWriter.WriteHeader(g.status)
	g.gz = gzipPool.Get().(*gzip.Writer)
	g.gz.Reset(g.ResponseWriter)
	buf := g.buf
	g.buf = nil
	_, err := g.gz.Write(buf)
	return err
}

// finish flushes a small buffered body uncompressed or closes the gzip stream.
func (g *gzipWriter) finish() {
	if g.gz != nil {
		g.gz.Close()
		g.gz.Reset(io.Discard)
		gzipPool.Put(g.gz)
		g.gz = nil
		return
	}
	if g.passthrough || !g.headerSet {
		return
	}
	g.passthrough = true
	g.ResponseWriter.WriteHeader(g.status)
	if len(g.buf) > 0 {
		g.ResponseWriter.Write(g.buf)
	}
}

func (g *gzipWriter) Unwrap() http.ResponseWriter { return g.ResponseWriter }

package routes

import (
	"net/http"
	"strconv"
	"strings"
	"testing"
)

func TestSwaggerDocumentsHTTPResponses(t *testing.T) {
	ts := newTestServer(t, true)
	var spec struct {
		Version string `json:"openapi"`
		Paths   map[string]map[string]struct {
			Responses map[string]struct {
				Description string `json:"description"`
			} `json:"responses"`
		} `json:"paths"`
	}
	if code := ts.call(http.MethodGet, "/swagger/openapi.json", nil, nil, &spec); code != http.StatusOK || spec.Version != "3.0.3" {
		t.Fatalf("load OpenAPI: HTTP %d, version %q", code, spec.Version)
	}
	page, err := http.Get(ts.URL + "/swagger")
	if err != nil {
		t.Fatal(err)
	}
	defer page.Body.Close()
	if page.StatusCode != http.StatusOK || !strings.Contains(page.Header.Get("Content-Type"), "text/html") {
		t.Fatalf("load Swagger page: HTTP %d, content type %q", page.StatusCode, page.Header.Get("Content-Type"))
	}

	params := strings.NewReplacer(
		"{slug}", "magelang-sleman", "{code}", "MER", "{file}", "magelang-sleman.mbtiles",
		"{id}", "sample-group", "{device}", "sample-device", "{site}", "sample-site",
		"{sos}", "9f92c86a-be1b-47a0-ba82-2710ffd942bd", "{closure}", "sample-closure",
	)
	count := 0
	for path, methods := range spec.Paths {
		for method, op := range methods {
			count++
			httpMethod := strings.ToUpper(method)
			code := ts.call(httpMethod, params.Replace(path), nil, nil, nil)
			if response := op.Responses[strconv.Itoa(code)]; response.Description == "" {
				t.Errorf("%s %s returned undocumented HTTP %d", httpMethod, path, code)
			}
		}
	}
	if count != 40 {
		t.Fatalf("documented %d API operations, expected 40", count)
	}
}

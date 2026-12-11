package controllers

import (
	"embed"
	"net/http"
	"path"
)

//go:embed swagger/*
var swaggerFiles embed.FS

func Swagger(w http.ResponseWriter, r *http.Request) {
	name := path.Base(r.URL.Path)
	switch name {
	case "swagger":
		name = "index.html"
		w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'self' https://cdn.jsdelivr.net; style-src 'self' https://cdn.jsdelivr.net 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'")
	case "openapi.json", "initialize.js":
	default:
		http.NotFound(w, r)
		return
	}
	http.ServeFileFS(w, r, swaggerFiles, "swagger/"+name)
}

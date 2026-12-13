package main

import (
	"embed"
	"net/http"
)

//go:embed web/*
var assets embed.FS

func (a *app) statusPage() {
	a.mapRoutes()
	for path, mime := range map[string]string{
		"index.html": "text/html; charset=utf-8", "status.js": "text/javascript; charset=utf-8",
		"status.css": "text/css; charset=utf-8", "pack.png": "image/png", "icon.svg": "image/svg+xml",
	} {
		route := "/status/" + path
		if path == "index.html" {
			route = "/status"
		}
		body, err := assets.ReadFile("web/" + path)
		if err != nil {
			panic(err)
		}
		serve := func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", mime)
			w.Header().Set("Content-Security-Policy", siteCSP)
			if path == "pack.png" {
				w.Header().Set("Cache-Control", "public, max-age=3600")
			}
			w.Write(body)
		}
		a.HandleFunc("GET "+route, serve)
		if path == "index.html" {
			a.HandleFunc("GET /status/{$}", serve)
		}
	}
}

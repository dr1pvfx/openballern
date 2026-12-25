package main

import (
	"errors"
	"fmt"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"path"
	"strings"
	"time"
)

const releaseFile = "openballern-macOS-arm64.zip"
const releaseURL = "https://github.com/dr1pvfx/openballern/releases/download/v0.2.3-alpha.4/" + releaseFile
const siteCSP = "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; img-src 'self' data:; media-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"

// Keep the site distinct from the JSON API. No generic directory server,
// index discovery or fallback to index.html for missing API requests.
func (a *app) website() {
	a.HandleFunc("GET /download", a.download)
	a.HandleFunc("GET /ride/{$}", a.ridePage)
	a.HandleFunc("GET /ride/{file}", a.ridePage)
	a.HandleFunc("GET /{$}", a.staticPage)
	a.HandleFunc("GET /connections", a.staticPage)
	a.HandleFunc("GET /atlas", func(w http.ResponseWriter, r *http.Request) {
		a.servePage(w, r, "atlas.html")
	})
	a.HandleFunc("GET /v1/coverage", a.coverage())
	a.HandleFunc("GET /assets/{file...}", a.staticPage)
	a.HandleFunc("GET /assets/catalog.json", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-cache")
		w.Write(designCatalogJSON)
	})
	for _, page := range []string{"signup", "login", "verify", "reset", "companion"} {
		a.HandleFunc("GET /"+page, func(w http.ResponseWriter, r *http.Request) {
			a.servePage(w, r, "companion.html")
		})
	}
	for _, file := range []string{"index.html", "style.css", "ride.js", "favicon.svg", "favicon.png", "favicon.ico"} {
		a.HandleFunc("GET /"+file, a.staticPage)
	}
}

// The ride has a separate manifest. Binary files never become valid
// /assets/ paths and only its document can compile WebAssembly.
var rideFiles = func() map[string]string {
	files := map[string]string{
		"index.html": "text/html; charset=utf-8", "ride.css": "text/css",
		"ride.js": "text/javascript", "scene.js": "text/javascript",
		"mark.svg": "image/svg+xml", "physics.wasm": "application/wasm",
		"session.js": "text/javascript", "setup.js": "text/javascript", "bike.js": "text/javascript",
		"room.js": "text/javascript", "activity.js": "text/javascript", "account.js": "text/javascript", "library.js": "text/javascript", "routes.js": "text/javascript", "media.js": "text/javascript", "livekit.js": "text/javascript", "trainer.js": "text/javascript", "garage.js": "text/javascript", "rider.gz": "application/gzip", "studio.js": "text/javascript", "click.js": "text/javascript", "fitting.js": "text/javascript", "rides.json": "application/json",
	}
	for _, name := range []string{"Nikolausfahrt.gpx", "Hausrunde.gpx", "Deichrundfahrt.gpx", "Sonntagsrunde50.gpx", "Sonntagsrunde100.gpx", "Hamburg.gpx"} {
		files[name] = "application/gpx+xml"
	}
	for i := range 14 {
		files[fmt.Sprintf("bike-%02d.gz", i)] = "application/gzip"
		files[fmt.Sprintf("parts-%02d.gz", i)] = "application/gzip"
		files[fmt.Sprintf("style-%02d.gz", i)] = "application/gzip"
		for fit := 1; fit <= 4; fit++ {
			files[fmt.Sprintf("fit-%d-%02d.gz", fit, i)] = "application/gzip"
		}
	}
	// Grand Prix circuits carry their own sections in the scene file.
	blocks := 0
	for id, meters := range laps {
		if !strings.HasPrefix(id, "gp") {
			blocks += int(meters) / 100
		}
	}
	for i := range len(laps) {
		files[fmt.Sprintf("world-%d.gz", i)] = "application/gzip"
	}
	for i := range blocks {
		files[fmt.Sprintf("road-%03d.gz", i)] = "application/gzip"
	}
	return files
}()

func (a *app) ridePage(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("file")
	if name == "" {
		name = "index.html"
	}
	mime, ok := rideFiles[name]
	if !ok {
		http.NotFound(w, r)
		return
	}
	file, info, err := a.publicFile("ride/" + name)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer file.Close()
	policy := siteCSP
	if name == "index.html" {
		if a.hub.voice != nil {
			endpoint, err := url.Parse(a.hub.voice.url)
			if err == nil && !strings.ContainsAny(endpoint.Host, ";*' ") {
				source := endpoint.Scheme + "://" + endpoint.Host
				policy = strings.Replace(policy, "connect-src 'self'", "connect-src 'self' "+source+" "+strings.Replace(source, "ws", "http", 1), 1)
				w.Header().Set("Permissions-Policy", "camera=(self), microphone=(self), geolocation=()")
			}
		}
		policy = strings.Replace(policy, "connect-src 'self'", "connect-src 'self' https://api.open-meteo.com", 1)
		policy = strings.Replace(policy, "script-src 'self'", "script-src 'self' 'wasm-unsafe-eval'", 1)
	}
	w.Header().Set("Content-Security-Policy", policy)
	w.Header().Set("Content-Type", mime)
	w.Header().Set("Cache-Control", "no-cache")
	if strings.HasSuffix(name, ".gz") {
		w.Header().Set("Cache-Control", "public, max-age=3600")
		_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(time.Minute))
	}
	http.ServeContent(w, r, name, info.ModTime(), file)
}

// os.Root enforces containment even if a path changes while opening. Also
// reject links within the site, dotfiles, directories and special files.
func (a *app) publicFile(name string) (*os.File, os.FileInfo, error) {
	if a.site == nil || !fs.ValidPath(name) {
		return nil, nil, fs.ErrNotExist
	}
	current := ""
	for piece := range strings.SplitSeq(name, "/") {
		if strings.HasPrefix(piece, ".") || strings.Contains(piece, "\\") {
			return nil, nil, fs.ErrPermission
		}
		current = path.Join(current, piece)
		info, err := a.site.Lstat(current)
		if err != nil {
			return nil, nil, err
		}
		if (current != name && !info.IsDir()) || (current == name && !info.Mode().IsRegular()) {
			return nil, nil, fs.ErrPermission
		}
	}
	file, err := a.site.Open(name)
	if err != nil {
		return nil, nil, err
	}
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() {
		file.Close()
		return nil, nil, fs.ErrPermission
	}
	return file, info, nil
}

func (a *app) staticPage(w http.ResponseWriter, r *http.Request) {
	name := strings.TrimPrefix(r.URL.Path, "/")
	if name == "" {
		name = "index.html"
	}
	if name == "connections" {
		name = "connections.html"
	}
	a.servePage(w, r, name)
}

func (a *app) servePage(w http.ResponseWriter, r *http.Request, name string) {
	html := name == "atlas.html" || name == "index.html" || name == "companion.html" || name == "connections.html"
	coverage := name == "assets/atlas.json" || name == "assets/previews.json"
	if !html && !coverage {
		switch strings.ToLower(path.Ext(name)) {
		case ".js", ".css", ".svg", ".png", ".ico", ".jpg", ".jpeg", ".webp", ".avif", ".woff2", ".woff", ".ttf", ".mp4", ".webm":
		default:
			http.NotFound(w, r)
			return
		}
	}
	file, info, err := a.publicFile(name)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer file.Close()
	w.Header().Set("Content-Security-Policy", siteCSP)
	w.Header().Set("Cache-Control", "public, max-age=300")
	if html || coverage {
		w.Header().Set("Cache-Control", "no-cache")
	}
	if strings.HasSuffix(name, ".mp4") {
		_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(2 * time.Minute))
	}
	http.ServeContent(w, r, name, info.ModTime(), file)
}

func (a *app) download(w http.ResponseWriter, r *http.Request) {
	file, info, err := a.publicFile(releaseFile)
	if errors.Is(err, os.ErrNotExist) {
		http.Redirect(w, r, releaseURL, http.StatusFound)
		return
	}
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer file.Close()
	select {
	case a.downloads <- struct{}{}:
		defer func() { <-a.downloads }()
	default:
		unavailable(w)
		return
	}
	// Allow slower connections more than the API's 12 s write budget.
	_ = http.NewResponseController(w).SetWriteDeadline(time.Now().Add(5 * time.Minute))
	w.Header().Set("Content-Type", "application/zip")
	w.Header().Set("Content-Disposition", "attachment; filename=\""+releaseFile+"\"")
	http.ServeContent(w, r, releaseFile, info.ModTime(), file)
}

// The desktop prototype serves the bundled ride to the user's browser.
package main

import (
	"context"
	"embed"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"path"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
)

// The build stages the generated ride under web/ beside this source.
// The resulting executable can run without the source tree or a file server.
//
//go:embed web/*
var bundle embed.FS

const policy = "default-src 'none'; style-src 'self'; font-src 'self'; img-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; script-src 'self'"

// Avoid relying on OS file associations, especially for modules on Windows.
var contentTypes = map[string]string{
	".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8",
	".js": "text/javascript", ".json": "application/json",
	".gpx": "application/gpx+xml", ".gz": "application/gzip", ".wasm": "application/wasm",
	".woff2": "font/woff2", ".svg": "image/svg+xml", ".png": "image/png",
	".jpg": "image/jpeg", ".webp": "image/webp",
}

func handler(files fs.FS, host string, test ...bool) http.HandlerFunc {
	csp := policy
	media := " wss: https:"
	if len(test) > 0 && test[0] {
		media = " ws://127.0.0.1:* http://127.0.0.1:* https://api.open-meteo.com"
	}
	csp = strings.Replace(csp, "connect-src 'self'", "connect-src 'self'"+media, 1)
	if info, err := fs.Stat(files, "physics.wasm"); err == nil && info.Mode().IsRegular() {
		csp += " 'wasm-unsafe-eval'"
	}
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Security-Policy", csp)
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
		if r.Host != host {
			http.Error(w, "Unexpected host", http.StatusForbidden)
			return
		}
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			w.Header().Set("Allow", "GET, HEAD")
			http.Error(w, "Read only", http.StatusMethodNotAllowed)
			return
		}
		name := strings.TrimPrefix(r.URL.Path, "/")
		if name == "" {
			name = "index.html"
		}
		mime := contentTypes[path.Ext(name)]
		if mime == "" || !fs.ValidPath(name) || strings.Contains(r.URL.Path, "/.") || strings.Contains(name, "\\") {
			http.NotFound(w, r)
			return
		}
		f, err := files.Open(name)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer f.Close()
		// Embedded files implement Seek. Directories do not.
		data, ok := f.(io.ReadSeeker)
		if !ok {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", mime)
		http.ServeContent(w, r, name, time.Time{}, data)
	}
}

func checkAssets(base string) error {
	client := &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
	names := []string{"index.html", "rides.json", "ride.js", "scene.js", "session.js", "setup.js", "bike.js", "room.js", "activity.js", "account.js", "library.js", "routes.js", "media.js", "livekit.js", "trainer.js", "photos.js", "garage.js", "rider.gz", "studio.js", "click.js", "fitting.js", "Nikolausfahrt.gpx", "Hausrunde.gpx", "Deichrundfahrt.gpx", "Sonntagsrunde50.gpx", "Sonntagsrunde100.gpx", "Hamburg.gpx", "ride.css", "mark.svg"}
	for i := 0; i < 14; i++ {
		names = append(names, fmt.Sprintf("bike-%02d.gz", i))
		names = append(names, fmt.Sprintf("parts-%02d.gz", i))
		names = append(names, fmt.Sprintf("style-%02d.gz", i))
		for fit := 1; fit <= 4; fit++ {
			names = append(names, fmt.Sprintf("fit-%d-%02d.gz", fit, i))
		}
	}
	for i := 0; i < 8; i++ {
		names = append(names, fmt.Sprintf("world-%d.gz", i))
	}
	for i := 0; i < 1000; i++ {
		names = append(names, fmt.Sprintf("road-%03d.gz", i))
	}
	for _, name := range names {
		resp, err := client.Get(base + name)
		if err != nil {
			return err
		}
		n, err := io.Copy(io.Discard, resp.Body)
		resp.Body.Close()
		if err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
		if resp.StatusCode != http.StatusOK || n == 0 || resp.Header.Get("Content-Type") != contentTypes[path.Ext(name)] {
			return fmt.Errorf("invalid embedded %s (%s, %d bytes)", name, resp.Status, n)
		}
	}
	return nil
}

func openBrowser(url string) {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "windows":
		cmd = exec.Command("rundll32.exe", "url.dll,FileProtocolHandler", url)
	case "darwin":
		cmd = exec.Command("open", url)
	default:
		cmd = exec.Command("xdg-open", url)
	}
	if err := cmd.Run(); err != nil {
		log.Printf("Could not start the browser (%v). Open %s manually.", err, url)
	}
}

func run(check, noOpen bool, testPort int) error {
	files, err := fs.Sub(bundle, "web")
	if err != nil {
		return err
	}
	if _, err := fs.Stat(files, "index.html"); err != nil {
		return fmt.Errorf("missing embedded index.html, rebuild with the staged ride bundle: %w", err)
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return err
	}
	host := listener.Addr().String()
	base := "http://" + host + "/"
	if testPort < 0 || testPort > 65535 {
		listener.Close()
		return fmt.Errorf("invalid test port")
	}
	key := launchKey()
	dir, err := os.UserConfigDir()
	if err == nil {
		dir = filepath.Join(dir, "openballern", "portable")
	}
	if testPort != 0 {
		dir, err = os.MkdirTemp("", "ride-test-*")
		if err != nil {
			listener.Close()
			return err
		}
		defer os.RemoveAll(dir)
	}
	server := &http.Server{Handler: connected(handler(files, host, testPort != 0), host, key, dir, testPort), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 30 * time.Second}
	defer server.Close()
	done := make(chan error, 1)
	go func() { done <- server.Serve(listener) }()
	if check {
		if err := checkAssets(base); err != nil {
			return err
		}
		fmt.Println("Embedded ride assets passed the loopback check.")
		return nil
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	base += "#launch=" + key
	if noOpen {
		fmt.Printf("Private launch URL %s (do not share). Press Ctrl+C to quit.\n", base)
	} else {
		fmt.Println("Starting openballern. Press Ctrl+C to quit.")
	}
	if !noOpen {
		go openBrowser(base)
	}
	select {
	case err := <-done:
		return err
	case <-ctx.Done():
		timeout, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		return server.Shutdown(timeout)
	}
}

func main() {
	noOpen := flag.Bool("no-open", false, "show the local URL without opening a browser")
	check := flag.Bool("check", false, "test the embedded ride over loopback and exit")
	testPort := flag.Int("test-port", 0, "use a disposable loopback test server and temporary library")
	flag.Parse()
	if err := run(*check, *noOpen, *testPort); err != nil {
		log.Fatal(err)
	}
}

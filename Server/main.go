// openballernd serves the native game's JSON and WebSocket API. Terminate
// public HTTPS and WSS at a reverse proxy on the same host.
package main

import (
	"context"
	"flag"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func main() {
	listen := flag.String("listen", "127.0.0.1:8787", "HTTP listen address")
	path := flag.String("db", "openballern.db", "SQLite file")
	site := flag.String("site", "", "optional read-only directory containing the public website and release archive")
	trustProxy := flag.Bool("trust-proxy", false, "trust the final X-Forwarded-For address from a loopback proxy")
	riders := flag.Int("max-riders", defaultRiders, "maximum simultaneous ride sockets")
	perIP := flag.Int("max-per-ip", defaultPerIP, "maximum ride sockets per IPv4 address or IPv6 /64")
	flag.Parse()
	if *riders < 1 || *riders > 10000 || *perIP < 1 || *perIP > 10000 {
		log.Fatal("Choose connection limits between 1 and 10000")
	}
	sendCode, err := mailFromEnv()
	if err != nil {
		log.Fatal(err)
	}
	if sendCode == nil {
		log.Print("SMTP not configured. Recovery is disabled and only direct loopback development registrations are accepted.")
	}
	db, err := openStore(*path)
	if err != nil {
		log.Fatal(err)
	}
	defer db.Close()
	app := newApp(db)
	app.sendCode = sendCode
	if app.voice, err = voiceFromEnv(); err != nil {
		log.Printf("Voice disabled. %v", err)
	}
	app.trustProxy, app.maxRiders, app.maxPerIP = *trustProxy, *riders, *perIP
	if *site != "" {
		app.site, err = os.OpenRoot(*site)
		if err != nil {
			log.Fatal(err)
		}
		defer app.site.Close()
	}
	srv := &http.Server{Addr: *listen, Handler: app, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second, WriteTimeout: 12 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 8192}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	done := make(chan error, 1)
	go func() { done <- srv.ListenAndServe() }()
	log.Printf("openballern HTTP on %s", *listen)
	select {
	case err = <-done:
		if err != http.ErrServerClosed {
			log.Fatal(err)
		}
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if err = srv.Shutdown(shutdown); err != nil {
			log.Print("HTTP shutdown timed out")
		}
	}
	app.close()
}

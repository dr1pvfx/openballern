// openballernd serves the native game's JSON and WebSocket API. Terminate
// public HTTPS and WSS at a reverse proxy on the same host.
package main

import (
	"context"
	"errors"
	"flag"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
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
	postgres := flag.Bool("postgres", false, "use PostgreSQL over a Unix socket")
	socket := flag.String("pg-socket", "/var/run/postgresql", "local PostgreSQL socket directory")
	port := flag.Int("pg-port", 55432, "PostgreSQL port")
	database := flag.String("pg-database", "openballern", "PostgreSQL database")
	role := flag.String("pg-role", "openballern_app", "PostgreSQL peer login")
	migrate := flag.Bool("migrate", false, "apply PostgreSQL schema as owner and exit")
	source := flag.String("import-sqlite", "", "import a consistent SQLite snapshot into empty PostgreSQL and exit")
	files := flag.String("files", "", "private directory for rider files")
	limit := flag.Int64("file-limit", defaultFileLimit, "total rider file bytes on disk")
	backfill := flag.Bool("backfill-files", false, "move existing inline attachments into the file store and exit")
	verify := flag.Bool("verify-files", false, "check every referenced file offline and exit")
	hold := flag.String("hold-writes", "", "deny mutations while this maintenance marker exists")
	flag.Parse()
	if *riders < 1 || *riders > 10000 || *perIP < 1 || *perIP > 10000 {
		log.Fatal("Choose connection limits between 1 and 10000")
	}
	if (*migrate || *source != "") && !*postgres || *migrate && (*source != "" || *backfill || *verify) || (*verify || *backfill) && *files == "" {
		log.Fatal("Incompatible database maintenance flags")
	}
	var db *store
	var err error
	if *postgres {
		if !filepath.IsAbs(*socket) || *port < 1 || *port > 65535 || *role == "" || *database == "" {
			log.Fatal("Invalid local PostgreSQL configuration")
		}
		args := url.Values{"host": {*socket}, "port": {strconv.Itoa(*port)}, "user": {*role}, "dbname": {*database}, "sslmode": {"disable"}}
		dsn := "postgres:///?" + args.Encode()
		if *migrate {
			if err = migratePostgres(dsn); err != nil {
				log.Fatal(err)
			}
			log.Print("PostgreSQL schema ready")
			return
		}
		db, err = openPostgres(dsn)
	} else {
		db, err = openStore(*path)
	}
	if err != nil {
		log.Fatal(err)
	}
	defer db.Close()
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	if *files != "" {
		if !filepath.IsAbs(*files) {
			log.Fatal("Use an absolute private file directory")
		}
		db.files, err = openLocalFiles(*files, *limit)
		if err != nil {
			log.Fatal(err)
		}
		defer db.files.Close()
	}
	if *source != "" {
		n, err := importSQLite(ctx, db, *source)
		if err != nil {
			log.Fatal(err)
		}
		log.Printf("Imported and counted %d records", n)
	}
	if *backfill {
		if err = db.backfillFiles(ctx); err != nil {
			log.Fatal(err)
		}
	}
	if *verify {
		if err = db.verifyFiles(ctx); err != nil {
			log.Fatal(err)
		}
		log.Print("File references verified")
	}
	if *source != "" || *backfill || *verify {
		return
	}
	if db.files != nil {
		done := make(chan struct{})
		go func() { defer close(done); db.collectFiles(ctx) }()
		defer func() { cancel(); <-done }()
	}
	sendCode, err := mailFromEnv()
	if err != nil {
		log.Fatal(err)
	}
	if sendCode == nil {
		log.Print("SMTP not configured. Recovery is disabled and only direct loopback development registrations are accepted.")
	}
	app := newApp(db)
	if err := app.links.configure(os.Getenv); err != nil {
		log.Fatal(err)
	}
	app.sendCode = sendCode
	app.trustProxy, app.maxRiders, app.maxPerIP = *trustProxy, *riders, *perIP
	if *site != "" {
		app.site, err = os.OpenRoot(*site)
		if err != nil {
			log.Fatal(err)
		}
		defer app.site.Close()
	}
	srv := &http.Server{Addr: *listen, Handler: maintenanceGate(app, *hold), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second, WriteTimeout: 12 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 8192}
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

// During a database switch leave health and static assets available, but
// never admit an account mutation or a new ride on the rollback candidate.
func maintenanceGate(next http.Handler, marker string) http.Handler {
	if marker == "" {
		return next
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" && r.Method != "HEAD" || r.URL.Path == "/v1/ride" {
			if _, err := os.Stat(marker); !errors.Is(err, os.ErrNotExist) {
				w.Header().Set("Retry-After", "15")
				fail(w, 503, "Database update in progress. Try again shortly.")
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

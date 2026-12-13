# Hosting openballern

Use a systemd Linux host with curl, iproute2 and Caddy. This installer owns `/opt/openballern`, the `openballern` service and loopback port 8787. It never edits your reverse proxy or DNS. The public domain in the example belongs to the project. Substitute a domain you control.

1. From the repository root, run `./scripts/package-server.sh` with a current Go 1.26 patch release or newer. Set `GOARCH=arm64` for ARM servers. To serve a signed Mac ZIP directly, pass its path as the first argument. Otherwise the download redirects to the GitHub prerelease pinned in `Server/site.go`. Update the pin, page version and signing information with each release.
2. Transfer the resulting archive in `dist/` over SSH, verify its checksum, and extract to an empty directory on the host. Review the unit and run `sudo ./install.sh` there. It installs versioned binaries and the site, enables the service at boot and checks `http://127.0.0.1:8787/health`. It attempts to restore the previous release on failure. Updating interrupts active rooms.
3. Point DNS at the server. Adapt the supplied Caddyfile block and add it once to the active configuration. Back up the original, validate the full file with `caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile` and reload Caddy. Allow inbound HTTP and HTTPS. Keep 8787 local. Caddy must be the immediate proxy on loopback and supply the real client IP for rate limits. Avoid logging ride query strings. See the server README for authentication, limits and guest data.
4. Check HTTPS for `/`, `/connections`, `/health`, `/status/` and `/download`. In the Mac multiplayer settings, enter your HTTPS origin and join a demo room from two clients. The same hostname serves the app page, API and WebSockets.

## Optional website integrations

The service reads an optional root-owned `/etc/openballern/connections.env` outside the release directory. Use mode 0600. Follow the [connected app settings](https://github.com/dr1pvfx/openballern/blob/dev/Server/README.md#connected-apps) for the public origin, persistent encryption key, OAuth clients and callbacks. Store each variable as a separate `NAME=value` line. The installer leaves this file alone. A restart picks up new settings and interrupts active rides. Keep the key and OAuth secrets out of archives, proxy logs and the public site.

Without that file, website account sign-in, private group calendars and file import links remain available. Hosted uploads require configured, approved OAuth apps. Preserve the Host header and keep cookie headers, authorization headers, query strings and request bodies out of logs.

## Operations

Use `systemctl status openballern` and `journalctl -u openballern`. Keep the persistent SQLite state under `/var/lib/openballern` private. Take a consistent SQLite backup before updates, including schema changes. The installer rolls back code only. To change versions manually, restore the matching unit and switch `/opt/openballern/current` to a previous release, then run `systemctl daemon-reload` and `systemctl restart openballern`. Restore a database backup only when required by schema compatibility.

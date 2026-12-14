# Hosting openballern

For production, follow the [PostgreSQL and private file storage guide](POSTGRES.md) and [restore procedure](POSTGRES-RECOVERY.md). The default standalone backend and SQLite-specific instructions below also support existing installations.

Use a systemd Linux host with curl, iproute2 and Caddy. This installer owns `/opt/openballern`, the `openballern` service and loopback port 8787. It never edits your reverse proxy or DNS. The public domain in the example belongs to the project. Substitute a domain you control.

1. From the repository root, run `./scripts/package-server.sh` with a current Go 1.26 patch release or newer. Set `GOARCH=arm64` for ARM servers. To serve a signed Mac ZIP directly, pass its path as the first argument. Otherwise the download redirects to the GitHub prerelease pinned in `Server/site.go`. Update the pin, page version and signing information with each release.
2. Transfer the resulting archive in `dist/` over SSH, verify its checksum, and extract to an empty directory on the host. Review the unit and run `sudo ./install.sh` there. It installs versioned binaries and the site, enables the service at boot and checks `http://127.0.0.1:8787/health`. It attempts to restore the previous release on failure. Upgrades check for active rooms before restarting. Schedule a quiet window.
3. Point DNS at the server. Adapt the supplied Caddyfile block and add it once to the active configuration. Back up the original, validate the full file with `caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile` and reload Caddy. Allow inbound HTTP and HTTPS. Keep 8787 local. Caddy must be the immediate proxy on loopback and supply the real client IP for rate limits. Avoid logging ride query strings. See the server README for authentication, limits and guest data.
4. Check HTTPS for `/`, `/signup`, `/companion`, `/connections`, `/health`, `/status/` and `/download`. In the Mac multiplayer settings, enter your HTTPS origin and join a demo room from two clients. The same hostname serves the app page, API and WebSockets.

## Optional website integrations

The service reads an optional root-owned `/etc/openballern/connections.env` outside the release directory. Use mode 0600. Follow the [connected app settings](https://github.com/dr1pvfx/openballern/blob/dev/Server/README.md#connected-apps) for the public origin, persistent encryption key, OAuth clients and callbacks. Store each variable as a separate `NAME=value` line. The installer leaves this file alone. A restart picks up new settings and interrupts active rides. Keep the key and OAuth secrets out of archives, proxy logs and the public site.

Without that file, website account sign-in, private group calendars and file import links remain available. Hosted uploads require configured, approved OAuth apps. Preserve the Host header and keep cookie headers, authorization headers, query strings and request bodies out of logs.

## Operations

Use `systemctl status openballern` and `journalctl -u openballern`. Keep the persistent SQLite state under `/var/lib/openballern` private. Take a consistent SQLite backup before updates, including schema changes. The installer rolls back code only. To change versions manually, restore the matching unit and switch `/opt/openballern/current` to a previous release, then run `systemctl daemon-reload` and `systemctl restart openballern`. Restore a database backup only when required by schema compatibility.

## Account email

Use a dedicated sender on your mail server. Keep both the mailbox password and the recovery identity outside this repository. The app rejects plaintext SMTP login environment variables. A proxy deployment without a sender supports existing logins and guests but disables signup, email linking and recovery.

1. With [age 1.4](https://github.com/FiloSottile/age/releases/tag/v1.4.0) generate a hybrid recovery identity on a separate trusted machine. Keep it in a password manager or hardware-backed key store. Export just the single public recipient with `age-keygen -y`. Put this in `/etc/openballern/recovery.pub` on the host. Require the `age1pq1` prefix. This recipient also protects database snapshots.
2. On the host use a root-only directory with mode 0700, umask 077, core dumps off and shell tracing off. Run these commands once in that directory. The private key flows directly into [systemd-creds](https://man7.org/linux/man-pages/man1/systemd-creds.1.html). Use TPM binding where available and tested. The host-key fallback supports unattended reboot, but a full disk copy containing the host key or live root access can expose the mail credential. Keep the recovery identity off this host.

```bash
set -euo pipefail
umask 077
ulimit -c 0
cd /etc/openballern
test ! -e mail.identity.cred
age-keygen -pq | sed -n '/^AGE-SECRET-KEY-PQ-1/p' |
  systemd-creds encrypt --with-key=auto --name=mail.identity - mail.identity.cred
systemd-creds decrypt --name=mail.identity mail.identity.cred - |
  age-keygen -y > service.pub
grep -q '^age1pq1' service.pub
```

3. Have your secret manager emit a JSON object with `user` (the mailbox address) and `password` on a private pipe directly into `age -R service.pub -R recovery.pub -o mail.age.new`. Use only these two hybrid recipients. Verify the encrypted file with the recovery identity on the trusted machine, without printing the contents. Install it by atomic rename to `mail.age`. Both files loaded by the service must belong to root with mode 0600. Keep an encrypted copy off-host. On rotation, keep the previous ciphertext available until the new login is verified and the service restarts successfully.
4. The installer enables `mail.conf` when these files exist. The unit loads a systemd-encrypted hybrid identity and the encrypted mail envelope into the service's [credential directory](https://man7.org/linux/man-pages/man5/systemd.exec.5.html). The app authenticates the envelope before opening its database. Missing or corrupt configured credentials fail startup. The default SMTP destination is `mail.finn.wtf:465` with implicit TLS. Override the public HTTPS origin and mail host for other deployments as described in the [server guide](../Server/README.md#account-email). Check SMTP authentication and authorized envelope sender before deploying.

## SQLite upgrade and rollback checks

- Upgrades require Bash, Python 3 with sqlite3, util-linux and age 1.4. Set `AGE_BIN` to an absolute path if needed. Provide the single off-host recovery recipient even for a guest-only server. Check free space in `/run` for one complete SQLite snapshot. The installer locks deployments and checks the existing unit. Set `EXPECTED_RELEASE` to the inspected absolute target of `/opt/openballern/current` to guard against concurrent deployments.
- Run `backup.sh` first and test recovery off-host. It uses SQLite online backup into a private tmpfs directory, checks integrity and foreign keys, and encrypts the self-contained database into `/var/backups/openballern/`. Protect backups as personal data. Plan retention and monitor available space. The installer takes another snapshot immediately before the switch and defers if riders are connected.
- Start the candidate on a separate loopback port with a disposable copy of the database, the same credential directives and `-trust-proxy`. Check the health endpoint, the signup page, session handling and download checksum. Confirm the previous executable can reopen this migrated copy. The companion migration adds tables and keeps the original schema compatible.
- On a failed install, the installer switches the release symlink, unit and managed mail drop-in back together. For a manual rollback, stop the service, restore those three entries from the last working release, remove the managed `40-mail.conf` drop-in if the previous release predates mail, reload systemd and start the service. Check the HTTPS endpoints and a fresh download. Preserve the current database for compatible rollbacks to avoid losing writes. For an incompatible migration stop writes, preserve the current database and sidecars, and restore only a verified matching backup.

## Optional proximity voice and video

The Linux archive includes a separate [LiveKit setup guide](voice/README.md), service, proxy configuration and optional game service drop-in. Install the drop-in only after the media service passes its health check. The game works without LiveKit.

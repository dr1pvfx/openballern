# Optional proximity voice and video

Run LiveKit alongside the openballern game service on a single Linux host. Caddy terminates WSS on a second hostname on the same machine. The Go service signs short-lived join tokens. Neither the Mac client nor the website needs a server key.

Use the files in this directory from the matching Git checkout. They are separate from the regular server installer. The following commands assume the host already runs a voice-capable `openballern.service` and your working directory is `deploy/voice`.

## Setup

1. Use systemd 247+, Caddy 2.8+ and OpenSSL. Install the `livekit-server` executable from the [LiveKit v1.14.0 Linux release](https://github.com/livekit/livekit/releases/tag/v1.14.0) at `/usr/local/bin/livekit-server` as root, mode 0755. Select the host architecture and verify the archive against the published checksums before extracting it.
2. Point a DNS record such as `voice.example.org` to this host. Allow direct inbound **TCP 7881** and **UDP 7882** through the host and provider firewalls. Forward these same ports if using NAT. Keep TCP 7880 on loopback. Copy the block in [Caddyfile](Caddyfile) into Caddy’s configuration with your media hostname. Validate the full file with `caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile` and reload Caddy. Keep debug and request logging off for signaling, since WebSocket URLs can contain access tokens.
3. Run `sudo ./configure.sh voice.example.org` once. To include an external TURN relay, use the [relay setup](#optional-external-turn) instead. The script creates root-only files in `/etc/openballern/voice` and refuses to replace them. The ride service reads `LIVEKIT_URL`, `LIVEKIT_API_KEY` and `LIVEKIT_API_SECRET` from `voice.env`. Only the media service needs `livekit.yaml`.
4. Install and start the media service, then check its local health.

```sh
sudo install -m 644 openballern-voice.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now openballern-voice
curl --retry 5 --retry-connrefused -fsS http://127.0.0.1:7880/
```

Once the local health check returns `OK`, enable the game’s media integration with the drop-in. Restarting multiplayer interrupts active rides.

```sh
sudo install -D -m 644 voice.conf /etc/systemd/system/openballern.service.d/voice.conf
sudo systemctl daemon-reload
sudo systemctl restart openballern
```

## Optional external TURN

For riders behind restrictive firewalls, run `sudo ./configure.sh voice.example.org turn.example.org` in step 3. Replace the second hostname with the authorized coturn host. Enter its REST shared secret at the hidden prompt. The generated `rtc.turn_servers` entries use TLS 443 and 5349, UDP 3478, and a 14,400-second credential lifetime. Adjust the ports in `livekit.yaml` if needed. Only LiveKit receives the shared secret and generates expiring credentials for riders. Use a separate LiveKit API key pair for this game even when sharing a TURN relay.

## Verification and rollback

Check that the public media hostname returns 404 for `/` and only proxies signaling. Test from two Macs on different networks. Enable voice, ride close together in the same room and hold push-to-talk. Verify the optional video, release, ride out of range and switch voice off. See [LiveKit deployment](https://docs.livekit.io/transport/self-hosting/deployment/) and the [configuration reference](https://github.com/livekit/livekit/blob/v1.14.0/config-sample.yaml).

To disable media, remove the `voice.conf` drop-in, run `sudo systemctl daemon-reload` and `sudo systemctl restart openballern`, then run `sudo systemctl disable --now openballern-voice`. Keep both private files out of archives and source control. Rotate the API credentials in both files together.

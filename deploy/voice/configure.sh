#!/bin/bash
# Run once on the host. This only creates private configuration files.
set -euo pipefail
umask 077
export LC_ALL=C
dns='^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$'
if (( $# < 1 || $# > 2 )) || [[ ! $1 =~ $dns ]] || { (( $# == 2 )) && [[ ! $2 =~ $dns ]]; }; then
    echo "Usage: sudo $0 voice.example.org [turn.example.org]" >&2
    exit 2
fi
[[ $(id -u) == 0 ]] || { echo "Run as root." >&2; exit 1; }
base=/etc/openballern
[[ ! -e "$base/voice" && ! -L "$base/voice" ]] || { echo "Voice config already exists." >&2; exit 1; }
mkdir -p "$base"
stage=$(mktemp -d "$base/.voice-XXXXXX")
trap 'rm -rf "$stage"' EXIT

key="ob$(openssl rand -hex 12)"
secret=$(openssl rand -hex 32)
cat > "$stage/voice.env" <<EOF
LIVEKIT_URL=wss://$1
LIVEKIT_API_KEY=$key
LIVEKIT_API_SECRET=$secret
EOF
cat > "$stage/livekit.yaml" <<EOF
port: 7880
bind_addresses: ["127.0.0.1"]
keys:
  "$key": "$secret"
logging:
  level: warn
rtc:
  tcp_port: 7881
  udp_port: 7882
  use_external_ip: true
EOF

if (( $# == 2 )); then
    # External coturn REST authentication. Never pass the shared secret on the command line.
    IFS= read -rs -p "TURN shared secret: " relay
    echo >&2
    [[ $relay =~ ^[A-Za-z0-9._~-]+$ ]] || { echo "Invalid TURN secret format." >&2; exit 1; }
    cat >> "$stage/livekit.yaml" <<EOF
  turn_servers:
    - {host: "$2", port: 443,  protocol: tls, secret: &relay "$relay", ttl: 14400}
    - {host: "$2", port: 3478, protocol: udp, secret: *relay, ttl: 14400}
    - {host: "$2", port: 5349, protocol: tls, secret: *relay, ttl: 14400}
EOF
fi
mv -T "$stage" "$base/voice"
echo "Created configuration in $base/voice. Services unchanged."

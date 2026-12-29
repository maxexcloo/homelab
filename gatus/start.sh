#!/bin/sh
set -eu
export PATH="/app:$PATH"
alive() {
  kill -0 "$1" 2>/dev/null && ! grep -q '^State:[[:space:]]*Z' "/proc/$1/status" 2>/dev/null
}
status=1
gatus_pid=
tailscaled_pid=
# shellcheck disable=SC2329
cleanup() {
  if [ -n "$gatus_pid" ]; then
    kill "$gatus_pid" 2>/dev/null || true
    wait "$gatus_pid" 2>/dev/null || true
  fi
  if [ -n "$tailscaled_pid" ]; then
    kill "$tailscaled_pid" 2>/dev/null || true
    wait "$tailscaled_pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'status=0' INT TERM
mkdir -p /data/tailscale
# Keep Tailscale state on the Fly volume so a Tailnet Lock signature survives deploys.
env -u TAILSCALE_OAUTH_CLIENT_SECRET tailscaled --socket=/var/run/tailscale/tailscaled.sock --statedir=/data/tailscale &
tailscaled_pid=$!
# NoState is transient while saved state loads and must not trigger a new login.
# shellcheck disable=SC2016
state=$(timeout 15 sh -c '
  until state=$(tailscale status --json --peers=false 2>/dev/null) &&
    { [ ! -e /data/tailscale/tailscaled.state ] || ! printf "%s" "$state" | grep -Eq "\"BackendState\"[[:space:]]*:[[:space:]]*\"NoState\""; }; do
    sleep 0.1
  done
  printf "%s" "$state"
')
if printf '%s' "$state" | grep -Eq '"BackendState"[[:space:]]*:[[:space:]]*"(NeedsLogin|NoState)"'; then
  # OAuth client keys register ephemeral devices unless told otherwise.
  printf '%s' "${TAILSCALE_OAUTH_CLIENT_SECRET}?ephemeral=false&preauthorized=true" |
    tailscale up --accept-dns=false --accept-routes=false --advertise-tags=tag:monitoring --auth-key=file:/dev/stdin --hostname=gatus --netfilter-mode=off --timeout=60s
else
  tailscale up --accept-dns=false --accept-routes=false --advertise-tags=tag:monitoring --hostname=gatus --netfilter-mode=off --timeout=60s
fi
unset TAILSCALE_OAUTH_CLIENT_SECRET
# Keep the service hostname for TLS while reaching its device over the tailnet.
while read -r machine hostname; do
  address=$(tailscale ip -4 "$machine") || {
    printf 'Cannot resolve tailnet peer %s for %s\n' "$machine" "$hostname" >&2
    exit 1
  }
  printf '%s %s\n' "$address" "$hostname"
done < /app/tailnet-hosts >> /etc/hosts
# Email stands in when either Pushover credential is empty.
if [ -n "${PUSHOVER_APPLICATION_TOKEN:-}" ] && [ -n "${PUSHOVER_USER_KEY:-}" ]; then
  export GATUS_ALERT_TYPE=pushover
else
  export GATUS_ALERT_TYPE=email
fi
echo "Sending alerts by $GATUS_ALERT_TYPE"
gatus &
gatus_pid=$!
# Gatus's /health stays green without a tailnet, and PID 1 leaves crashed children as zombies.
while [ "$status" -eq 1 ] && alive "$gatus_pid" && alive "$tailscaled_pid" && tailscale status --peers=false >/dev/null 2>&1; do
  sleep 1 || true
done
exit "$status"

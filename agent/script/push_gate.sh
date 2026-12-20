#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
home="$(mktemp -d)"
port="${MACKL_TEST_PORT:-47811}"
MACKL_HOME="$home" MACKL_FAKE_CAPTURE=1 MACKL_DRY_INPUT=1 MACKL_PORT="$port" MACKL_WEB_DIR="$root/../web/dist" \
  "$root/build/Build/Products/Debug/Mackl.app/Contents/MacOS/Mackl" >"$home/agent.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; rm -rf "$home"' EXIT
for _ in {1..50}; do [[ -f "$home/token" ]] && break; sleep 0.1; done
ready=0
for _ in {1..50}; do
  if curl -m 1 -sf "http://127.0.0.1:$port/healthz" >/dev/null; then ready=1; break; fi
  sleep 0.1
done
[[ "$ready" == 1 ]]
token="$(<"$home/token")"
unauth="$(curl -m 5 -sS -o /dev/null -w '%{http_code}' -X POST "127.0.0.1:$port/api/notify" --data '{"title":"x","body":"y"}')"
bad_body="$(curl -m 5 -sS -o /dev/null -w '%{http_code}' -X POST "127.0.0.1:$port/api/notify" -H "Authorization: Bearer $token" --data '{"title":"x"}')"
auth_body="$(curl -m 5 -sS -X POST "127.0.0.1:$port/api/notify" -H "Authorization: Bearer $token" -H 'Content-Type: application/json' --data '{"title":"x","body":"y"}')"
printf 'unauth=%s bad_body=%s auth=%s\n' "$unauth" "$bad_body" "$auth_body"
[[ "$unauth" == 401 && "$bad_body" == 400 && "$auth_body" == *'"sent":0'* ]]

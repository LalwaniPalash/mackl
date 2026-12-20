#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
home="$(mktemp -d)"
port="${MACKL_TEST_PORT:-47811}"
MACKL_HOME="$home" MACKL_FAKE_CAPTURE=1 MACKL_DRY_INPUT=1 MACKL_PORT="$port" MACKL_WEB_DIR="$root/../web/dist" "$root/build/Build/Products/Debug/Mackl.app/Contents/MacOS/Mackl" >"$home/agent.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; rm -rf "$home"' EXIT
for _ in {1..50}; do
  [[ -f "$home/token" ]] && break
  sleep 0.1
done
ready=0
for _ in {1..50}; do
  if curl -m 1 -sf "http://127.0.0.1:$port/healthz" >/dev/null; then ready=1; break; fi
  sleep 0.1
done
[[ "$ready" == 1 ]]
health="$(curl -m 5 -s "http://127.0.0.1:$port/healthz")"
root_code="$(curl -m 5 -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/")"
traversal_code="$(curl -m 5 -s --path-as-is -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/../etc/passwd")"
asset="$(curl -m 5 -s "http://127.0.0.1:$port/" | grep -oE 'src="/assets/[^"]+' | head -1 | cut -d'"' -f2)"
asset_code="$(curl -m 5 -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port$asset")"
ws="$(node "$root/script/smoke-ws.mjs" "$home" "$port")"
printf 'health=%s\nroot=%s\nasset=%s %s\ntraversal=%s\nws=%s\n' "$health" "$root_code" "$asset" "$asset_code" "$traversal_code" "$ws"
kill "$pid"
for _ in {1..30}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
if kill -0 "$pid" 2>/dev/null; then echo "smoke: agent ignored SIGTERM" >&2; exit 1; fi
[[ "$root_code" == 200 && -n "$asset" && "$asset_code" == 200 && "$traversal_code" == 404 ]] || { echo "smoke: unexpected HTTP codes" >&2; exit 1; }

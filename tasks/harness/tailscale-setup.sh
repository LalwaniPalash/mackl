#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
bin="$root/agent/build/Build/Products/Debug/Mackl.app/Contents/MacOS/Mackl"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fake="$tmp/bin"
mkdir "$fake"
mode="$tmp/mode"
log="$tmp/calls"
touch "$log"

cat > "$fake/tailscale" <<'EOF'
#!/bin/sh
mode="$(cat "$MACKL_FAKE_TS_MODE")"
printf '%s\n' "$*" >> "$MACKL_FAKE_TS_LOG"
if [ "$1 $2" = "status --json" ]; then
  if [ "$mode" = signedout ]; then
    printf '%s\n' '{"BackendState":"Stopped"}'
  elif [ "$mode" = peers ]; then
    printf '{"BackendState":"Running","Self":{"DNSName":"mac.example.ts.net"},"Peer":['
    i=0
    while [ "$i" -lt 12000 ]; do
      [ "$i" -gt 0 ] && printf ','
      printf '{"HostName":"peer-%s"}' "$i"
      i=$((i + 1))
    done
    printf ']}'
  else
    printf '%s\n' '{"BackendState":"Running","Self":{"DNSName":"mac.example.ts.net"}}'
  fi
  exit 0
fi
if [ "$1 $2 $3" = "serve status --json" ]; then
  case "$mode" in
    unreadable) printf '%s\n' '{not-json}' ;;
    ready|peers) printf '%s\n' '{"Web":{"mac.example.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:47800"}}}}}' ;;
    conflict) printf '%s\n' '{"Web":{"mac.example.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:9999"}}}}}' ;;
    *) if [ -f "$MACKL_FAKE_TS_DONE" ]; then
         printf '%s\n' '{"Web":{"mac.example.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:47800"}}}}}'
       elif [ "$mode" = null ]; then printf 'null\n'
       else printf '%s\n' '{}'; fi ;;
  esac
  exit 0
fi
if [ "$1 $2 $3" = "serve --bg 47800" ]; then
  : > "$MACKL_FAKE_TS_DONE"
  case "$mode" in
    link) printf '%s\n' 'approve https://login.tailscale.com/a/test'; exec /bin/sleep 30 ;;
    hang) exec /bin/sleep 30 ;;
    huge) dd if=/dev/zero bs=220000 count=1 2>/dev/null | tr '\0' x ;;
  esac
fi
EOF
chmod +x "$fake/tailscale"

run_case() {
  local name="$1" expected="$2"
  : > "$log"; : > "$mode"; rm -f "$tmp/done"
  printf '%s' "$name" > "$mode"
  local out
  out="$(MACKL_HOME="$tmp/home-$name" MACKL_SETUP_RUN=1 PATH="$fake:/usr/bin:/bin" \
    MACKL_FAKE_TS_MODE="$mode" MACKL_FAKE_TS_LOG="$log" MACKL_FAKE_TS_DONE="$tmp/done" \
    "$bin")"
  printf 'CASE %s: %s\n' "$name" "$out"
  [[ "$out" == *"$expected"* ]]
  case "$name" in
    conflict|unreadable|signedout|ready|peers) ! rg -q '^serve --bg 47800$' "$log" ;;
    missing) [[ "$(rg -c '^serve --bg 47800$' "$log")" == 1 ]] ;;
  esac
}

run_case ready 'state=Optional(Mackl.TailscaleState.ready("mac.example.ts.net"))'
run_case signedout 'state=Optional(Mackl.TailscaleState.signedOut)'
run_case missing 'state=Optional(Mackl.TailscaleState.ready("mac.example.ts.net"))'
run_case null 'state=Optional(Mackl.TailscaleState.ready("mac.example.ts.net"))'
run_case conflict 'state=Optional(Mackl.TailscaleState.conflict("http://127.0.0.1:9999"))'
run_case unreadable 'state=nil'
run_case peers 'state=Optional(Mackl.TailscaleState.ready("mac.example.ts.net"))'
run_case huge 'state=Optional(Mackl.TailscaleState.ready("mac.example.ts.net"))'

for name in link hang; do
  : > "$log"; printf '%s' "$name" > "$mode"; rm -f "$tmp/done"
  started="$(date +%s)"
  out="$(MACKL_HOME="$tmp/home-$name" MACKL_SETUP_RUN=1 PATH="$fake:/usr/bin:/bin" \
    MACKL_FAKE_TS_MODE="$mode" MACKL_FAKE_TS_LOG="$log" MACKL_FAKE_TS_DONE="$tmp/done" \
    "$bin")"
  elapsed="$(( $(date +%s) - started ))"
  printf 'CASE %s: %s (%ss)\n' "$name" "$out" "$elapsed"
  (( elapsed < 20 ))
  if [ "$name" = link ]; then
    [[ "$out" == *'needsApproval'* ]]
  else
    [[ "$out" == *'Tailscale setup timed out'* ]]
  fi
  ! pgrep -f '/bin/sleep 30' >/dev/null
done

printf 'PASS tailscale setup harness\n'

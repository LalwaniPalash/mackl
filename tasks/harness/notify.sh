#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
bin="$root/agent/build/Build/Products/Debug/Mackl.app/Contents/MacOS/Mackl"
tmp="$(mktemp -d)"
trap 'kill "$agent_pid" 2>/dev/null || true; rm -rf "$tmp"' EXIT
home="$tmp/home"
mkdir "$home"
printf '%s' '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef' > "$home/token"
cat > "$home/push.json" <<'EOF'
{"subscriptions":[{"endpoint":"https://api.push.apple.com/push","keys":{"p256dh":"BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4","auth":"BTBZMqHH6r4Tts7J_aSIgg"}}]}
EOF

agent_log="$tmp/agent.log"
MACKL_HOME="$home" MACKL_PORT=47893 MACKL_PUSH_DRY=1 MACKL_FAKE_CAPTURE=1 \
  MACKL_DRY_INPUT=1 MACKL_WEB_DIR="$root/web/dist" "$bin" >"$agent_log" 2>&1 &
agent_pid=$!
for _ in $(seq 1 50); do
  curl -m 1 -fsS http://127.0.0.1:47893/healthz >/dev/null 2>&1 && break
  sleep 0.1
done
curl -m 1 -fsS http://127.0.0.1:47893/healthz >/dev/null

MACKL_HOME="$home" MACKL_NOTIFY_ALWAYS=1 MACKL_PORT=47893 PATH=/usr/bin:/bin \
  sh -c 'sleep 1 | "$1" notify "Hello" "Message form"' sh "$bin"
printf 'PASS message form (stdin held open and returned)\n'
for _ in $(seq 1 50); do rg -q 'notify sent to' "$agent_log" && break; sleep 0.1; done
rg -q 'notify sent to' "$agent_log"
printf 'PASS message form arrived\n'

started="$(date +%s)"
MACKL_HOME="$home" MACKL_AWAY_SECONDS=999999 MACKL_PORT=47893 PATH=/usr/bin:/bin \
  "$bin" notify "Away check" "returns promptly"
elapsed="$(( $(date +%s) - started ))"
(( elapsed < 5 ))
printf 'PASS away check path (%ss)\n' "$elapsed"

sleep 5
MACKL_HOME="$home" MACKL_NOTIFY_ALWAYS=1 MACKL_PORT=47893 PATH=/usr/bin:/bin \
  sh -c 'printf "%s" "$1" | "$2" notify --hook' sh '{"cwd":"/tmp/demo"}' "$bin"
for _ in $(seq 1 50); do [ "$(rg -c 'notify sent to' "$agent_log" || true)" -ge 2 ] && break; sleep 0.1; done
[[ "$(rg -c 'notify sent to' "$agent_log" || true)" -ge 2 ]]
printf 'PASS hook form\n'

sleep 5
MACKL_HOME="$home" MACKL_NOTIFY_ALWAYS=1 MACKL_PORT=47893 PATH=/usr/bin:/bin \
  sh -c 'printf "{" | "$1" notify --hook' sh "$bin"
for _ in $(seq 1 50); do [ "$(rg -c 'notify sent to' "$agent_log" || true)" -ge 3 ] && break; sleep 0.1; done
[[ "$(rg -c 'notify sent to' "$agent_log" || true)" -ge 3 ]]
printf 'PASS broken JSON and python3-free PATH\n'

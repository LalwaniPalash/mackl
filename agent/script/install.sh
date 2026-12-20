#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
source_root="$(cd "$script_dir/.." && pwd)"
dry="${MACKL_INSTALL_DRY:-0}"
from_source="${1:-}"
say() {
  printf '%s\n' "$*"
}
fail() {
  say "$*"
  exit 1
}

if [[ "$(sw_vers -productVersion 2>/dev/null || echo 0)" < "15.0" ]]; then
  fail "Mackl requires macOS 15 or newer"
fi

tailscale="$(command -v tailscale || true)"
if [[ ! -x "$tailscale" ]]; then
  tailscale="${MACKL_TAILSCALE_APP:-/Applications/Tailscale.app/Contents/MacOS/Tailscale}"
fi
[[ -x "$tailscale" ]] || fail "Install Tailscale from https://tailscale.com/download and sign in, then run this again."

state="$($tailscale status --json 2>/dev/null || true)"
backend_state="$(printf '%s' "$state" | plutil -extract BackendState raw -o - - 2>/dev/null || true)"
[[ "$backend_state" == "Running" ]] || fail "Open Tailscale and sign in"

# Check serve before touching anything: never overwrite someone's serve config.
serve="$($tailscale serve status --json 2>/dev/null || echo '{}')"
proxies="$(printf '%s' "$serve" | sed -n 's/.*"Proxy"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
if [[ -n "$proxies" ]]; then
  while IFS= read -r proxy; do
    if [[ "$proxy" != "http://127.0.0.1:47800" ]]; then
      fail "Tailscale serve already has a different target: $proxy"
    fi
  done <<< "$proxies"
else
  if [[ "$dry" == 1 ]]; then
    say "would run tailscale serve --bg 47800"
  else
    "$tailscale" serve --bg 47800
  fi
fi

release_app="$script_dir/Mackl.app"
build_app="$source_root/build/Build/Products/Release/Mackl.app"
if [[ "$from_source" == "--from-source" ]]; then
  if [[ "$dry" == 1 ]]; then
    say "would build Release"
  else
    "$source_root/script/build.sh" -configuration Release >/dev/null
  fi
  app="$build_app"
else
  app="$release_app"
  if [[ ! -d "$app" ]]; then
    if [[ "$dry" == 1 ]]; then
      say "would build Release"
      app="$build_app"
    else
      "$source_root/script/build.sh" -configuration Release >/dev/null
      app="$build_app"
    fi
  fi
fi
[[ "$dry" == 1 || -d "$app" ]] || fail "Mackl.app build was not produced"

if [[ "$dry" == 1 ]]; then
  say "would copy $app to /Applications/Mackl.app"
else
  rm -rf /Applications/Mackl.app
  ditto "$app" /Applications/Mackl.app
  xattr -dr com.apple.quarantine /Applications/Mackl.app 2>/dev/null || true
fi

plist="$HOME/Library/LaunchAgents/com.palashlalwani.mackl.plist"
if [[ "$dry" == 1 ]]; then
  say "would write $plist"
else
  mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/Mackl"
  "$app/Contents/MacOS/Mackl" login-item > "$plist"
fi

if [[ "$dry" == 1 ]]; then
  say "would bootstrap $plist"
else
  launchctl bootout "gui/$(id -u)/com.palashlalwani.mackl" 2>/dev/null || true
  for _ in $(seq 1 20); do
    launchctl print "gui/$(id -u)/com.palashlalwani.mackl" >/dev/null 2>&1 || break
    sleep 0.5
  done
  launchctl bootstrap "gui/$(id -u)" "$plist"
fi

if [[ "$dry" == 1 ]]; then
  say "would wait for /healthz"
  say "would run Mackl pair"
  say "would run Mackl setup"
  exit 0
fi
for _ in $(seq 1 20); do
  if curl -m 5 -fsS http://127.0.0.1:47800/healthz >/dev/null; then
    break
  fi
  sleep 1
done
/Applications/Mackl.app/Contents/MacOS/Mackl pair
/Applications/Mackl.app/Contents/MacOS/Mackl setup

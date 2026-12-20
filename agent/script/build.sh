#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
configuration=Debug
if [[ "${1:-}" == "-configuration" && -n "${2:-}" ]]; then configuration="$2"; fi
xcodegen generate
xcodebuild -project Mackl.xcodeproj -scheme Mackl -configuration "$configuration" -derivedDataPath build build
app="$(pwd)/build/Build/Products/$configuration/Mackl.app"
if [[ -d ../web/dist ]]; then
  rm -rf "$app/Contents/Resources/web" # or old hashed assets pile up
  mkdir -p "$app/Contents/Resources/web"
  cp -R ../web/dist/. "$app/Contents/Resources/web/"
  identity="${MACKL_SIGN_IDENTITY:-}"
  if [[ -z "$identity" && -f Config/Signing.local.xcconfig ]]; then
    identity="$(sed -n 's/^CODE_SIGN_IDENTITY = //p' Config/Signing.local.xcconfig | head -1)"
  fi
  codesign --force --sign "${identity:--}" --preserve-metadata=identifier,entitlements,flags "$app"
fi
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"

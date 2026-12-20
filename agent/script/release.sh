#!/usr/bin/env bash
# Builds agent/build/release-<version>/: Mackl-<v>.dmg, Mackl-<v>.zip, update.json, update.json.sig.
# Test releases: MACKL_RELEASE_DIR (other keys) plus MACKL_RELEASE_PUBLIC_KEY (written into the built app only).
set -euo pipefail
script_dir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$script_dir/.." && pwd)"
plist() { /usr/libexec/PlistBuddy -c "$1" "$2"; }
fail() { echo "release: $*" >&2; exit 1; }

version="$(plist 'Print :CFBundleShortVersionString' "$root/Info.plist")"
key_dir="${MACKL_RELEASE_DIR:-$HOME/Library/Application Support/Mackl Release}"
keychain="$key_dir/release.keychain-db"
for file in release.keychain-db password signing.crt update-private.key; do
  [[ -f "$key_dir/$file" ]] || fail "missing $key_dir/$file; run release-keys.sh"
done
app_key="$(plist 'Print :MacklUpdatePublicKey' "$root/Info.plist")"
if [[ -n "${MACKL_RELEASE_PUBLIC_KEY:-}" ]]; then
  [[ -n "${MACKL_RELEASE_DIR:-}" ]] || fail "MACKL_RELEASE_PUBLIC_KEY needs MACKL_RELEASE_DIR"
  app_key="$MACKL_RELEASE_PUBLIC_KEY"
fi
[[ "$app_key" == "$(swift "$script_dir/update-public-key.swift" "$key_dir/update-private.key")" ]] ||
  fail "MacklUpdatePublicKey in Info.plist does not match update-private.key: installed copies could not update"

searchlist=()
while IFS= read -r path; do searchlist+=("$path"); done < <(security list-keychains -d user | sed -n 's/^ *"\(.*\)"$/\1/p')
((${#searchlist[@]})) || fail "the keychain search list is empty"
for path in "${searchlist[@]}"; do
  [[ "$path" != *release.keychain-db ]] || fail "$path is still on the keychain search list from an earlier run"
done
before="$(security list-keychains -d user)"
tmp="$(mktemp -d)"
mounted=""
server=""
cleanup() {
  security list-keychains -d user -s "${searchlist[@]}"
  security lock-keychain "$keychain" || true
  [[ "$(security list-keychains -d user)" == "$before" ]] || echo "release: CHECK security list-keychains -d user, it was: $before" >&2
  [[ -z "$server" ]] || kill "$server" 2>/dev/null || true
  [[ -z "$mounted" ]] || hdiutil detach "$mounted" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}

(cd "$root/../web" && npm run build >/dev/null)
cd "$root"
xcodegen generate >/dev/null
xcodebuild -project Mackl.xcodeproj -scheme Mackl -configuration Release -derivedDataPath build \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual build >/dev/null
app="$root/build/Build/Products/Release/Mackl.app"
web="$app/Contents/Resources/web"
rm -rf "$web"
mkdir -p "$web"
cp -R "$root/../web/dist/." "$web/"
if [[ ! -f "$web/index.html" ]] || find "$web" -type f \( -path '*/dev/*' -o -name 'probe*' \) -print -quit | grep -q .; then
  fail "web/dist contains forbidden or missing files"
fi
plist 'Set :MacklRelease true' "$app/Contents/Info.plist"
plist "Set :MacklUpdatePublicKey $app_key" "$app/Contents/Info.plist"
# The linker records this Mac's folder paths as debug entries; they must not ship.
strip -S "$app/Contents/MacOS/Mackl" 2>/dev/null
if LC_ALL=C grep -rqaF "$HOME" "$app"; then fail "the app contains paths from this Mac"; fi

identity="$(/usr/bin/openssl x509 -in "$key_dir/signing.crt" -fingerprint -sha1 -noout | sed 's/.*=//; s/://g')"
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
# codesign finds the certificate only while its keychain is on the search list.
security unlock-keychain -p "$(<"$key_dir/password")" "$keychain"
security list-keychains -d user -s "$keychain" "${searchlist[@]}"
while IFS= read -r framework; do
  codesign --force --sign "$identity" "$framework"
done < <(find "$app/Contents/Frameworks" -type d -name '*.framework' -prune -print)
codesign --force --sign "$identity" "$app"
security list-keychains -d user -s "${searchlist[@]}"

out="$root/build/release-$version"
rm -rf "$out"
mkdir -p "$out" "$tmp/dmg"
zip="Mackl-$version.zip"
dmg="$out/Mackl-$version.dmg"
ditto -c -k --norsrc --keepParent "$app" "$out/$zip"
ditto "$app" "$tmp/dmg/Mackl.app"
ln -s /Applications "$tmp/dmg/Applications"
hdiutil create -volname "Mackl $version" -srcfolder "$tmp/dmg" -ov -format UDZO "$dmg" >/dev/null
printf '{"version":"%s","zip":"%s","sha256":"%s","size":%s,"minimumSystemVersion":"%s"}' "$version" "$zip" \
  "$(shasum -a 256 "$out/$zip" | cut -d' ' -f1)" "$(stat -f %z "$out/$zip")" \
  "$(plist 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist")" >"$out/update.json"
swift "$script_dir/sign-update.swift" "$out/update.json" "$key_dir/update-private.key" >/dev/null

# Check the DMG, then let the app inside it update itself from these files with the updater's own code.
mounted="$(hdiutil attach -readonly -nobrowse "$dmg" | awk -F '\t' '$NF ~ /^\/Volumes\// {print $NF; exit}')"
[[ -n "$mounted" && -d "$mounted/Mackl.app" && -L "$mounted/Applications" ]] || fail "the DMG is incomplete"
codesign --verify --deep --strict -R="certificate leaf = H\"$identity\"" "$mounted/Mackl.app"
mkdir "$tmp/home" "$tmp/app"
ditto "$mounted/Mackl.app" "$tmp/app/Mackl.app"
port="${MACKL_RELEASE_PORT:-47896}"
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$out" >/dev/null 2>&1 &
server=$!
for _ in {1..50}; do curl -m 1 -fsS "http://127.0.0.1:$port/update.json" >/dev/null 2>&1 && break; sleep 0.1; done
checked="$(MACKL_HOME="$tmp/home" MACKL_UPDATE_RUN=install MACKL_UPDATE_VERSION=0.0.0 \
  MACKL_UPDATE_BASE_URL="http://127.0.0.1:$port/" "$tmp/app/Mackl.app/Contents/MacOS/Mackl" | tail -1)" || true
[[ "$checked" == "installed $version" ]] || fail "the updater refuses this release: $checked"

echo "updater accepts it: $checked"
(cd "$out" && shasum -a 256 ./*)

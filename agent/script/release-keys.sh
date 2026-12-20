#!/usr/bin/env bash
# Creates, once, the two keys every Mackl release is signed with. Back up the whole folder:
# losing the certificate resets everyone's permissions once, losing update-private.key ends in-app updates.
set -euo pipefail
umask 077
script_dir="$(cd "$(dirname "$0")" && pwd)"
dir="${MACKL_RELEASE_DIR:-$HOME/Library/Application Support/Mackl Release}"
name="Mackl Release Signing"
openssl=/usr/bin/openssl # LibreSSL: `security import` cannot read OpenSSL 3's default .p12
[[ ! -e "$dir" ]] || { echo "refusing to overwrite $dir" >&2; exit 1; }
mkdir -p "$dir"
keychain="$dir/release.keychain-db"

done=0
searchlist=()
while IFS= read -r path; do searchlist+=("$path"); done < <(security list-keychains -d user | sed -n 's/^ *"\(.*\)"$/\1/p')
((${#searchlist[@]})) || { echo "the keychain search list is empty" >&2; rmdir "$dir"; exit 1; }
cleanup() {
  # create-keychain may add the new keychain to the search list.
  security list-keychains -d user -s "${searchlist[@]}"
  if [[ "$done" != 1 ]]; then
    security delete-keychain "$keychain" 2>/dev/null || true
    rm -rf "$dir"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

"$openssl" rand -hex 32 | tr -d '\n' >"$dir/password"
password="$(<"$dir/password")"
"$openssl" req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 7300 -subj "/CN=$name" \
  -addext basicConstraints=critical,CA:false -addext keyUsage=critical,digitalSignature \
  -addext extendedKeyUsage=critical,codeSigning \
  -keyout "$dir/signing.key" -out "$dir/signing.crt" 2>/dev/null
"$openssl" pkcs12 -export -name "$name" -inkey "$dir/signing.key" -in "$dir/signing.crt" \
  -passout "file:$dir/password" -out "$dir/signing.p12"
rm "$dir/signing.key"
"$openssl" rand -base64 32 >"$dir/update-private.key"

security create-keychain -p "$password" "$keychain"
security set-keychain-settings "$keychain"
security import "$dir/signing.p12" -f pkcs12 -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null
# Without this, codesign opens a password dialog.
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
security lock-keychain "$keychain"

echo "public key: $(swift "$script_dir/update-public-key.swift" "$dir/update-private.key")"
echo "certificate SHA-1: $("$openssl" x509 -in "$dir/signing.crt" -fingerprint -sha1 -noout | sed 's/.*=//; s/://g')"
done=1

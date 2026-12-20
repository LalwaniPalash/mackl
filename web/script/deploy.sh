#!/usr/bin/env bash
# Publishes web/dist to https://mackl.palashlalwani.com. Run from web/.
set -euo pipefail
local="../deploy/wrangler.local.jsonc"
if [[ ! -f "$local" ]]; then
  echo "copy deploy/wrangler.local.jsonc.example"
  exit 1
fi
domain="${MACKL_DEPLOY_URL:-$(sed -n 's/.*"pattern"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/https:\/\/\1/p' "$local" | head -1)}"
if [[ -z "$domain" ]]; then
  echo "could not read deploy route domain"
  exit 1
fi
if [[ "${MACKL_DEPLOY_DRY:-0}" == 1 ]]; then
  printf 'would deploy with %s\nwould check %s\n' "$local" "$domain"
  exit 0
fi
npm run build
npx wrangler deploy --config "$local"
for path in /package.json /dev/mac-screen.png /probe.html; do
  code="$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "$domain$path")"
  if [ "$code" != 404 ]; then echo "FAIL $path is public ($code)"; exit 1; fi
done
csp="$(curl -sS -m 10 -I "$domain/" | sed -n 's/^content-security-policy:[[:space:]]*//Ip' | tr -d '\r')"
[[ "$csp" == *"default-src 'self'"* ]] || { echo "FAIL CSP header missing"; exit 1; }
echo "deploy ok: private paths return 404"

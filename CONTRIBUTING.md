# Contributing to Mackl

## Before you open a PR

- Open an issue first for anything beyond a typo.
- These must pass: `cd agent && ./script/quality_gate.sh` and `cd web && npx tsc -b && npx vitest run && npm run build`.
- For anything touching input, the stream or pairing, run the matching script in `tasks/harness/` against a
  test agent (it never touches your real screen or input):
  `MACKL_HOME=$(mktemp -d) MACKL_FAKE_CAPTURE=1 MACKL_DRY_INPUT=1 MACKL_PORT=47811 MACKL_WEB_DIR=../web/dist agent/build/Build/Products/Debug/Mackl.app/Contents/MacOS/Mackl`
  then `cd web && node ../tasks/harness/<script>.mjs 47811 <that MACKL_HOME>`.

## Getting started

```bash
git clone https://github.com/LalwaniPalash/mackl && cd mackl
cd web && npm ci && npm run build && cd ..
agent/script/install.sh --from-source
```

Signing: source builds are ad-hoc signed unless you set a certificate, and then macOS forgets Screen Recording and Accessibility on every
rebuild. To sign with your own certificate, copy `agent/Config/Signing.local.xcconfig.example` to `Signing.local.xcconfig` (git ignores it) and
fill it in. For changes to the updater, build Debug and run `python3 tasks/harness/update.py`.

## What's welcome

- Bug reports with steps, the phone model and iOS version, and the last lines of `~/Library/Logs/Mackl/agent.log`
- Fixes for phone input and keyboard quirks
- Tests for untested paths

## What's not

- Anything that exposes the agent beyond the tailnet (relays, port forwarding, Funnel) by default
- New dependencies for what a few lines can do
- Accounts, telemetry or analytics

## Commit messages

`<type>: <description>`: feat, fix, refactor, docs, test, chore, perf, ci.

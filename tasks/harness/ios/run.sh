#!/bin/zsh
# Real iOS keyboard test: taps through Keyboard and Terminal, saves screenshots. Read them; "esc" in STATE lines
# only proves the key exists, not that it is visible.
# usage: run.sh <slim simulator udid> <web dist> <out prefix> <home 0|1>   (home 1 = add to Home Screen, run as an app)
set -e -o pipefail; here=${0:a:h}; udid=$1; web=${2:a}; out=${3:a}; tmp=$(mktemp -d); cp -R $here/App $here/UI $here/project.yml $tmp; cd $tmp
xcodegen generate -q
xcrun simctl uninstall $udid test.kb.ui.xctrunner 2>/dev/null || true # or an old copy of the test keeps running
xcodebuild build-for-testing -project KB.xcodeproj -scheme KB -destination id=$udid -derivedDataPath dd -quiet
MACKL_HOME=$tmp/home MACKL_FAKE_CAPTURE=1 MACKL_DRY_INPUT=1 MACKL_PORT=47892 MACKL_WEB_DIR=$web \
  $here/../../../agent/build/Build/Products/Debug/Mackl.app/Contents/MacOS/Mackl >/dev/null 2>&1 & agent=$!
trap "kill $agent; tmux -S $tmp/home/tmux.sock kill-server 2>/dev/null" EXIT; sleep 3
for app in com.apple.mobilesafari com.apple.webapp; do xcrun simctl terminate $udid $app 2>/dev/null || true; done
xcrun simctl openurl $udid "http://127.0.0.1:47892/#t=$(cat $tmp/home/token)"; sleep 4
TEST_RUNNER_OUT=$out TEST_RUNNER_HOME_APP=$4 xcodebuild test-without-building -project KB.xcodeproj -scheme KB \
  -destination id=$udid -derivedDataPath dd 2>&1 | grep -E "STATE|error:|Test Case.*(passed|failed)"

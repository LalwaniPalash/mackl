#!/usr/bin/env bash
set -u

script_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repository_directory="$(cd "${script_directory}/.." && pwd)"
output_directory="${1:-${repository_directory}/.build/quality}"
mkdir -p "$output_directory"
cd "$repository_directory" || exit 1

failed=0
incomplete=0
record_result() {
  printf '%-22s %-8s %s\n' "$1" "$2" "$3"
  [[ "$2" == failed ]] && failed=1
  [[ "$2" == notRun ]] && incomplete=1
}
run_check() {
  local id="$1" summary="$2"
  shift 2
  if "$@" >"$output_directory/$id.log" 2>&1; then
    record_result "$id" passed "$summary"
  else
    record_result "$id" failed "$summary; see $id.log"
  fi
}

printf 'Mackl quality gate\nArtifacts: %s\n\n' "$output_directory"
run_check whitespace "No whitespace errors" git diff --check
run_check format "Swift format lint passes" swift format lint --recursive Sources Tests
run_check xcodegen "Xcode project generates" xcodegen generate
run_check build "Signed Debug build succeeds" xcodebuild -project Mackl.xcodeproj -scheme Mackl -configuration Debug -derivedDataPath build build
run_check tests "Unit tests pass" xcodebuild -project Mackl.xcodeproj -scheme Mackl -configuration Debug -derivedDataPath build test
run_check smoke "Switch-enabled HTTP and WebSocket smoke passes" "$script_directory/run_smoke.sh"
run_check push "Authenticated notify endpoint and push validation pass" "$script_directory/push_gate.sh"

printf '\n'
if ((failed)); then
  printf 'RESULT: failed\n'
  exit 1
elif ((incomplete)); then
  printf 'RESULT: incomplete\n'
  exit 2
else
  printf 'RESULT: passed\n'
fi

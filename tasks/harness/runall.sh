#!/bin/zsh
# usage: runall.sh <worktree>  -- every harness on fresh dry agents
wt=$1; bin=$wt/agent/build/Build/Products/Debug/Mackl.app/Contents/MacOS/Mackl
pids=(); homes=()
start() { # port home
  MACKL_HOME=$2 MACKL_FAKE_CAPTURE=1 MACKL_DRY_INPUT=1 MACKL_PORT=$1 MACKL_WEB_DIR=$wt/web/dist \
  MACKL_APP_ORIGINS="http://127.0.0.1:47892,http://127.0.0.1:47893" MACKL_PUSH_DRY=1 $bin >/dev/null 2>&1 &
  last=$!; pids+=$last; homes+=$2
  for i in {1..50}; do curl -m 1 -sf http://127.0.0.1:$1/healthz >/dev/null && break; sleep 0.2; done
}
stopall() { for p in $pids; do kill $p 2>/dev/null; wait $p 2>/dev/null; done; pids=()
  for d in $homes; do tmux -S $d/tmux.sock kill-server 2>/dev/null; done; homes=() } # the terminal's tmux outlives the agent
cd $wt/web; fail=0
for h in add-link clip dictation e2e files gestures paused push quick resume rotate-landscape rotate scan session-owner sheet-scroll sound term video-only window; do
  case $h in add-link) two=1;; *) two=0;; esac
  a=$(mktemp -d); start 47892 $a
  if [[ $two == 1 ]]; then b=$(mktemp -d); start 47893 $b; out=$(node ../tasks/harness/$h.mjs 47892 $a 47893 $b 2>&1); rc=$?
  else out=$(node ../tasks/harness/$h.mjs 47892 $a 2>&1); rc=$?; fi
  stopall
  [[ $rc == 0 ]] && echo "OK   $h" || { echo "FAIL $h"; echo "$out" | grep -E "FAIL|Error" | head -5; fail=1; }
done
for h in macs hosted hosted-extra; do
  a=$(mktemp -d); b=$(mktemp -d); start 47892 $a; start 47893 $b; bp=$last
  if [[ $h == hosted-extra ]]; then out=$(node ../tasks/harness/$h.mjs 47892 $a 47893 $b $bp 2>&1); rc=$?
  else out=$(node ../tasks/harness/$h.mjs 47892 $a 47893 $b 2>&1); rc=$?; fi
  stopall
  [[ $rc == 0 ]] && echo "OK   $h" || { echo "FAIL $h"; echo "$out" | grep -E "FAIL|Error" | head -5; fail=1; }
done
a=$(mktemp -d); start 47892 $a; out=$(node ../tasks/harness/sw-push.mjs http://127.0.0.1:47892/ 2>&1); rc=$?; stopall
[[ $rc == 0 ]] && echo "OK   sw-push" || { echo "FAIL sw-push"; echo "$out" | tail -5; fail=1; }
exit $fail

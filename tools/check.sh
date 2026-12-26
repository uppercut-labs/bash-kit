#!/usr/bin/env bash
# Runs ShellCheck and every test. Tests run at the same time. BASHES lists the shells to test with.
set -u
cd "$(dirname "$0")/.." || exit 1
status=0
shellcheck packages/remote-run/remote-run packages/background-job/background-job tools/check.sh || status=1
jobs=()
[ $# -gt 0 ] || set -- packages/*/tests/test.sh
for shell in ${BASHES:-bash}; do
  for test in "$@"; do
    { "$shell" "$test" 2>&1 | sed "s|^|$(basename "${test%/tests/*}"): |"; exit "${PIPESTATUS[0]}"; } &
    jobs+=($!)
  done
done
for job in "${jobs[@]}"; do wait "$job" || status=1; done
exit "$status"

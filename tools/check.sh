#!/usr/bin/env bash
# Runs ShellCheck and every test. Tests run at the same time. BASHES lists the shells to test with.
set -u
cd "$(dirname "$0")/.." || exit 1
status=0
scripts=(tools/check.sh tools/harness.sh)
for package in packages/*/; do
  name=$(basename "$package")
  # A script that is sourced keeps its .sh.
  for script in "$package$name" "$package$name.sh"; do [ ! -e "$script" ] || scripts+=("$script"); done
done
shellcheck "${scripts[@]}" || status=1
jobs=()
[ $# -gt 0 ] || set -- packages/*/tests/test.sh tools/tests/test.sh
for shell in ${BASHES:-bash}; do
  for test in "$@"; do
    { "$shell" "$test" 2>&1 | sed "s|^|$(basename "${test%/tests/*}"): |"; exit "${PIPESTATUS[0]}"; } &
    jobs+=($!)
  done
done
for job in "${jobs[@]}"; do wait "$job" || status=1; done
exit "$status"

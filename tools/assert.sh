# shellcheck shell=bash
# Sourced by the tests. run captures a command's status, out and err; is and has check them.
scratch=$(mktemp -d "${TMPDIR:-/tmp}/bash-kit-test.XXXXXX") || exit 1
trap 'rm -rf "$scratch"' EXIT
failures=0 checks=0
run() { "$@" > "$scratch/out" 2> "$scratch/err"; status=$?; out=$(cat "$scratch/out"); err=$(cat "$scratch/err"); }
is() {
  checks=$((checks + 1))
  [ "$2" = "$3" ] || { failures=$((failures + 1)); printf 'FAIL %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"; }
}
has() { case $3 in *"$2"*) is "$1" x x ;; *) is "$1" "...$2..." "$3" ;; esac; }
finish() { printf '%s checks, %s failed (bash %s)\n' "$checks" "$failures" "$BASH_VERSION"; [ "$failures" -eq 0 ]; }

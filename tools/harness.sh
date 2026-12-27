# shellcheck shell=bash
# Sourced by the tests that run each case in a folder of its own.
#
# tests/test.sh sources this, defines functions named test_*, and ends with `run_tests "$@"`. With names it runs only
# those tests. Each test runs in a subshell and in an empty folder of its own, which is removed afterwards.
# Exit 0: at least one test passed and none failed. Exit 1: a test failed, or none passed.

HARNESS_DIR="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"
export PACKAGE_DIR="${HARNESS_DIR%/tests}"
# Every `bash` in a test, and in a script that a test runs, is the Bash that runs the tests.
HARNESS_BIN="$(mktemp -d "${TMPDIR:-/tmp}/bash.XXXXXX")" || exit 1
trap 'rm -rf -- "${HARNESS_BIN:?}"' EXIT
ln -s "$BASH" "$HARNESS_BIN/bash"
export PATH="$HARNESS_BIN:$PATH"
out="" err="" code=0 # what `capture` leaves for the test to read

# Ends the test.
fail() {
  printf '    %s\n' "$1" >&2
  exit 1
}

# Ends the test without counting it as passed.
skip() {
  printf '%s\n' "$1" >&3
  exit 77
}

# equal ACTUAL EXPECTED WHAT
equal() {
  [[ "$1" == "$2" ]] || fail "$3: expected [$2], got [$1]"
}

# contains TEXT PART WHAT
contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: expected to find [$2] in [$1]"
}

# lacks TEXT PART WHAT
lacks() {
  [[ "$1" != *"$2"* ]] || fail "$3: did not expect [$2] in [$1]"
}

# Runs a command and puts its standard output, error output and exit code in $out, $err and $code.
# shellcheck disable=SC2034  # the tests read them
capture() {
  code=0
  "$@" >"$TEST_DIR/.out" 2>"$TEST_DIR/.err" || code=$?
  out="$(cat "$TEST_DIR/.out")" err="$(cat "$TEST_DIR/.err")"
}

# wait_until SECONDS COMMAND...: true as soon as the command is.
wait_until() {
  local tries=$(($1 * 10))
  shift
  while ! "$@"; do
    tries=$((tries - 1))
    ((tries > 0)) || return 1
    sleep 0.1
  done
}

# with_signals COMMAND...: takes the place of this shell and runs COMMAND with INT and HUP as a terminal would give them.
# What runs in the background, as these tests may, starts with them ignored, and Bash cannot undo that.
with_signals() {
  # shellcheck disable=SC2016
  exec perl -e '$SIG{INT} = $SIG{HUP} = "DEFAULT"; exec @ARGV' "$@"
}

# Ends a test that uses with_signals when that cannot work here.
need_signals() { command -v perl >/dev/null || skip "needs perl to undo that signals are ignored"; }

# The version that the README's install command names.
readme_version() { sed -n 's/.*bash-kit\/[a-z-]*@\([0-9.]*\)\/.*/\1/p' "$PACKAGE_DIR/README.md" | head -n 1; }

run_tests() {
  local name result reason passed=0 failed=0 skipped=0
  echo "bash $BASH_VERSION on $(uname -sm)"
  [[ $# -gt 0 ]] || while IFS= read -r name; do set -- "$@" "$name"; done < <(compgen -A function test_)
  for name in "$@"; do
    # Two steps: `cd ""` stays where it is and succeeds, and this folder is removed afterwards.
    TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/test.XXXXXX")" || exit 1
    TEST_DIR="$(cd "$TEST_DIR" && pwd -P)" || exit 1
    export TEST_DIR
    result=0
    (cd "$TEST_DIR" && "$name") 3>"$TEST_DIR/.skip" || result=$?
    reason="$(cat "$TEST_DIR/.skip")"
    rm -rf -- "$TEST_DIR"
    case "$result" in
      0) passed=$((passed + 1)); echo "ok    $name" ;;
      77) skipped=$((skipped + 1)); echo "skip  $name: $reason" ;;
      *) failed=$((failed + 1)); echo "FAIL  $name" ;;
    esac
  done
  echo "$passed passed, $failed failed, $skipped skipped"
  ((failed == 0 && passed > 0))
}

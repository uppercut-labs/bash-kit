#!/usr/bin/env bash
# Tests for step-runner.sh. Run from the package folder: bash tests/test.sh [test_name...]
# shellcheck source-path=SCRIPTDIR
set -uo pipefail
# shellcheck source=../../../tools/harness.sh
. "$(dirname "$0")/../../../tools/harness.sh"

# checks: writes check.sh, which sources the runner and goes on with the text on stdin, and runs it. Its logs go to tmp.
checks() {
  mkdir -p tmp
  { printf '#!/usr/bin/env bash\nset -euo pipefail\n. "%s/step-runner.sh"\n' "$PACKAGE_DIR"; cat; } >check.sh
  capture env TMPDIR="$TEST_DIR/tmp" bash check.sh
}

# The table at the end, the same on every run: each step's seconds and the total become Ns.
table() {
  awk '/^$/ { text = ""; next } { text = text $0 "\n" } END { printf "%s", text }' <<<"$out" |
    sed -E 's/^(pass|FAIL|skip)( +)[0-9]+s /\1\2Ns /; s/ in [0-9]+s$/ in Ns/'
}

test_a_failure_does_not_stop_the_rest() {
  checks <<'END'
steps_begin
step "one" -- true
step "two" -- sh -c 'echo why it broke; exit 7'
step "three" -- true
steps_end
echo "not reached with set -e"
END
  equal "$code" 1 "the exit code"
  equal "$(table | sed '$d')" "pass     Ns  one
FAIL     Ns  two: exit 7
pass     Ns  three
2 passed, 1 failed, 0 skipped in Ns" "the table"
  contains "$out" "FAIL  two (0s): exit 7
    why it broke" "the failed step's output"
  contains "$(table)" "logs: $TEST_DIR/tmp/steps." "the last line"
}

test_all_passed_leaves_nothing_behind() {
  checks <<'END'
steps_begin
step "quiet" -- echo the output of a passed step
steps_end
END
  equal "$code/$err" "0/" "the exit code"
  lacks "$out" "the output of a passed step" "the report"
  lacks "$out" "logs:" "the report"
  equal "$(find tmp -mindepth 1)" "" "files left"
}

test_nothing_checked_is_not_a_pass() {
  checks <<<$'steps_begin\nsteps_end'
  equal "$code" 1 "no steps"
  contains "$out" "Nothing was checked" "no steps"
  checks <<<$'steps_begin\nstep_skip "gui" "no display"\nsteps_end'
  equal "$code" 1 "only skipped steps"
  contains "$(table)" "skip         gui: no display
0 passed, 0 failed, 1 skipped" "only skipped steps"
}

test_a_script_that_stops_early_is_not_a_pass() {
  checks <<<$'steps_begin\nstep "one" -- true\nexit 0'
  equal "$code" 1 "exit 0 before steps_end"
  contains "$err" "ended before steps_end" "the message"
  checks <<<$'steps_begin\nexit 9'
  equal "$code" 9 "another exit code"
}

test_a_function_stays_in_its_subshell_and_stops_at_its_first_error() {
  checks <<'END'
where="outside"
leaves() { where="inside"; cd /; exit 3; }
breaks() { false; echo "went on after an error"; }
steps_begin --logs logs
step "leaves" --expect 3 -- leaves
step "breaks" -- breaks
echo "$where $PWD"
steps_end
END
  equal "$code" 1 "the exit code"
  contains "$out" "outside $TEST_DIR
" "the script's own state"
  contains "$(table)" "pass     Ns  leaves
FAIL     Ns  breaks: exit 1" "the table"
  equal "$(cat logs/002-breaks.log)" "" "set -e inside a function"
}

test_a_function_sees_the_scripts_own_variables() {
  checks <<'END'
name=n log=l output=o limit=9 code=c status=s reason=r number=1 after=a started=t
shows() { echo "$name $log $output $limit $code $status $reason $number $after $started"; }
steps_begin --logs logs
step "here" -- shows
step_bg "beside" --limit 1m -- shows
steps_end
END
  equal "$(cat logs/001-here.log logs/002-beside.log)" "n l o 9 c s r 1 a t
n l o 9 c s r 1 a t" "the variables"
}

test_expected_failures_and_output() {
  checks <<'END'
steps_begin
step "refuses" --expect fail --output 'not (found|here)' -- sh -c 'echo "disc not here" >&2; exit 4'
step "wrong code" --expect 4 -- sh -c 'exit 5'
step "should fail" --expect fail -- true
step "silent" --output '^ok' -- echo "not ok"
steps_end
END
  equal "$(table | sed '$d')" "pass     Ns  refuses
FAIL     Ns  wrong code: exit 5, expected 4
FAIL     Ns  should fail: exit 0, but it should fail
FAIL     Ns  silent: its output does not match ^ok
1 passed, 3 failed, 0 skipped in Ns" "the table"
}

test_after_and_needs_skip_with_a_reason() {
  checks <<'END'
steps_begin
step_bg "build" -- sh -c 'sleep 1; exit 1'
step "tests" --after "build" -- touch ran
step "report" --after "tests" -- touch ran
step "lint" --needs no-such-tool -- touch ran
step_bg "docs" -- sleep 1
step "links" --after "docs" --needs sh -- true
steps_end
END
  equal "$code" 1 "the exit code"
  equal "$(table | sed '$d')" "FAIL     Ns  build: exit 1
skip         tests: needs build, which failed
skip         report: needs tests, which was skipped
skip         lint: no-such-tool is not installed
pass     Ns  docs
pass     Ns  links
2 passed, 1 failed, 3 skipped in Ns" "the table"
  [[ ! -e ran ]] || fail "a skipped step ran"
}

test_steps_run_beside_each_other() {
  # Each waits for the other's file, so one at a time they would never end.
  checks <<'END'
meet() { : >"$1"; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ ! -e "$2" ]] || return 0; sleep 0.2; done; return 1; }
steps_begin
step_bg "left" -- meet a b
step_bg "right" -- meet b a
steps_end
END
  equal "$code" 0 "two steps that need each other"
}

test_jobs_limits_how_many_run_at_once() {
  checks <<'END'
busy() { mkdir "busy.$1"; ls -d busy.* | wc -l >>counts; sleep 0.4; rmdir "busy.$1"; }
steps_begin --jobs 2
for i in 1 2 3 4 5; do step_bg "job $i" -- busy "$i"; done
steps_end
END
  equal "$code" 0 "the exit code"
  equal "$(tr -d ' ' <counts | sort -n | tail -1)" 2 "most at once"
}

test_limit_stops_what_the_step_started() {
  local started=$SECONDS
  checks <<'END'
steps_begin
step "hangs" --limit 1s -- sh -c 'sleep 61 & echo $! >child; wait'
step "in time" --limit 1m -- true
steps_end
END
  equal "$code" 1 "the exit code"
  contains "$(table)" "hangs: stopped at its limit of 1s" "the table"
  contains "$(table)" "pass     Ns  in time" "the table"
  ((SECONDS - started < 5)) || fail "its child was only ended by KILL"
  wait_until 3 gone "$(cat child)" || fail "the step's own child still runs"
}

gone() { ! kill -0 "$1" 2>/dev/null; }

# Stands in for a process that became root: the runner's own kill refuses the one that the file "root" names, alone or in
# its group, as the system does. ps shows it as before.
refuse_signals() {
  # shellcheck disable=SC2329  # the script calls it
  kill() {
    local refused target="${!#}" pid sent=1
    refused="$(cat "$REFUSED" 2>/dev/null)"
    [[ "$target" != "$refused" ]] || return 1
    [[ "$target" == -* ]] || { builtin kill "$@"; return; }
    for pid in $(ps -A -o pid=,pgid= | awk -v group="${target#-}" '$2 == group { print $1 }'); do
      [[ "$pid" == "$refused" ]] || { builtin kill "$1" "$pid" 2>/dev/null && sent=0; }
    done
    return "$sent"
  }
  export REFUSED="$TEST_DIR/root"
  export -f kill
}

test_a_limit_ends_the_step_of_a_command_that_became_root() {
  local command
  ps -A -o pid=,pgid= >/dev/null 2>&1 || skip "needs a ps that takes -A"
  # The command itself, and something that it waits for.
  for command in 'echo $$ >root; exec sleep 12' 'sh -c "echo \$\$ >root; exec sleep 12"; true'; do
    rm -f root
    refuse_signals
    checks <<END
steps_begin --json out.json
step "as root" --limit 1s -- sh -c '$command'
step "the next" -- true
steps_end
END
    unset -f kill
    equal "$code" 1 "the exit code"
    contains "$(table)" "as root: passed its limit of 1s and could not be stopped: process $(cat root) still runs" "the table"
    contains "$(table)" "pass     Ns  the next" "the table"
    if command -v python3 >/dev/null; then python3 -m json.tool out.json >/dev/null || fail "not JSON"; fi
    kill -KILL "$(cat root)" || fail "it had ended, so this tested nothing"
  done
}

test_stopping_the_script_stops_its_steps() {
  local pid
  cat >check.sh <<END
. "$PACKAGE_DIR/step-runner.sh"
steps_begin --logs logs
step_bg "beside" -- sh -c 'echo \$\$ >beside; sleep 62'
step "here" -- sh -c 'echo \$\$ >here; sleep 62'
steps_end
END
  bash check.sh >report 2>&1 &
  pid=$!
  wait_until 5 test -s beside -a -s here || fail "the steps did not start"
  kill -TERM "$pid"
  code=0
  wait "$pid" 2>/dev/null || code=$?
  ((code != 0)) || fail "a stopped script exited with 0"
  wait_until 3 gone "$(cat here)" || fail "the step in front still runs"
  wait_until 3 gone "$(cat beside)" || fail "the step beside it still runs"
}

test_the_scripts_own_trap_still_runs() {
  checks <<'END'
trap 'echo "own trap: $?"' EXIT
steps_begin
step "one" -- false
steps_end || exit 5
END
  equal "$code" 5 "the exit code"
  contains "$out" "own trap: 5" "the script's own trap"
}

test_logs_folder_is_reused() {
  mkdir logs
  : >logs/notes.txt
  : >logs/009-old.log
  checks <<<$'steps_begin --logs logs\nstep "unit tests/fast" -- echo hello\nsteps_end'
  equal "$(cd logs && echo *)" "001-unit-tests-fast.log 001.result notes.txt" "the folder"
  equal "$(cat logs/001-unit-tests-fast.log)" "hello" "the log"
}

test_an_exit_code_with_a_leading_zero_is_still_checked() {
  checks <<'END'
steps_begin
step "eight" --expect 08 -- sh -c 'exit 8'
step "not eight" --expect 08 -- true
steps_end
END
  equal "$code/$err" "1/" "the exit code"
  contains "$(table)" "pass     Ns  eight
FAIL     Ns  not eight: exit 0, expected 8" "the table"
}

test_a_run_that_ends_early_leaves_no_older_results() {
  echo '{"ok": true}' >out.json
  checks <<<$'steps_begin --json out.json\nexit 0'
  equal "$code" 1 "the exit code"
  [[ ! -e out.json ]] || fail "the results of the run before are still there"
}

test_json() {
  checks <<'END'
steps_begin --json out.json
step 'say "hi" \ to	tabs' -- true
step "no" -- sh -c 'exit 2'
step_skip "later" "not today"
steps_end
END
  equal "$(sed -E 's/"seconds": [0-9]+/"seconds": N/g; s/"logs": "[^"]+"/"logs": "DIR"/' out.json)" \
    '{"ok": false, "passed": 1, "failed": 1, "skipped": 1, "seconds": N, "logs": "DIR", "steps": [
  {"name": "say \"hi\" \\ to\ttabs", "status": "pass", "exit": 0, "seconds": N, "reason": ""},
  {"name": "no", "status": "fail", "exit": 2, "seconds": N, "reason": "exit 2"},
  {"name": "later", "status": "skip", "exit": null, "seconds": N, "reason": "not today"}
]}' "the JSON"
  if command -v python3 >/dev/null; then python3 -m json.tool out.json >/dev/null || fail "not JSON"; fi
  checks <<<$'steps_begin --json out.json\nstep "one" -- true\nsteps_end'
  contains "$(cat out.json)" '{"ok": true, "passed": 1,' "the JSON of a pass"
}

test_wrong_use_exits_with_2() {
  local line
  while IFS= read -r line; do
    checks <<<"$line"
    equal "$code" 2 "$line"
    contains "$err" "step-runner: " "$line"
  done <<'END'
step "one" -- true
steps_begin --jobs many
steps_begin --colour red
steps_begin; steps_begin
steps_begin; step
steps_begin; step "one" true
steps_begin; step "one" --
steps_begin; step "one" --limit soon -- true
steps_begin; step "one" --expect maybe -- true
steps_begin; step "one" --after "two" -- true
steps_begin; step "one" --after -- true
steps_begin; step_skip "one"
END
}

test_version_matches_the_package() {
  local version
  version="$(readme_version)"
  contains "$(head -2 "$PACKAGE_DIR/step-runner.sh")" "step-runner.sh $version:" "the version line"
}

run_tests "$@"

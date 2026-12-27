#!/usr/bin/env bash
# Tests for run-limited. Run from the package folder: bash tests/test.sh [test_name...]
# shellcheck source-path=SCRIPTDIR
set -uo pipefail
# shellcheck source=../../../tools/harness.sh
. "$(dirname "$0")/../../../tools/harness.sh"

LC_ALL=C ps -A -o pid=,ppid=,pgid=,rss=,stat=,lstart= >/dev/null 2>&1 ||
  { echo "these tests need a ps that takes -A and lstart (in Alpine: apk add procps)" >&2; exit 3; }

limited() { capture bash "$PACKAGE_DIR/run-limited" "$@"; }

# True for a process that has ended, also when nobody has collected its exit code yet.
gone() { case "$(ps -o stat= -p "$1")" in "" | Z*) ;; *) return 1 ;; esac; }

field() { sed -n "s/^$1=//p" report; }

test_a_command_within_its_limits_is_not_touched() {
  local started=$SECONDS
  limited --time 30s --memory 1G --report report -- sh -c 'echo "out $1"; echo err >&2; exit 9' sh "two words"
  equal "$code/$out/$err" "9/out two words/err" "the command"
  equal "$(field exit) $(field stopped)" "9 none" "the report"
  ((SECONDS - started < 5)) || fail "a short command was kept waiting"
  capture bash -c 'echo piped in | bash "$0" --time 30s cat' "$PACKAGE_DIR/run-limited"
  equal "$out" "piped in" "standard input"
}

test_the_time_limit_reaches_everything_it_started() {
  # A child, and a grandchild whose parent has gone.
  cat >job.sh <<'END'
sleep 61 & echo $! >child
sh -c 'sleep 62 & echo $! >orphan'
sleep 63
END
  limited --time 1s --report report -- sh job.sh
  equal "$code" 124 "the exit code"
  equal "$err" "run-limited: over its limit of 1s; stopped: sh job.sh" "the message"
  equal "$(field stopped)" "time" "the report"
  gone "$(cat child)" || fail "its child still runs"
  gone "$(cat orphan)" || fail "its orphan still runs"
}

test_the_limit_reaches_a_session_of_its_own() {
  command -v setsid >/dev/null || command -v perl >/dev/null || skip "needs setsid or perl"
  # The process leaves the group, and the parent it had goes before the limit is reached.
  cat >leave.sh <<'END'
if command -v setsid >/dev/null; then setsid sleep 64 & else perl -MPOSIX -e 'setsid(); exec @ARGV' sleep 64 & fi
echo $! >daemon
sleep 1
END
  limited --time 3s --memory 1G -- sh -c 'sh leave.sh; sleep 65'
  equal "$code" 124 "the exit code"
  gone "$(cat daemon)" || fail "the process in its own session still runs"
}

test_a_start_time_may_move_by_a_second() {
  local start
  sleep 60 &
  eval "$(sed -n '/^tree_of() {/,/^}/p' "$PACKAGE_DIR/run-limited")"
  tree_of $! /dev/null | grep "^$!" >known
  start="$(cut -f 3 known)"
  # shellcheck disable=SC2317,SC2329
  # As Linux shows it before and after its clock is corrected.
  ps() { command ps "$@" | awk '{ split($9, t, ":"); s = t[1] * 3600 + t[2] * 60 + t[3] + shift
    $9 = sprintf("%02d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60); print }' shift="$shift"; }
  case "$start" in *' 00:00:0'* | *' 23:59:5'*) kill $!; skip "it is midnight" ;; esac
  shift=1; equal "$(tree_of "" known | cut -f 1)" $! "one second later"
  shift=-1; equal "$(tree_of "" known | cut -f 1)" $! "one second earlier"
  shift=3; equal "$(tree_of "" known | cut -f 1)" "" "three seconds later, so another process"
  kill $!
}

test_what_a_finished_command_left_running_stays() {
  limited --time 30s -- sh -c 'sleep 5 >/dev/null 2>&1 & echo $! >left'
  equal "$code" 0 "the exit code"
  kill "$(cat left)" 2>/dev/null || fail "a finished command's process was stopped"
}

test_a_command_that_ignores_term_is_killed() {
  local started=$SECONDS
  limited --time 1s --grace 1s -- sh -c 'trap "" TERM; echo $$ >stubborn; while :; do sleep 0.2; done'
  equal "$code" 124 "the exit code"
  gone "$(cat stubborn)" || fail "it still runs"
  ((SECONDS - started < 15)) || fail "it took $((SECONDS - started))s"
}

# Stands in for a process that became root: the script's own kill refuses the one that the file "root" names, as the
# system does. ps shows it as before.
refuse_signals() {
  # shellcheck disable=SC2329  # the script calls it
  kill() {
    if [ -s "$REFUSED" ] && [ "${!#}" = "$(cat "$REFUSED")" ]; then
      echo "kill: (${!#}) - Operation not permitted" >&2
      return 1
    fi
    builtin kill "$@"
  }
  export REFUSED="$TEST_DIR/root"
  export -f kill
}

test_a_command_that_becomes_root_does_not_run_on_unseen() {
  local started=$SECONDS
  refuse_signals
  limited --time 1s --grace 1s --report report -- sh -c 'echo $$ >root; exec sleep 40'
  unset -f kill
  equal "$code/$(field stopped)" "124/time" "the exit code"
  contains "$(tail -1 <<<"$err")" "run-limited: could not stop $(cat root) of " "the message"
  contains "$(tail -1 <<<"$err")" " (sleep)" "the message"
  ((SECONDS - started < 15)) || fail "it took $((SECONDS - started))s"
  kill -KILL "$(cat root)" || fail "the process had ended, so this tested nothing"
}

test_a_child_that_becomes_root_does_not_hold_it_up() {
  local started=$SECONDS
  refuse_signals
  limited --time 1s --grace 1s -- sh -c 'sh -c "echo \$\$ >root; exec sleep 40"; true'
  unset -f kill
  equal "$code" 124 "the exit code"
  contains "$err" "run-limited: could not stop $(cat root) of " "the message"
  ((SECONDS - started < 15)) || fail "it took $((SECONDS - started))s"
  kill -KILL "$(cat root)" || fail "the process had ended, so this tested nothing"
}

test_a_command_gets_time_to_clean_up() {
  limited --time 1s --grace 10s -- sh -c 'trap "echo cleaned up >after; exit 0" TERM; while :; do sleep 0.2; done'
  equal "$code/$(cat after)" "124/cleaned up" "a command that handles TERM"
}

test_a_paused_command_is_stopped() {
  # It has to be woken to see the TERM, or it would only end by the KILL that comes after --grace.
  limited --time 1s --grace 10s -- sh -c 'trap "echo woke up >after; exit" TERM; kill -STOP $$; sleep 20'
  equal "$code/$(cat after)" "124/woke up" "a paused command"
}

test_the_memory_limit_counts_the_children() {
  command -v python3 >/dev/null || skip "needs python3 to use memory"
  local use='import sys, time; held = bytearray(b"x") * (60 << 20); print("full", flush=True); time.sleep(66)'
  limited --memory 100M --report report -- sh -c 'python3 -c "$1" & python3 -c "$1" & wait' sh "$use"
  equal "$code" 137 "two of 60 MB with a limit of 100 MB"
  contains "$err" "run-limited: over its limit of 100 MB, at " "the message"
  equal "$(field stopped)" "memory" "the report"
  (($(field peak_mb) > 100)) || fail "the peak is $(field peak_mb) MB"
  limited --time 2s --memory 100M --report report -- python3 -c "$use"
  equal "$code" 124 "one of 60 MB with a limit of 100 MB"
  (($(field peak_mb) >= 60 && $(field peak_mb) < 100)) || fail "the peak is $(field peak_mb) MB"
}

test_the_free_memory_limit() {
  limited --min-free 99 --report report -- sleep 67
  equal "$code/$(field stopped)" "137/min-free" "a limit no computer meets"
  contains "$err" "percent of memory is free, under 99" "the message"
  limited --min-free 1 -- true
  equal "$code" 0 "a limit this computer meets"
}

test_the_free_memory_on_a_mac() {
  # /proc/meminfo is only on Linux; on a Mac the number comes from sysctl.
  local body
  body="$(sed -n '/^free_percent() {/,/^}/p' "$PACKAGE_DIR/run-limited" | sed 's|/proc/meminfo|/nowhere|g')"
  # shellcheck disable=SC2329  # free_percent calls it
  sysctl() { [[ "$*" == "-n kern.memorystatus_level" ]] && echo 71; }
  eval "$body"
  equal "$(free_percent)" 71 "sysctl's number"
}

test_stopping_it_stops_the_command() {
  local signal expected pid
  need_signals
  for signal in TERM:143 INT:130 HUP:129; do
    expected="${signal#*:}" signal="${signal%:*}"
    rm -f inner
    # Without job control, Bash starts what goes into the background with Ctrl-C ignored.
    set -m
    (with_signals bash "$PACKAGE_DIR/run-limited" --time 1h --report report -- sh -c 'echo $$ >inner; sleep 68') 2>/dev/null &
    pid=$!
    wait_until 5 test -s inner || fail "the command did not start"
    kill "-$signal" "$pid"
    code=0
    wait "$pid" 2>/dev/null || code=$?
    equal "$code/$(field stopped)" "$expected/signal" "after $signal"
    gone "$(cat inner)" || fail "the command still runs after $signal"
  done
}

test_a_command_cannot_hang_on_the_terminal() {
  command -v python3 >/dev/null || skip "needs python3 to make a terminal"
  # shellcheck disable=SC2016
  capture python3 -c 'import os, pty, sys; sys.exit(os.waitstatus_to_exitcode(pty.spawn(sys.argv[1:], lambda fd: os.read(fd, 1024), lambda fd: b"")))' \
    bash "$PACKAGE_DIR/run-limited" --time 5s -- sh -c 'test -t 1 && cat && echo "read to the end"'
  contains "$code/$out" "0/read to the end" "cat in a terminal"
}

test_the_command_gets_the_callers_environment() {
  # Names that the script could want for itself.
  # shellcheck disable=SC2016
  VERSION=7 COMMAND=c REPORT=r PID=p TREE=t limited --time 9s -- sh -c 'echo "$VERSION $COMMAND $REPORT $PID $TREE"'
  equal "$out" "7 c r p t" "the variables"
}

test_programs_that_cannot_run() {
  limited --time 9s -- ./no-such-program
  equal "$code" 127 "a missing program"
  : >plain
  limited --time 9s -- ./plain
  equal "$code" 126 "a file that is not a program"
}

test_wrong_use_exits_with_125() {
  local arguments
  while IFS= read -r arguments; do
    # shellcheck disable=SC2086
    limited $arguments
    equal "$code" 125 "[$arguments]"
    contains "$err" "run-limited: " "[$arguments]"
  done <<'END'

true
--time 9s
--time 9 true
--time 0s true
--time soon true
--memory 4 true
--memory 4k true
--min-free 100 true
--grace never --time 9s true
--colour red true
--time
END
  limited --time 9s --report no/such/folder -- touch ran
  equal "$code" 125 "a report that cannot be written"
  [[ ! -e ran ]] || fail "the command ran"
}

test_nothing_is_left_in_the_temporary_folder() {
  mkdir tmp
  TMPDIR="$TEST_DIR/tmp" limited --time 1s -- sleep 69
  TMPDIR="$TEST_DIR/tmp" limited --time 9s -- true
  equal "$(ls -A tmp)" "" "files left"
}

test_help_and_version() {
  local version
  version="$(readme_version)"
  limited --version
  equal "$out" "$version" "--version"
  limited --help
  contains "$out" "run-limited $version: " "--help"
  contains "$out" "GNU timeout uses the same" "--help"
}

run_tests "$@"

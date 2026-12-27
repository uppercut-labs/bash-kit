#!/usr/bin/env bash
# Tests for machine-lock. Run from the package folder: bash tests/test.sh [test_name...]
# shellcheck source-path=SCRIPTDIR
set -uo pipefail
# shellcheck source=../../../tools/harness.sh
. "$(dirname "$0")/../../../tools/harness.sh"

command -v flock >/dev/null || command -v perl >/dev/null || { echo "these tests need flock or perl" >&2; exit 3; }
[[ -r /proc/self/stat ]] || LC_ALL=C ps -o lstart= -p $$ >/dev/null 2>&1 || { echo "these tests need a ps that knows lstart" >&2; exit 3; }
unset MACHINE_LOCK_OWNER
LOCK="$PACKAGE_DIR/machine-lock"

lock() {
  export MACHINE_LOCK_HOME="$TEST_DIR/locks"
  bash "$LOCK" "$@"
}

is_held() { lock who "$1" >/dev/null; }
is_free() { ! lock who "$1" >/dev/null; }

waiting() { [[ "$(lock who "$1" | grep -c '^waiting')" -eq "$2" ]]; }

test_run_gives_the_commands_output_and_exit_code() {
  capture lock run desk -- sh -c 'echo "out $1"; echo err >&2; exit 9' sh "two words"
  equal "$code/$out/$err" "9/out two words/err" "the command"
  capture bash -c 'export MACHINE_LOCK_HOME=locks; echo piped in | bash "$0" run desk -- cat' "$LOCK"
  equal "$out" "piped in" "standard input"
  capture lock who desk
  equal "$code/$out" "1/free" "after it"
}

test_the_command_gets_the_callers_environment() {
  # Names that the script could want for itself.
  # shellcheck disable=SC2016
  VERSION=7 NAME=n WAIT=w OWNER=o PID=p capture lock run desk -- sh -c 'echo "$VERSION $NAME $WAIT $OWNER $PID"'
  equal "$out" "7 n w o p" "the variables"
}

# many JOBS SLOTS: starts JOBS jobs at once and prints the most that ran together.
many() {
  local i
  cat >job.sh <<'END'
mkdir "busy.$1"
ls -d busy.* | wc -l >>counts
sleep 0.2
rmdir "busy.$1"
END
  for ((i = 1; i <= $1; i++)); do lock run desk --slots "$2" -- sh job.sh "$i" 2>/dev/null & done
  wait
  equal "$(wc -l <counts | tr -d ' ')" "$1" "jobs that ran"
  tr -d ' ' <counts | sort -n | tail -1
}

test_never_more_than_the_slots() {
  equal "$(many 40 4)" 4 "the most at once, of 40 jobs with 4 slots"
}

test_never_two_with_one_slot() {
  equal "$(many 8 1)" 1 "the most at once, of 8 jobs with 1 slot"
}

test_turns_go_in_the_order_the_callers_came() {
  local i
  lock run desk --owner "the first" -- sh -c 'until [ -e go ]; do sleep 0.1; done' &
  wait_until 5 is_held desk || fail "the first did not start"
  for i in 1 2 3 4 5; do
    lock run desk --owner "number $i" -- sh -c 'echo "$1" >>order' sh "$i" 2>/dev/null &
    wait_until 5 waiting desk "$i" || fail "number $i does not wait"
    sleep 1.35
  done
  capture lock who desk
  contains "$out" "held " "who"
  contains "$out" "the first: sh -c until" "who"
  contains "$out" "number 5: sh -c" "who"
  touch go
  wait
  equal "$(tr '\n' ' ' <order)" "1 2 3 4 5 " "the order"
}

test_wait_gives_up() {
  local started
  lock run desk --owner "an agent" -- sleep 20 &
  wait_until 5 is_held desk || fail "the first did not start"
  started=$SECONDS
  capture lock run desk --wait 0s -- touch ran
  equal "$code" 75 "with --wait 0s"
  ((SECONDS - started <= 1)) || fail "--wait 0s waited"
  contains "$err" "no turn at desk within 0s: an agent has held it for " "the message"
  capture lock acquire desk --for $$ --wait 2s
  equal "$code" 75 "with --wait 2s"
  contains "$err" "waiting for desk, place 1 in the queue: an agent" "the message"
  [[ ! -e ran ]] || fail "the command ran"
  equal "$(ls -A locks/desk.queue)" "" "tickets left"
  kill %1
  wait
}

test_a_killed_holder_is_no_holder() {
  local holder
  lock run desk -- sh -c 'echo $$ >inner; exec sleep 21' &
  wait_until 5 is_held desk || fail "the first did not start"
  holder="$(sed -n 1p locks/desk.1.holder)"
  kill -KILL "$holder"
  wait_until 3 is_free desk || fail "a killed holder is still named"
  kill "$(cat inner)"
  capture lock run desk --wait 0s -- echo mine
  equal "$out" "mine" "the next turn"
}

test_a_killed_waiter_does_not_hold_up_the_queue() {
  local waiter
  lock run desk -- sleep 3 &
  wait_until 5 is_held desk || fail "the first did not start"
  lock run desk -- touch ran 2>/dev/null &
  wait_until 5 waiting desk 1 || fail "the waiter does not wait"
  waiter="$(cat locks/desk.queue/* | sed -n 1p)"
  kill -KILL "$waiter"
  capture lock run desk --wait 20s -- echo mine
  equal "$code/$out" "0/mine" "the one after it"
  [[ ! -e ran ]] || fail "the killed waiter's command ran"
  equal "$(ls -A locks/desk.queue)" "" "tickets left"
}

test_what_the_command_leaves_running_does_not_keep_the_turn() {
  lock run desk -- sh -c 'sleep 22 >/dev/null 2>&1 & echo $! >left'
  capture lock run desk --wait 0s -- echo mine
  kill "$(cat left)" 2>/dev/null || fail "the process it left was stopped"
  equal "$out" "mine" "the next turn"
}

test_a_script_holds_its_turn_until_it_ends() {
  cat >script.sh <<END
export MACHINE_LOCK_HOME="$TEST_DIR/locks"
bash "$LOCK" acquire desk --for \$\$ --owner "a script" || exit 8
echo started >started
until [ -e go ]; do sleep 0.1; done
kill -KILL \$\$
END
  bash script.sh 2>/dev/null &
  wait_until 5 test -s started || fail "no turn"
  capture lock who desk
  contains "$out" "a script: bash script.sh" "who"
  capture lock run desk --wait 0s -- true
  equal "$code" 75 "while the script runs"
  touch go
  capture lock run desk --wait 10s -- echo mine
  equal "$out" "mine" "after the script was killed"
}

test_release_gives_the_turn_back_sooner() {
  sleep 23 &
  capture lock acquire desk --for $!
  equal "$code/$out/$err" "0//" "acquire"
  lock release desk --for $$
  is_held desk || fail "another process gave the turn back"
  lock release desk --for $!
  capture lock run desk --wait 0s -- echo mine
  equal "$out" "mine" "right after release"
  capture lock release desk --for $!
  equal "$code" 0 "release without a turn"
}

test_a_holder_may_ask_again() {
  cat >inner.sh <<END
bash "$LOCK" acquire desk --for \$\$ --wait 0s || exit 7
bash "$LOCK" run desk --wait 0s -- echo inside || exit 6
bash "$LOCK" release desk --for \$\$
END
  cat >outer.sh <<END
export MACHINE_LOCK_HOME="$TEST_DIR/locks"
bash "$LOCK" acquire desk --for \$\$
bash "$LOCK" acquire desk --for \$\$ --wait 0s || exit 9
bash inner.sh || exit
bash "$LOCK" who desk >still
END
  capture bash outer.sh
  equal "$code/$out/$err" "0/inside/" "a script and the one it calls"
  contains "$(cat still)" "held " "after the inner script gave back what it did not have"
  capture lock run desk -- env MACHINE_LOCK_HOME="$TEST_DIR/locks" bash inner.sh
  equal "$code/$out" "0/inside" "inside run"
}

test_stopping_run_stops_the_command_first() {
  local signal
  need_signals
  export MACHINE_LOCK_HOME="$TEST_DIR/locks"
  # Without job control, bash starts what goes into the background with Ctrl-C ignored.
  set -m
  for signal in TERM INT; do
    rm -f inner after
    cat >job.sh <<'END'
trap 'sleep 1; date >after; exit 5' TERM INT
echo $$ >inner
while :; do sleep 0.1; done
END
    (with_signals bash "$LOCK" run desk -- sh job.sh) &
    wait_until 5 test -s inner || fail "the command did not start"
    kill "-$signal" "$(sed -n 1p locks/desk.1.holder)"
    capture lock run desk --wait 10s -- test -s after
    equal "$code" 0 "the next turn began before the command had ended, after $signal"
    code=0
    wait $! || code=$?
    equal "$code" 5 "the exit code after $signal"
  done
}

# Stands in for a process that became root: the script's own kill refuses the one that the file "root" names, as the
# system does, alone or in its group. ps and /proc show it as before.
refuse_signals() {
  # shellcheck disable=SC2329  # the script calls it
  kill() {
    local refused target="${!#}" pid sent=1
    refused="$(cat "$REFUSED" 2>/dev/null)"
    [ "$target" != "$refused" ] || return 1
    case "$target" in
      -*)
        for pid in $(ps -A -o pid=,pgid= | awk -v group="${target#-}" '$2 == group { print $1 }'); do
          [ "$pid" = "$refused" ] || { builtin kill "$1" "$pid" 2>/dev/null && sent=0; }
        done
        return "$sent"
        ;;
      *) builtin kill "$@" ;;
    esac
  }
  export REFUSED="$TEST_DIR/root"
  export -f kill
}

test_a_turn_stays_taken_while_a_root_command_runs() {
  local command
  ps -A -o pid=,pgid= >/dev/null 2>&1 || skip "needs a ps that takes -A"
  # The command itself is root, or something that it waits for.
  for command in 'echo $$ >root; exec sleep 40' 'sh -c "echo \$\$ >root; exec sleep 40"; true'; do
    rm -f root
    refuse_signals
    lock run desk --owner first -- sh -c "$command" 2>said &
    wait_until 5 test -s root || fail "the command did not start"
    unset -f kill
    kill -TERM "$(sed -n 1p locks/desk.1.holder)"
    sleep 3
    capture lock who desk
    contains "$out" "first: " "who"
    capture lock run desk --wait 0s -- touch ran
    equal "$code" 75 "the next turn"
    contains "$(cat said)" "machine-lock: process $(cat root) is another user's" "the message"
    kill -KILL "$(cat root)" || fail "it had ended, so this tested nothing"
    capture lock run desk --wait 10s -- echo mine
    equal "$code/$out" "0/mine" "when it has ended"
    wait
  done
  [ ! -e ran ] || fail "two had the turn"
}

test_acquire_for_a_process_of_another_user() {
  sleep 40 &
  echo $! >root
  refuse_signals
  capture lock acquire desk --for $!
  equal "$code/$out/$err" "0//" "acquire"
  sleep 2.5
  capture lock who desk
  contains "$out" "pid $! " "who"
  capture lock run desk --wait 0s -- true
  equal "$code" 75 "the next turn"
  unset -f kill
  kill $!
  wait $! 2>/dev/null
  wait_until 5 is_free desk || fail "the turn was not given back"
}

test_gap_between_starts() {
  local i first last
  for i in 1 2 3; do lock run desk --slots 3 --gap 2s -- sh -c 'date +%s >>starts; sleep 1' 2>/dev/null & done
  wait
  first="$(sort -n starts | head -1)" last="$(sort -n starts | tail -1)"
  ((last - first >= 4)) || fail "three starts within $((last - first))s"
}

test_names_are_apart() {
  lock run desk -- sleep 2 &
  wait_until 5 is_held desk || fail "the first did not start"
  capture lock run desk2 --wait 0s -- echo mine
  equal "$out" "mine" "another name"
}

# The way it goes on a Mac: no flock, and no /proc to ask about a process.
test_with_perl_and_ps() {
  command -v perl >/dev/null || skip "needs perl"
  LC_ALL=C ps -o stat=,lstart= -p $$ >/dev/null 2>&1 || skip "needs a ps that knows lstart"
  sed 's|/proc/|/nowhere/|g; s|command -v flock|command -v no-flock-here|g' "$LOCK" >mac.sh
  LOCK="$TEST_DIR/mac.sh"
  equal "$(many 12 3)" 3 "the most at once, of 12 jobs with 3 slots"
  test_a_holder_may_ask_again
  test_a_script_holds_its_turn_until_it_ends
  rm -rf root said
  test_a_turn_stays_taken_while_a_root_command_runs
  test_acquire_for_a_process_of_another_user
}

test_who_without_a_boot_id() {
  sed 's|/proc/sys/|/nowhere/|g' "$LOCK" >no-boot-id
  LOCK="$TEST_DIR/no-boot-id"
  lock run desk --owner me -- sleep 3 &
  wait_until 5 is_held desk || fail "the holder is not named"
  wait
}

test_a_flock_that_does_not_work_is_not_a_busy_lock() {
  mkdir broken
  printf '#!/bin/sh\necho "flock: 9: Bad file descriptor" >&2\nexit 65\n' >broken/flock
  chmod +x broken/flock
  if command -v perl >/dev/null; then
    capture env PATH="$PWD/broken:$PATH" MACHINE_LOCK_HOME="$PWD/locks" bash "$LOCK" run desk -- echo mine
    equal "$code/$out/$err" "0/mine/" "with perl to take its place"
  fi
  printf '#!/bin/sh\nexit 9\n' >broken/perl
  chmod +x broken/perl
  capture env PATH="$PWD/broken:$PATH" MACHINE_LOCK_HOME="$PWD/locks" bash "$LOCK" run desk -- echo mine
  equal "$code/$out/$err" "3//machine-lock: neither flock nor perl can lock a file here" "without"
}

test_other_programs_see_the_same_lock() {
  command -v flock >/dev/null || skip "needs flock"
  lock run desk -- sleep 2 &
  wait_until 5 is_held desk || fail "the first did not start"
  if flock -n locks/desk.1.lock true; then fail "flock got the lock too"; fi
  wait
  flock -n locks/desk.1.lock true || fail "flock did not get a free lock"
}

test_wrong_use_exits_with_2() {
  local arguments
  while IFS= read -r arguments; do
    # shellcheck disable=SC2086
    capture lock $arguments
    equal "$code" 2 "[$arguments]"
    contains "$err" "machine-lock: " "[$arguments]"
  done <<'END'

lend desk
run
run ../desk -- true
run desk
run desk --
run desk true
run desk --slots 0 -- true
run desk --wait soon -- true
run desk --gap 5 -- true
run desk --colour red -- true
run desk --owner -- true
acquire desk
acquire desk --for me
acquire desk --for 1 -- true
release desk
END
  capture lock acquire desk --for 999999999
  equal "$code" 2 "a process that is not there"
}

test_help_version_and_a_missing_tool() {
  local version tool
  version="$(readme_version)"
  capture lock --version
  equal "$out" "$version" "--version"
  capture lock --help
  contains "$out" "machine-lock $version: " "--help"
  contains "$out" "Runs on bash 3.2" "--help"
  mkdir only
  for tool in bash id; do ln -s "$(type -P "$tool")" "only/$tool"; done
  capture env PATH="$PWD/only" MACHINE_LOCK_HOME="$PWD/locks" bash "$LOCK" run desk -- true
  equal "$code/$err" "3/machine-lock: neither flock nor perl is installed" "without flock and perl"
}

run_tests "$@"

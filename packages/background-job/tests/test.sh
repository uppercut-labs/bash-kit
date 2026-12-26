#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/../../tools/assert.sh"
export BACKGROUND_JOB_DIR="$scratch/jobs with space"
bj() { "$BASH" "$here/background-job" "$@"; }

run bj start ok -- printf '%s\n' 'two words' "it's"
is 'start' 'ok: started' "$out"
run bj wait ok
is 'wait prints the log' "two words
it's" "$out"
is 'and returns 0' 0 "$status"

run bj start bad <<< 'echo "from a script"; exit 7'
run bj wait bad
is "a job's own status" '7:from a script' "$status:$out"
run bj status bad
is 'status repeats it' '7:bad: finished, exit 7' "$status:$out"

run bj start missing -- no-such-command-here
run bj wait missing
is 'a command that does not exist' 127 "$status"

run bj start slow -- sleep 30
run bj wait -t 1 slow
is 'wait gives up with 124' 124 "$status"
has 'and says it is running' 'slow: running' "$err"
run bj start slow -- true
is 'a running job is not replaced' 1 "$status"
run bj remove slow
is 'nor removed' 1 "$status"
run bj stop slow
is 'stop' 'slow: stopped, exit 143' "$out"
run bj wait slow
is 'waiting for a stopped job' 143 "$status"

run bj start tree <<< 'sleep 30 & echo $!; sleep 30'
sleep 1
child=$(bj log tree)
run bj stop tree
is 'stop ends the whole group' gone "$(kill -0 "$child" 2> /dev/null && echo alive || echo gone)"

run bj start limited -t 1 -- true
is 'options come before the name' 2 "$status"
run bj start -t 1 limited -- sleep 30
run bj wait -t 20 limited
is "a job's own limit" 124 "$status"
has 'is told apart from still running' 'limited: timed out' "$err"

run bj start crash -- sleep 30
kill -KILL -- "-$(cat "$BACKGROUND_JOB_DIR/crash/pid")"
sleep 1
run bj wait -t 20 crash
is 'a job that was killed does not look slow' '125' "$status"
has 'and says so' 'ended without leaving a status' "$err"

mkdir "$BACKGROUND_JOB_DIR/reused"
echo $$ > "$BACKGROUND_JOB_DIR/reused/pid"
echo 'Thu Jan 1 00:00:00 1970' > "$BACKGROUND_JOB_DIR/reused/start"
run bj stop reused
is 'a reused process id is not ours to stop' 'reused: ended without leaving a status' "$out"

(sleep 2; echo 'echo first') | bj start twice > "$scratch/first" 2>&1 &
sleep 0.5
run bj start twice -- sleep 20
wait $!
has 'a slow script does not delete a job that started meanwhile' 'already running' "$(cat "$scratch/first")"
run bj stop twice
is 'which can still be stopped' 'twice: stopped, exit 143' "$out"

run bj start masked <<< 'umask'
run bj wait masked
is "the job keeps the caller's umask" "$(umask)" "$out"
is 'and its record is private' '-rw-------' "$(ls -l "$BACKGROUND_JOB_DIR/masked/log" | cut -c1-10)"

run bj stop masked extra
is 'a second name is refused' 2 "$status"
run bj wait masked -t 1
is 'and so is an option after the name' 2 "$status"
run bj wait -t 08 masked
is 'a leading zero is a decimal number' 0 "$status"

unique=$((100000 + $$)) # no other test run has this limit
run bj start -t $unique quick -- true
run bj wait quick
sleep 1
is 'a quick job leaves no timer behind' '' "$(ps -axo command | grep "^sleep $unique")"

mkdir "$scratch/no-ps"
printf '#!/bin/sh\nexit 1\n' > "$scratch/no-ps/ps"
chmod +x "$scratch/no-ps/ps"
bj start alive -- sleep 30 > /dev/null
PATH="$scratch/no-ps:$PATH" run bj stop alive
is 'without ps nothing is stopped by guess' 1 "$status"
PATH="$scratch/no-ps:$PATH" run bj start unseen -- sleep 30
is 'and nothing is started' 1 "$status"
run bj stop alive

run bj start ok -- echo again
run bj wait ok
is 'a finished name can be used again' again "$out"
run bj remove ok
is 'remove' 0 "$status"
run bj status ok
is 'an unknown job' 3 "$status"
has 'list' 'bad: finished, exit 7' "$(bj list)"
for name in ../up .hidden 'a b' ''; do
  run bj start "$name" -- true
  is "the name '$name' is refused" 2 "$status"
done
finish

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

# Everything above is as it was for 1.0.0, so that what 1.0.0 promised stays true. What came later is below.
gone() { case $(ps -o stat= -p "$1") in '' | Z*) echo gone ;; *) echo alive ;; esac; }
until_exists() { for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do [ ! -s "$1" ] || return 0; sleep 0.2; done; }

# A record as 1.0.0 left it, and one of a job that 1.0.0 still runs: its supervisor writes the status and then ends.
old=$BACKGROUND_JOB_DIR/old
mkdir "$old" && printf 'make -j8 ' > "$old/command" && printf 'one\ntwo\n' > "$old/log" && : > "$old/script"
echo 'Thu Jan 1 00:00:00 1970' > "$old/start" && echo 999999 > "$old/pid" && echo '7 finished' > "$old/status"
run bj wait -n 1 old
is 'a finished record of 1.0.0' '7:two:old: finished, exit 7' "$status:$out:$err"
run bj remove old
is 'can be removed' '0:gone' "$status:$([ -e "$old" ] && echo there || echo gone)"
mkdir "$old" && echo working > "$old/log"
set -m
(trap 'echo "143 stopped" > "$old/status"; exit' TERM; while :; do sleep 0.2; done) &
supervisor=$!
set +m
disown "$supervisor"
LC_ALL=C TZ=UTC0 ps -o lstart= -p "$supervisor" | tr -s ' ' | sed 's/^ //; s/ $//' > "$old/start"
echo "$supervisor" > "$old/pid"
run bj status old
is 'a job that 1.0.0 still runs' '124:old: running' "$status:$out"
run bj stop old
is 'can be stopped' 'old: stopped, exit 143' "$out"

run env action=supervise-internal "$BASH" -c "$(tail -c +7547 "$here/background-job")" "$here/background-job" supervise-internal "$old" 0 true
is 'a supervisor of 1.0.0 that reads on in this file does nothing' '0::' "$status:$out:$err"
is 'from where it reads on' '#' "$(tail -c +7547 "$here/background-job" | head -c 1)"

bj start silent -i 1 -- true > /dev/null 2>&1
is 'options of start come before the name' 2 $?
bj start -i 2 silent -- sh -c 'echo last words; sleep 41' > /dev/null
bj start -i 3 talks -- sh -c 'for i in 1 2 3 4 5; do echo $i; sleep 1; done; exit 6' > /dev/null
run bj wait silent
is 'a job that prints nothing is ended' '124:last words' "$status:$out"
is 'and the state says why' 'silent: timed out without output, exit 124' "$err"
run bj wait talks
is 'one that keeps printing is not' 6 "$status"

# A child that leaves for a session of its own, and whose parent is gone before the job ends.
cat > "$scratch/leaves" <<'END'
if command -v setsid > /dev/null; then setsid sleep 42 & else perl -MPOSIX=setsid -e 'setsid(); exec @ARGV' sleep 42 & fi
echo $!
sleep 2
END
bj start escapes -- sh -c 'sh "$1"; echo left; sleep 43' sh "$scratch/leaves" > /dev/null
bj start -t 4 escapes-too -- sh -c 'sh "$1"; sleep 43' sh "$scratch/leaves" > /dev/null
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do bj log escapes | grep -q left && break; sleep 0.5; done
escaped=$(bj log escapes | head -n 1)
is 'a process in a session of its own, without its parent' 'alive 1' "$(gone "$escaped") $(($(ps -o ppid= -p "$escaped")))"
run bj stop escapes
is 'is ended by stop' 'escapes: stopped, exit 143:gone' "$out:$(gone "$escaped")"
run bj wait escapes-too
is 'and by the time limit' '124:escapes-too: timed out, exit 124:gone' "$status:$err:$(gone "$out")"

bj start stubborn -- sh -c 'trap "" TERM; echo $$; while :; do sleep 0.2; done' > /dev/null
until_exists "$BACKGROUND_JOB_DIR/stubborn/log"
run bj stop stubborn
is 'nothing is added to its log' 1 "$(($(bj log stubborn | wc -l)))"
run bj status stubborn
is 'a job that ignores TERM is ended' 'stubborn: stopped, exit 143:gone' "$out:$(gone "$(bj log stubborn)")"

# Stands in for a process that became root: the script's own kill refuses the one that the file "root" names, as the
# system does, and signals the others of a list. ps shows it as before.
kill() {
  local refused argument others=()
  refused=$(cat "$REFUSED" 2> /dev/null)
  for argument in "$@"; do [ "$argument" = "$refused" ] || others+=("$argument"); done
  [ $# -eq ${#others[@]} ] || case ${others[$((${#others[@]} - 1))]} in *[!0-9]*) return 1 ;; esac
  builtin kill "${others[@]}"
}
export REFUSED="$scratch/root"
export -f kill
bj start -t 1 as-root -- sh -c 'echo $$ > "$REFUSED"; exec sleep 39' > /dev/null
run bj wait -t 40 as-root
unset -f kill
is 'a job that became root and cannot be ended says so' "124:as-root: timed out, but could not end process $(cat "$REFUSED"), exit 124" "$status:$err"
is 'in its log too' "background-job: timed out, but could not end process $(cat "$REFUSED")" "$out"
is 'because it still runs' alive "$(gone "$(cat "$REFUSED")")"
kill -KILL "$(cat "$REFUSED")"
unset REFUSED

SECONDS=0
is 'whoever reads the output of start does not wait for the job' 'piped: started yes' "$(bj start piped -- sleep 30 2>&1) $([ $SECONDS -lt 15 ] && echo yes)"
bj stop piped > /dev/null

for try in 1 2 3 4 5; do
  bj start hasty -- sleep 44 > /dev/null
  run bj stop hasty
  is "stop right after start ($try)" 'hasty: stopped, exit 143' "$out"
done

if [ -e /proc/self/stat ]; then
  bj start clock -- sleep 48 > /dev/null
  echo 'Thu Jan 1 00:00:00 1970' > "$BACKGROUND_JOB_DIR/clock/start"
  run bj status clock
  is 'on Linux a clock that is set does not make a job look dead' 'clock: running' "$out"
  bj stop clock > /dev/null
fi

bj start leaves-one -- sh -c 'sleep 45 & echo $!' > /dev/null
run bj wait leaves-one
is 'what a finished job left running is left alone, as in 1.0.0' "0:alive" "$status:$(gone "$out")"
kill "$out"

bj start orphaned -- sh -c 'echo $$; exec sleep 46' > /dev/null
until_exists "$BACKGROUND_JOB_DIR/orphaned/log"
until_exists "$BACKGROUND_JOB_DIR/orphaned/tree"
kill -KILL "$(cat "$BACKGROUND_JOB_DIR/orphaned/pid")"
sleep 0.5
run bj status orphaned
is 'a job without its supervisor' '125:orphaned: ended without leaving a status' "$status:$out"
run bj prune -d 0
is 'is kept by prune while it runs' alive "$(gone "$(bj log orphaned)")"
run bj stop orphaned
is 'and ended by stop' '0:orphaned: ended without leaving a status:gone' "$status:$out:$(gone "$(bj log orphaned)")"

printf 'TOKEN=se cret=1\r\nname=mine\n\nbj_pair=x\nPATH=%s\nLAST=y' "$PATH:/extra" > "$scratch/environment"
bj start -e keys -- sh -c 'printf "%s|" "$TOKEN" "$name" "$bj_pair" "$LAST" "${PATH##*:}"; sleep 2' < "$scratch/environment" > /dev/null
is 'a value from -e is in no file' '' "$(grep -r 'se cret' "$BACKGROUND_JOB_DIR" | grep -v '/keys/log:')"
is 'and in no argument list' '' "$(ps -A -o command= | grep 'se[ ]cret')"
run bj wait keys
is 'the command gets the values' 'se cret=1|mine|x|y|/extra|' "$out"
run bj start -e bad -- touch "$scratch/ran" <<< 'not a pair'
is 'a line that is not KEY=value is refused' '2:no' "$status:$([ -e "$scratch/ran" ] && echo yes || echo no)"
is 'without repeating it' '' "$(grep 'not a pair' <<< "$err")"
run bj start -e bad <<< 'A=b'
is '-e needs a command' 2 "$status"

export name=n job=j limit=l state=s status=t pid=p root=r self=f lines=i child=c file=g tail=h
bj start variables -- sh -c 'echo "$name $job $limit $state $status $pid $root $self $lines $child $file $tail"' > /dev/null
export -n name job limit state status pid root self lines child file tail
run bj wait variables
is "the command gets the caller's variables" 'n j l s t p r f i c g h' "$out"
mkdir "$scratch/bin"
printf '#!/bin/sh\necho "the program $*"\n' > "$scratch/bin/stop"
chmod +x "$scratch/bin/stop"
PATH="$scratch/bin:$PATH" bj start program -- stop it > /dev/null
run bj wait program
is 'a program may have the name of an action' 'the program it' "$out"
bj start builtin -- eval 'cd / && pwd' > /dev/null
run bj wait builtin
is 'a Bash command works as in 1.0.0' / "$out"

bj start follow -- sh -c 'echo one; sleep 2; echo two; exit 5' > /dev/null
run bj log -f follow
is 'log -f goes on until the job ends' '0:one
two:' "$status:$out:$err"
run bj log -n 1 -f follow
is 'and takes -n' two "$out"

for i in 1 2 3 4 5 6 7 8; do bj start crowd -- sh -c "echo $i; sleep 3" > "$scratch/crowd.$i" 2>&1 & done
wait
is 'of eight starts at once one wins' '1 7' "$(cat "$scratch"/crowd.* | grep -c 'crowd: started') $(cat "$scratch"/crowd.* | grep -c 'already')"
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do bj start -t 1 limit-$i -- sleep 49 > /dev/null & done
wait
sleep 8
is 'fifteen time limits at once are all kept' 15 "$(bj list | grep -c '^limit-.*: timed out, exit 124')"

mkdir "$BACKGROUND_JOB_DIR/.held.starting"
touch -t 202001010000 "$BACKGROUND_JOB_DIR/.held.starting"
run bj start held -- true
is 'a start that was killed blocks nobody' 'held: started' "$out"

cp "$here/background-job" "$scratch/copy"
"$BASH" "$scratch/copy" start replaced -- sh -c 'sleep 1; exit 7' > /dev/null
echo 'exit 99' > "$scratch/copy"
run bj wait replaced
is 'the script may be replaced while a job runs' '7:' "$status:$out"

bj start busy -- sleep 47 > /dev/null
bj start fresh -- true > /dev/null
bj wait fresh > /dev/null 2>&1
bj wait crowd > /dev/null 2>&1
bj start dated -- true > /dev/null
bj wait dated > /dev/null 2>&1
touch -t 202001010000 "$BACKGROUND_JOB_DIR/dated/status"
run bj prune
is 'prune deletes old records' '0:dated: removed' "$status:$out"
run bj prune -d 0
has 'and with -d 0 all that have ended' 'fresh: removed' "$out"
is 'but none that runs' 'busy: running' "$(bj list)"
run bj prune -d soon
is 'prune wants a number' 2 "$status"
bj stop busy > /dev/null

# --on, with a stand-in for ssh that gives the command to a shell on this machine and has a record folder of its own.
# With a file named cut there it drops the connection after two seconds, and with one named down it does not connect.
cat > "$scratch/bin/ssh" <<'SSH'
#!/usr/bin/env bash
while [ "$1" = -o ]; do shift 2; done
echo "$1" >> "$SSH_LOG"
shift
[ ! -e "$SSH_LOG.down" ] || { echo 'ssh: no route' >&2; exit 255; }
export BACKGROUND_JOB_DIR="$SSH_LOG.jobs"
[ -e "$SSH_LOG.cut" ] || exec "${REMOTE_SHELL:-sh}" -c "$*"
rm "$SSH_LOG.cut"
set -m
sh -c "$*" <&0 &
sleep 2
kill -KILL -- "-$!"
exit 255
SSH
chmod +x "$scratch/bin/ssh"
export SSH_LOG="$scratch/ssh" PATH="$scratch/bin:$PATH"
on() { bj --on host "$@"; }
for shell in sh bash zsh; do
  command -v $shell > /dev/null || continue
  export REMOTE_SHELL=$shell
  run on start far -- printf '[%s]' 'two  words' "it's" '$HOME *' ''
  is "$shell: start on a host" '0:far: started:' "$status:$out:$err"
  run on wait far
  is "$shell: wait on a host" "0:[two  words][it's][\$HOME *][]:far: finished, exit 0" "$status:$out:$err"
done
unset REMOTE_SHELL
SECONDS=0
out=$(on start -i 60 -t 60 slow -- sleep 30 2>&1)
is 'nor does ssh' 'slow: started yes' "$out $([ $SECONDS -lt 15 ] && echo yes)"
on stop slow > /dev/null
run on start script <<< 'cat; echo "from here"; exit 9'
is 'a script goes along' 'script: started' "$out"
run on wait script
is 'and is what runs' '9:from here' "$status:$out"
run on status script
is 'status on a host' '9:script: finished, exit 9' "$status:$out"
run on start -e keys -- sh -c 'echo "$TOKEN"' <<< 'TOKEN=se cret'
run on wait keys
is 'so do values for the environment' 'se cret' "$out"
asked=$SECONDS
run on start keys -e -- true < <(sleep 20)
is 'a start that is refused does not wait for standard input' '2:yes' "$status:$([ $((SECONDS - asked)) -lt 10 ] && echo yes)"
run on wait nobody
is 'wait for a job that is not there' '3:background-job: there is no job named nobody' "$status:$err"
run on start long -- sh -c 'sleep 6; echo done; exit 9'
run on wait -t 1 long
is 'wait gives up on a host too' '124:long: running' "$status:$err"
touch "$SSH_LOG.cut"
run on wait -n 1 long
is 'wait survives a lost connection' '9:done' "$status:$out"
has 'and says so' 'lost the connection to host; the job goes on there' "$err"
run on start own-255 -- sh -c 'exit 255'
run on wait own-255
is 'a job may use 255 itself' '255:own-255: finished, exit 255' "$status:$err"
touch "$SSH_LOG.down"
run on wait long
is 'a host that never answers is an error at once' '255:ssh: no route' "$status:$err"
rm "$SSH_LOG.down"
run on list
has 'list on a host' 'long: finished, exit 9' "$out"
run on dance
is 'an unknown action' 2 "$status"
run bj --on
is '--on needs a host' 2 "$status"

is 'README and script have the same version' "$(bj --version)" "background-job $(sed -n 's/.*background-job@\([0-9.]*\)\/.*/\1/p' "$here/README.md")"
is 'no start is left half done' '' "$(ls -A "$BACKGROUND_JOB_DIR" | grep '^\.')"
finish

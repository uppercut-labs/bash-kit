#!/usr/bin/env bash
# Runs launchd-job against stand-ins for launchctl and plutil that start real processes. See stand-in/launchctl for
# where their answers come from. Needs python3 and curl. tests/mac.sh is the test for a real Mac.
# shellcheck disable=SC2010,SC2012 # ls is read for names and modes that this test chose
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/tests/assert.sh"
real_uid=$(id -u)
export HOME="$scratch/home with space" STAND_IN="$scratch/stand-in" STAND_IN_UID=501 TMPDIR="$scratch/tmp"
export PATH="$here/tests/stand-in:$PATH" LAUNCHD_JOB_SYSTEM_LIBRARY="$scratch/system" LAUNCHD_JOB_STEADY_SECONDS=1
mkdir -p "$HOME" "$STAND_IN" "$TMPDIR"
agents=$HOME/Library/LaunchAgents
lj() { "$BASH" "$here/launchd-job" "$@"; }
switch() { printf '%s\n' "$2" > "$STAND_IN/$1"; }
unswitch() { rm -f "$STAND_IN/$1"; }
pid_of() { launchctl print "gui/501/$1" 2> /dev/null | sed -n 's/^	pid = //p'; }
value() { plutil -extract "$2" raw -o - "$1"; }
# Everything this test loaded is taken out, whatever happened.
leave() {
  for job in "$STAND_IN"/jobs/*/*; do [ ! -d "$job" ] || : > "$job/bootout"; done
  sleep 2
  rm -rf "$scratch"
}
trap leave EXIT
program=$scratch/program.sh
cat > "$program" <<'SCRIPT'
#!/bin/sh
echo "started with $*"
case $1 in stay) exec sleep 60 ;; crash) echo 'config.json is missing'; exit 4 ;; count) echo tick ;; killed) kill -KILL $$ ;; esac
SCRIPT
chmod +x "$program"
switch unload-seconds 0.5

# ---- The property list ----
FROM_HERE='kept & safe' lj install --dry-run --keep-alive --repeat-every 0300 --daily-at 3:05 --daily-at 23:59 \
  --env 'A=1 < 2 & "3"' --env FROM_HERE --env EMPTY= --directory / --set Nice=10 --set LowPriorityIO=true \
  --set ProcessType=Background --log "$scratch/a & b.log" com.example.all -- \
  "$program" 'a & <b>' "it's \"quoted\"" '' $'two\nlines\n' 'naïve ☂' ']]>' '--' > "$scratch/all.plist"
is 'a dry run changes nothing' '' "$(ls "$STAND_IN" | grep -v unload-seconds)$(ls "$HOME")"
python3 - "$scratch/all.plist" "$program" "$scratch" > "$scratch/compared" 2>&1 <<'PY'
import plistlib, sys
path, program, scratch = sys.argv[1:]
with open(path, "rb") as file:
    found = plistlib.load(file)
expected = {
    "Label": "com.example.all",
    "ProgramArguments": [program, "a & <b>", "it's \"quoted\"", "", "two\nlines\n", "naïve ☂", "]]>", "--"],
    "LimitLoadToSessionType": "Aqua",
    "EnvironmentVariables": {"A": '1 < 2 & "3"', "FROM_HERE": "kept & safe", "EMPTY": ""},
    "WorkingDirectory": "/",
    "KeepAlive": True,
    "RunAtLoad": True,
    "StartInterval": 300,
    "StartCalendarInterval": [{"Hour": 3, "Minute": 5}, {"Hour": 23, "Minute": 59}],
    "Nice": 10,
    "LowPriorityIO": True,
    "ProcessType": "Background",
    "StandardOutPath": scratch + "/a & b.log",
    "StandardErrorPath": scratch + "/a & b.log",
}
print("same" if found == expected else f"found {found}")
PY
is 'the property list holds exactly what was asked for' same "$(cat "$scratch/compared")"
lj install --dry-run --restart-on-failure --domain user com.example.some -- "$program" > "$scratch/some.plist"
is 'restart on failure' 'SuccessfulExit false Background' \
  "$(value "$scratch/some.plist" KeepAlive) $(value "$scratch/some.plist" KeepAlive.SuccessfulExit) $(value "$scratch/some.plist" LimitLoadToSessionType)"

# ---- Installing and replacing ----
run lj install --keep-alive com.example.server -- "$program" stay
is 'install' 0 "$status"
has 'says what it did' 'com.example.server: created' "$out"
has 'and that it runs' 'com.example.server: running, pid ' "$out"
is 'the property list is private' '-rw-------' "$(ls -l "$agents/com.example.server.plist" | cut -c1-10)"
first=$(pid_of com.example.server)

# What the copies of this script did: the stand-in has the same trap as a real Mac.
switch unload-seconds 1.5
launchctl bootout gui/501/com.example.server
run launchctl bootstrap gui/501 "$agents/com.example.server.plist"
is 'loading straight after bootout fails' '5:Bootstrap failed: 5: Input/output error' "$status:$(head -n 1 <<< "$err")"
run lj restart com.example.server
is 'restart waits until the old job is gone' 0 "$status"
for extra in bootstrap-37 bootout-36; do
  switch $extra yes
  run lj install --keep-alive com.example.server -- "$program" stay
  is "installing over a running job, $extra" "0:com.example.server: updated" "$status:$(head -n 1 <<< "$out")"
  unswitch $extra
done
second=$(pid_of com.example.server)
is 'the old process is gone' gone "$(kill -0 "$first" 2> /dev/null && echo alive || echo gone)"
switch unload-seconds 0.5

run lj install --keep-alive com.example.server -- "$program" stay --other
is 'a label that runs another command is refused' 1 "$status"
has 'and says how to go on' 'runs another command. To replace it, give --adopt-existing. It was left unchanged.' "$err"
is 'the job was not touched' "$second" "$(pid_of com.example.server)"
run lj install --keep-alive --adopt-existing com.example.server -- "$program" stay --other
is 'with --adopt-existing it is replaced' 0 "$status"
is 'by the new command' --other "$(value "$agents/com.example.server.plist" ProgramArguments.2)"
is 'nothing else is left in the folder' com.example.server.plist "$(ls -A "$agents")"

sed "s|@P@|$program|" > "$agents/com.example.by-hand.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>Label</key><string>com.example.by-hand</string>
<key>ProgramArguments</key><array><string>@P@</string><string>stay</string></array><key>RunAtLoad</key><true/></dict></plist>
PLIST
chmod 644 "$agents/com.example.by-hand.plist"
launchctl bootstrap user/501 "$agents/com.example.by-hand.plist"
run lj remove com.example.by-hand
is 'a job that was not installed with this is not removed' 1 "$status"
run lj status com.example.by-hand
has 'status finds it in the domain it is in' '(user/501)' "$out"
run lj install --at-load com.example.by-hand -- "$program" stay
is 'one written by hand for the same command is taken over' 0 "$status"
run launchctl print user/501/com.example.by-hand
is 'and leaves its old domain' 113 "$status"
cp "$agents/com.example.by-hand.plist" "$agents/com.example.renamed.plist"
run lj install --at-load com.example.renamed -- "$program" stay
has 'a file that holds another label is refused' 'does not hold that label' "$err"
run lj remove --adopt-existing com.example.by-hand
rm "$agents/com.example.renamed.plist"

mkdir "$scratch/elsewhere"
lj install --dry-run --at-load com.example.moved -- "$program" stay > "$scratch/elsewhere/com.example.moved.plist"
chmod 644 "$scratch/elsewhere/com.example.moved.plist"
launchctl bootstrap gui/501 "$scratch/elsewhere/com.example.moved.plist"
run lj install --at-load com.example.moved -- "$program" stay
has 'a job loaded from another place is refused' "is loaded from $scratch/elsewhere/com.example.moved.plist" "$err"

# ---- Not coming up ----
mkdir -p "$HOME/Library/Logs"
echo 'an old line' > "$HOME/Library/Logs/com.example.crash.log"
run lj install --keep-alive com.example.crash -- "$program" crash
is 'a job that crashes is reported' 1 "$status"
has 'with its exit status' 'com.example.crash did not come up: it ended with exit 4' "$err"
has 'and what it wrote' 'config.json is missing' "$err"
is 'but not what was there before' 0 "$(grep -c 'an old line' <<< "$err")"
run lj status com.example.crash
is 'status fails for it too' 1 "$status"
lj remove com.example.crash > /dev/null

# launchctl then prints no exit code at all.
run lj install --at-load --wait 5 com.example.killed -- "$program" killed
is 'a job that a signal ends is reported' '1:it ended with signal 9 (Killed)' "$status:$(sed -n 's/.*come up: //p' <<< "$err")"
run lj status com.example.killed
is 'status fails for it' '1:com.example.killed: not running, last signal 9 (Killed) (gui/501)' "$status:$out"
run lj run com.example.killed
is 'and run gives 128 and the signal, as a shell does' 137 "$status"
lj remove com.example.killed > /dev/null

cp "$program" "$scratch/leaves.sh"
lj install --keep-alive com.example.leaves -- "$scratch/leaves.sh" stay > /dev/null
rm "$scratch/leaves.sh"
run lj restart com.example.leaves
has 'a program that is gone' 'exit 78, which launchd gives when it cannot open the program' "$err"
has 'has an empty log' 'it wrote nothing to its log' "$err"
lj remove com.example.leaves > /dev/null

run lj install --keep-alive --wait 2 com.example.ends -- "$program" count
is 'a job that keeps ending with 0 is not up' '1:it keeps ending' "$status:$(sed -n 's/.*come up: //p' <<< "$err")"
lj remove com.example.ends > /dev/null
run lj install --at-load com.example.ends -- "$program" count
is 'a job that has to run once is' '0:not running, last exit 0' "$status:$(sed -n 's/.*ends: \(not.*\) (gui.*/\1/p' <<< "$out")"

port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python=$(type -P python3)
run lj install --keep-alive --health "http://127.0.0.1:$port/" --directory "$scratch/elsewhere" com.example.web -- \
  "$python" -m http.server --bind 127.0.0.1 "$port"
is 'waits until the address answers' "0:<li>" "$status:$(curl -s "http://127.0.0.1:$port/" | grep -o '^<li>' | head -n 1)"
run lj restart --wait 4 --health "http://127.0.0.1:$port/no-such-page" com.example.web
has 'and reports one that does not' "/no-such-page did not answer within 4 seconds" "$err"
lj remove com.example.web > /dev/null

switch no-state yes
run lj install --at-load com.example.silent -- "$program" stay
has 'without a state nothing is claimed' 'nobody can say' "$err"
unswitch no-state
lj remove com.example.silent > /dev/null

# ---- Failing half way ----
before=$(cat "$agents/com.example.server.plist")
switch refused-key Nice
run lj install --keep-alive --set Nice=10 com.example.server -- "$program" stay --other
is 'when launchd refuses the new job' 1 "$status"
has 'its reason is passed on' 'Bootstrap failed: 5: Input/output error' "$err"
has 'and the old job is loaded again' 'the old com.example.server is loaded again' "$err"
is 'from the old file' "$before" "$(cat "$agents/com.example.server.plist")"
run lj install --at-load --set Nice=10 com.example.first -- "$program" stay
is 'a first install that is refused leaves no file' '1:' "$status:$(ls "$agents" | grep first)"
unswitch refused-key

switch unload-seconds 3
"$BASH" "$here/launchd-job" install --keep-alive --set Nice=11 com.example.server -- "$program" stay --other > /dev/null 2>&1 &
sleep 1.5
kill -s TERM $!
wait $!
is 'an interrupt between two jobs waits until there is one again' 0 $?
run lj status com.example.server
is 'which runs' 0 "$status"
"$BASH" "$here/launchd-job" restart com.example.server > /dev/null 2>&1 &
sleep 1.5
kill -s HUP $!
wait $!
is 'a lost connection during a restart waits too' 0 $?
run lj status com.example.server
is 'and the job runs' 0 "$status"
is 'and no other files are left' '' "$(ls -A "$agents" | grep '^\.')"
run lj install --keep-alive --unload-wait 1 com.example.server -- "$program" stay --other
is 'a job that does not go in time' 1 "$status"
has 'is reported' 'is still loaded 1 seconds after bootout' "$err"
sleep 3
switch unload-seconds 0.5
lj restart com.example.server > /dev/null
switch bootout-refused yes
run lj stop com.example.server
has 'bootout that is not allowed fails at once' 'Operation not permitted' "$err"
unswitch bootout-refused

for kind in disabled disabled-old; do
  switch $kind com.example.off
  run lj install --at-load com.example.off -- "$program" stay
  has "a job that was switched off, $kind" 'launchctl enable gui/501/com.example.off' "$err"
  unswitch $kind
done

switch no-desktop yes
run lj install --at-load com.example.later -- "$program" stay
is 'with nobody signed in' 4 "$status"
has 'the job waits for the sign-in' 'loads at the next sign-in' "$err"
is 'and its file is there' com.example.later "$(value "$agents/com.example.later.plist" Label)"
run lj status com.example.later
is 'status says so' '4:com.example.later: installed, not loaded' "$status:$out"
run lj once -- true
is 'once cannot run there' 4 "$status"
run lj install --domain user --at-load com.example.background -- "$program" stay
has 'the background session works' '(user/501)' "$out"
unswitch no-desktop

# ---- Stop, status, log, run, remove ----
run lj stop com.example.server
is 'stop' 'com.example.server: stopped' "$out"
is 'nothing runs any more' '' "$(pid_of com.example.server)"
run lj run com.example.server
is 'a stopped job cannot be run' 4 "$status"
run lj restart com.example.server
is 'restart starts it again' 0 "$status"
run lj run com.example.server
has 'a running job is not run twice' 'is already running' "$err"
run lj log -n 1 com.example.server
is 'log' 'started with stay --other' "$out"
run lj status com.example.nothing
is 'a job that is not there' 3 "$status"

run lj install --daily-at 02:00 com.example.nightly -- "$program" count
is 'a job for the night is loaded, not started' '0:com.example.nightly: not running (gui/501)' "$status:$(tail -n 1 <<< "$out")"
run lj run com.example.nightly
is 'run it now' "0:started with count
tick" "$status:$out"
run lj install --adopt-existing --daily-at 02:00 com.example.nightly -- "$program" crash
run lj run com.example.nightly
is 'its status comes back' 4 "$status"
run lj install --adopt-existing --daily-at 02:00 com.example.nightly -- "$program" stay
run lj run --time-limit 1 com.example.nightly
is 'and 124 when it takes too long' 124 "$status"
run lj install --repeat-every 1 com.example.often -- "$program" count
sleep 3
is 'every second' yes "$([ "$(lj log com.example.often | grep -c tick)" -ge 2 ] && echo yes)"
run lj remove com.example.often
has 'remove keeps the log' 'its log stays at' "$out"
is 'and nothing else' "" "$(ls "$agents" | grep often)$(launchctl print gui/501/com.example.often 2> /dev/null)"

# ---- Once ----
cd "$scratch/elsewhere" || exit 1
run lj once --env 'GREETING=a & b' -- /bin/sh -c 'pwd; echo "$GREETING $1"; echo aloud >&2; exit 7' sh "it's"
is 'once gives the status and the output' "7:$(pwd)
a & b it's
aloud" "$status:$out"
cd "$here" || exit 1
SECRET=from-here run lj once --env SECRET -- /bin/sh -c 'echo "$SECRET"'
is 'a variable by name' from-here "$out"
run lj once -- cat
is 'the command gets no input' '0:' "$status:$out"
run lj once --time-limit 1 -- /bin/sh -c 'echo early; sleep 20'
is 'once ends what takes too long' '124:early' "$status:$out"
run lj once -- /bin/sh -c 'kill -KILL $PPID; sleep 20'
is 'a killed command has no status' 125 "$status"
"$BASH" "$here/launchd-job" once -- sleep 20 > /dev/null 2>&1 &
sleep 1
kill -s TERM $!
wait $!
is 'an interrupted once' 143 $?
is 'leaves no job and no files' '' "$(ls "$TMPDIR")$(ls "$STAND_IN/jobs/gui_501" | grep once)"

run "$BASH" -s -- once -- echo 'over ssh' < "$here/launchd-job"
is 'the script can come from standard input' 'over ssh' "$out"

# ---- System jobs ----
run lj install --domain system --user nobody --at-load com.example.daemon -- "$program" stay
has 'a system job needs sudo' 'the system domain needs sudo' "$err"
export STAND_IN_UID=0
run lj install --at-load com.example.mine -- "$program" stay
has 'and a job of an account does not take it' 'without sudo' "$err"
if [ "$real_uid" -eq 0 ]; then
  chmod 755 "$scratch"
  run lj install --domain system --user nobody --keep-alive com.example.daemon -- "$program" stay
  is 'a system job' 0 "$status"
  daemon=$LAUNCHD_JOB_SYSTEM_LIBRARY/LaunchDaemons/com.example.daemon.plist
  is 'its file is for root to change and all to read' '-rw-r--r-- root' "$(ls -l "$daemon" | awk '{ print substr($1, 1, 10), $3 }')"
  is 'it runs as its account and can write its log' nobody "$(ls -l "$LAUNCHD_JOB_SYSTEM_LIBRARY/Logs/com.example.daemon.log" | awk '{ print $3 }')"
  has 'and did' 'started with stay' "$(lj log com.example.daemon)"
  run lj install --domain system --user root --keep-alive com.example.daemon -- "$program" stay
  has 'another account is refused' 'runs as another account' "$err"
  run lj once --domain system --user nobody -- id -un
  is 'once as an account' '0:nobody' "$status:$out"
  STAND_IN_UID=501
  run lj remove com.example.daemon
  has 'removing it needs sudo' 'this needs sudo' "$err"
  run lj status com.example.daemon
  is 'looking at it does not' 0 "$status"
  STAND_IN_UID=0
  run lj remove com.example.daemon
  is 'remove' '0:no' "$status:$([ -e "$daemon" ] && echo yes || echo no)"
else
  echo 'skipped: the tests of system jobs, which need root'
fi
STAND_IN_UID=501

# ---- Wrong use ----
wrong() {
  local name=$1 expected=$2 text=$3; shift 3
  run lj "$@"
  is "$name" "$expected" "$status"
  has "$name, in words" "$text" "$err"
}
wrong 'no action' 2 'Usage:'
wrong 'no time' 2 'say when it runs' install com.example.x -- true
wrong 'no command' 2 'no command after --' install --at-load com.example.x --
wrong 'no dashes' 2 'put -- before' install --at-load com.example.x true
wrong 'no label' 2 'needs the label' install --at-load -- true
wrong 'a label that is a path' 2 'is not a label' install --at-load ../x -- true
wrong 'a program that is not there' 1 'no program named no-such-program' install --at-load com.example.x -- no-such-program
wrong 'a file that cannot be run' 1 'not a program that can be run' install --at-load com.example.x -- /etc/passwd
wrong 'a time that does not exist' 2 'needs a time' install --daily-at 24:00 com.example.x -- true
wrong 'an interval of nothing' 2 'at least 1 second' install --repeat-every 0 com.example.x -- true
wrong 'a key with its own option' 2 'there is an option for that' install --at-load --set Label=x com.example.x -- true
wrong 'a variable that is not set' 2 'no such variable' install --at-load --env NOT_SET_HERE com.example.x -- true
wrong 'a control character' 2 'control character' install --at-load com.example.x -- echo $'\a'
wrong 'health of a job that waits' 2 '--health needs' install --health http://x --daily-at 1:00 com.example.x -- true
wrong 'an account for an agent' 2 'goes with --domain system' install --at-load --user me com.example.x -- true
wrong 'a system job without an account' 2 'needs --user' install --at-load --domain system com.example.x -- true
wrong 'an option of another action' 2 'stop has no option --health' stop --health x com.example.x
wrong 'an unknown action' 2 'unknown action start' start com.example.x
mkdir "$scratch/not-a-mac"
for tool in id sed awk grep cat; do ln -s "$(PATH=${PATH#*:} type -P $tool)" "$scratch/not-a-mac/$tool"; done
PATH=$scratch/not-a-mac wrong 'not a Mac' 1 'not a Mac' status com.example.x
finish

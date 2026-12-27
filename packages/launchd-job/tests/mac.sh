#!/usr/bin/env bash
# The test for a real Mac: installs, replaces, breaks, runs and removes a few small jobs with the real launchd.
# Run it as the account that is signed in at the desktop, also over ssh. It ends by printing what launchctl
# really answers, to compare with tests/stand-in/launchctl.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/tests/assert.sh"
[ "$(id -u)" -ne 0 ] || { echo 'run this without sudo' >&2; exit 2; }
label=com.example.launchd-job-check.$$
domain=gui/$(id -u)
lj() { "$BASH" "$here/launchd-job" "$@"; }
leave() {
  local job
  for job in server crash killed gone nightly background; do lj remove "$label.$job"; rm -f "$HOME/Library/Logs/$label.$job.log"; done > /dev/null 2>&1
  rm -rf "$scratch"
}
trap leave EXIT
program="$scratch/a & b.sh"
cat > "$program" <<'SCRIPT'
#!/bin/sh
echo "got $1"
trap 'sleep 1; exit 0' TERM # so that the job takes a moment to go
case $1 in crash) exit 4 ;; stay) while :; do sleep 1; done ;; killed) kill -KILL $$ ;; esac
SCRIPT
chmod +x "$program"

run lj install --keep-alive "$label.server" -- "$program" stay
is 'install' 0 "$status"
[ "$status" -eq 0 ] || printf '%s\n' "$err"
for round in 1 2 3 4 5; do
  run lj install --keep-alive "$label.server" -- "$program" stay
  is "replacing a running job, round $round" 0 "$status"
  [ "$status" -eq 0 ] || printf '%s\n' "$err"
done
run lj status "$label.server"
has 'status' 'running, pid ' "$out"
run lj log -n 1 "$label.server"
is 'log' 'got stay' "$out"
plist=$HOME/Library/LaunchAgents/$label.server.plist
run plutil -lint "$plist"
is 'the property list is valid' 0 "$status"
print=$(launchctl print "$domain/$label.server")
launchctl bootout "$domain/$label.server"; bootout=$?
again=$(launchctl bootstrap "$domain" "$plist" 2>&1); again="$again (exit $?)"
run lj restart "$label.server"
is 'restart after a bootstrap that came too early' 0 "$status"

run lj install --keep-alive "$label.crash" -- "$program" crash
is 'a job that crashes is reported' 1 "$status"
has 'with its status' 'it ended with exit 4' "$err"
has 'and its log' 'got crash' "$err"

run lj install --at-load "$label.killed" -- "$program" killed
is 'a job that a signal ends is reported' 1 "$status"
has 'with the signal' 'it ended with signal 9' "$err"
killed=$(launchctl print "$domain/$label.killed" | grep -E '^	last ')

cp "$program" "$scratch/gone.sh"
lj install --keep-alive "$label.gone" -- "$scratch/gone.sh" stay > /dev/null
rm "$scratch/gone.sh"
run lj restart "$label.gone"
is 'a program that is gone is reported' 1 "$status"
gone=$err

run lj install --daily-at 03:15 "$label.nightly" -- "$program" once
is 'a job for the night' 0 "$status"
run lj run "$label.nightly"
is 'run it now' '0:got once' "$status:$out"
run lj once --env 'GREETING=a & b' -- /bin/sh -c 'echo "$GREETING"; launchctl managername; exit 7'
is 'once, in the desktop session' '7:a & b
Aqua' "$status:$out"
run lj install --domain user --at-load "$label.background" -- "$program" stay
is 'the background session' 0 "$status"
[ "$status" -eq 0 ] || printf '%s\n' "$err"
for job in server crash killed gone nightly background; do
  run lj remove "$label.$job"
  is "remove $job" 0 "$status"
done
is 'nothing is left' '' "$(launchctl list 2> /dev/null | grep -F "$label")"

echo '---- what launchctl answers here'
sw_vers 2> /dev/null
absent=$(launchctl print "$domain/$label" 2>&1); echo "print, not loaded: $absent (exit $?)"
absent=$(launchctl bootout "$domain/$label" 2>&1); echo "bootout, not loaded: $absent (exit $?)"
echo "bootout, running: exit $bootout"
echo "bootstrap straight after it: $again"
echo "a missing program: $gone"
echo "a killed job: $killed"
grep -E '^	(state|pid|runs|path|last exit code) = ' <<< "$print"
finish

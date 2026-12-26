#!/usr/bin/env bash
# Tests remote-run with a stand-in ssh that runs the command on this machine.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/../../tools/assert.sh"
mkdir "$scratch/tmp" "$scratch/bin" "$scratch/dir with space"
cat > "$scratch/bin/ssh" <<'SSH'
#!/usr/bin/env bash
while [ "$1" = -o ]; do shift 2; done
host=$1; shift
echo "$host" >> "$SSH_LOG"
[ "$host" != unreachable ] || { echo "ssh: no route" >&2; exit 255; }
exec "${REMOTE_SHELL:-sh}" -c "$*"
SSH
chmod +x "$scratch/bin/ssh"
export TMPDIR="$scratch/tmp" PATH="$scratch/bin:$PATH" SSH_LOG="$scratch/ssh.log"
rr() { "$BASH" "$here/remote-run" "$@"; }

for shell in sh bash zsh; do
  command -v $shell > /dev/null || continue
  export REMOTE_SHELL=$shell
  run rr one <<< 'echo "a '"'"'quoted'"'"' \$x"; echo err >&2; exit 7'
  is "$shell: the script's status" 7 "$status"
  is "$shell: output is unchanged" "a 'quoted' \$x" "$out"
  is "$shell: errors stay on stderr" err "$err"
done
unset REMOTE_SHELL

run rr one <<< 'cat; echo still here'
is 'a command that reads standard input cannot swallow the script' 'still here' "$out"

run rr -C "$scratch/dir with space" one -- 'x y' "it's" '$HOME' '' <<< 'basename "$PWD"; printf "[%s]" "$@"'
is 'directory and arguments arrive as given' "dir with space
[x y][it's][\$HOME][]" "$out"

run rr -C '~/' one <<< 'pwd'
is 'the remote home can be named' "$(cd ~ && pwd)" "$out"

run rr -C /no/such/directory one <<< 'echo ran'
is 'a missing directory stops the run' '125:' "$status:$out"

started=$SECONDS
run rr -t 1 one <<< 'sleep 30 & echo $! > '"$scratch/child"'; sleep 30'
is 'a script over its limit ends with 124' 124 "$status"
is 'the limit is reported' 'remote-run: ended after 1 seconds' "$err"
is 'the limit is kept' yes "$([ $((SECONDS - started)) -lt 12 ] && echo yes)"
is 'its background processes end too' gone "$(kill -0 "$(cat "$scratch/child")" 2> /dev/null && echo alive || echo gone)"

run rr -t 60 one <<< 'exit 124'
is 'a script may use 124 itself' '124:' "$status:$err"

run rr a b c <<< 'echo out; echo err >&2'
is 'three hosts, all good' 0 "$status"
is 'every host is prefixed' "a: out
b: out
c: out" "$(sort <<< "$out")"
has 'stderr is prefixed as well' 'b: err' "$err"

run rr a unreachable c <<< 'exit 5'
is 'the first failure in host order is the status' 5 "$status"
has 'each host reports' 'remote-run: unreachable: exit 255' "$err"
run rr unreachable a <<< 'exit 0'
is 'an unreachable host is a failure' 255 "$status"

SECONDS=0
run rr one <<< 'sleep 20 & echo "$!"'
is 'a process left behind does not hold the caller' yes "$([ $SECONDS -lt 8 ] && echo yes)"
is 'and is ended with the script' gone "$(kill -0 "$out" 2> /dev/null && echo alive || echo gone)"

run rr one <<< 'umask'
is "the script keeps the host's umask" "$(umask)" "$out"

run rr -t 08 one <<< 'echo ok'
is 'a leading zero is a decimal number' ok "$out"

# Interrupted: end the client, then look at whether the script got to its last line.
unique=$((100000 + $$)) # no other test run has this limit
for how in "TERM 130 one" "TERM 130 one two" "KILL 137 one" "KILL 137 one two"; do
  read -r signal expected hosts <<< "$how"
  rm -f "$scratch/began" "$scratch/finished"
  # shellcheck disable=SC2086
  "$BASH" "$here/remote-run" -t "$unique" $hosts <<< "touch '$scratch/began'; sleep 4; touch '$scratch/finished'" > /dev/null 2>&1 &
  client=$!
  until [ -e "$scratch/began" ]; do sleep 0.1; done
  kill "-$signal" "$client"
  wait "$client" 2> /dev/null
  is "a client ended by $signal ($hosts)" "$expected" $?
  sleep 5
  is "and its script stops ($signal, $hosts)" no "$([ -e "$scratch/finished" ] && echo yes || echo no)"
done

cat > "$scratch/bin/ssh" <<'SSH'
#!/usr/bin/env bash
while [ "$1" = -o ]; do shift 2; done
shift
head -c 20 | sh -c "$*"
SSH
run rr one <<< "touch '$scratch/truncated-ran'; echo a script longer than twenty bytes"
is 'a script that arrives cut off is not run' '125:no' "$status:$([ -e "$scratch/truncated-ran" ] && echo yes || echo no)"
has 'and the reason is given' 'only part of the script arrived' "$err"

run rr one < /dev/null
is 'an empty script is refused' 2 "$status"
run rr -t soon one <<< 'true'
is 'a limit that is not a number is refused' 2 "$status"
run rr <<< 'true'
is 'no host is refused' 2 "$status"

is 'no timers are left behind' '' "$(ps -ef | grep "[s]leep $unique")"
# A killed client cannot delete its own files, so only what the hosts leave behind is looked for.
is 'no files are left behind' '' "$(cd "$TMPDIR" && ls -d remote-run.*/late 2> /dev/null)"
finish

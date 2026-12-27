# machine-lock

Lets one job at a time, or N, use something that several jobs on a computer share: a simulator, an emulator, a phone, a folder, a build that takes the whole machine.

It is one Bash file for macOS and Linux. macOS has no `flock` command, and the usual lock made of a folder with a process number in it has two faults that this one does not: two waiting jobs can both clear a dead job's lock, and the second then removes the lock the first has just taken, and a job that dies before it writes its number blocks everybody for good.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/machine-lock@1.0.1/packages/machine-lock/machine-lock -o ~/.local/bin/machine-lock
chmod +x ~/.local/bin/machine-lock
```

## Use

Around a command:

```sh
machine-lock run simulator --owner "agent 2" --wait 45m -- xcodebuild test -scheme App
```

```text
machine-lock: waiting for simulator, place 1 in the queue: agent 1 has held it for 1s (pid 7644: sleep 6)
```

For the rest of a script, however it ends:

```bash
machine-lock acquire simulator --for $$ --wait 45m || exit
```

Who has it:

```text
$ machine-lock who simulator
held     3s       pid 7644    agent 1: sleep 6
waiting  2s       pid 7768    agent 2: echo my turn
```

| Call | What it does |
| --- | --- |
| `run NAME [options] -- COMMAND...` | Waits for a turn, runs the command and gives the turn back |
| `acquire NAME --for PID [options]` | Waits for a turn and holds it until the process PID ends. In a script, `--for $$` |
| `release NAME --for PID` | Gives that turn back sooner |
| `who NAME` | Prints who holds it and who waits. Exits with 0 when somebody holds it and 1 when it is free |

| Option | What it does |
| --- | --- |
| `--slots N` | How many may hold it at once (default 1). Every caller of a name must say the same number |
| `--wait TIME` | Gives up after `90s`, `30m` or `2h`. `0s` does not wait at all. Without it, waits as long as it takes |
| `--owner TEXT` | Who you are, for `who` and for those that wait (default `$MACHINE_LOCK_OWNER`, or your user name) |
| `--gap TIME` | Lets this much time pass between the start of one turn and the next, for programs that must not start together |
| `--help`, `--version` | |

| Exit code | Meaning |
| --- | --- |
| the command's own | From `run` |
| 75 | The time in `--wait` passed |
| 2 | Wrong use |
| 3 | Neither flock nor perl is installed, or neither can lock a file here |

## Rules it keeps

- The lock is the system's own, `flock`, held by a running process. It is free the moment that process is gone, also after `kill -9` or a crash, and nothing has to decide whether a lock is stale.
- Turns go in the order the callers came, to the second. A caller that dies while it waits loses its place.
- A job that has a turn may ask again, itself or through a script it calls. It goes on at once, and only the first one gives the turn back.
- What the command leaves running, such as a booted simulator, does not keep the turn.
- `kill` and Ctrl-C on `run` go on to the command, and the turn stays taken until the command has really ended. That holds for a command that became root, as with `sudo`, too: it takes no signal from you, so `machine-lock` names it and keeps the turn until it ends by itself.
- The command gets no input from a terminal. Piped input is its own.

The files are in `$MACHINE_LOCK_HOME`, by default `~/.local/state/machine-lock`. Leave them there: removing a lock file while it is held lets a second job in. Other programs can use the same lock with `flock` on `NAME.1.lock`, or on `NAME.1.lock` to `NAME.N.lock` with N slots.

## Limits

- One user account. Jobs of another account do not see each other's turns, even in a shared `$MACHINE_LOCK_HOME`.
- One computer, and a local disk. It is not a lock between computers.
- A waiting job looks once or twice a second, so a turn passes to the next within a second.
- When `machine-lock run` itself is killed with `kill -9`, its command goes on and the turn is free.
- `acquire` leaves a small process in the background that looks once a second whether PID is still there.
- Works on macOS and Linux, with Bash 3.2 or later. It also works in Git Bash on Windows with the perl that comes with it, but starting programs is slow there, so `--wait 0s` takes a few seconds. Windows programs do not see the lock.

## License

MIT

# run-limited

Runs a command and stops it, with everything it started, when it passes a time limit, uses too much memory, or the computer runs low on memory.

A stock Mac has no `timeout`, and the usual stand-in, `perl -e 'alarm ...; exec ...'`, stops only the command itself: the compiler, browser or ssh it started goes on. GNU `timeout` has no memory limit. This is one Bash file that does both, on macOS and Linux.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/run-limited@1.0.1/packages/run-limited/run-limited -o ~/.local/bin/run-limited
chmod +x ~/.local/bin/run-limited
```

## Use

```sh
run-limited --time 2s --memory 4G --report report.txt -- sh -c 'echo building; sleep 60'
```

```text
building
run-limited: over its limit of 2s; stopped: sh -c echo building; sleep 60
```

It exits with 124, and `report.txt` holds:

```text
exit=124
seconds=3
peak_mb=3
stopped=time
```

| Option | What it does |
| --- | --- |
| `--time TIME` | Stops the command after `90s`, `20m`, `2h` or `1d` |
| `--memory SIZE` | Stops it when it and everything it started use more than `512M` or `4G` together |
| `--min-free N` | Stops it when less than N percent of the computer's memory is free, whoever uses it |
| `--grace TIME` | How long it gets to end by itself after TERM, before KILL (default `5s`) |
| `--report FILE` | Writes the exit code, the seconds, the peak memory in MB, and what stopped it: `time`, `memory`, `min-free`, `signal` or `none` |
| `--help`, `--version` | |

At least one of `--time`, `--memory` and `--min-free` is needed.

| Exit code | Meaning |
| --- | --- |
| the command's own | It ended within its limits |
| 124 | It passed `--time` |
| 137 | It passed `--memory` or `--min-free` |
| 125 | `run-limited` itself failed or was used wrongly |
| 126, 127 | The command cannot be run, or does not exist |

GNU `timeout` uses the same codes.

## Rules it keeps

- A limit stops the command's process group, everything that descends from it, and processes that it moved to a session of their own, as browsers and daemons do. Each is known by its number and its start time, never by its name.
- Ctrl-C and `kill` on `run-limited` stop the command the same way.
- A command that ends within its limits is not touched, and neither is what it left running.
- The command's output and piped input are its own. It gets no input from a terminal, because a program in the background that reads a terminal is paused, and would hang until its limit.

## Limits

- It is watched from outside. Memory is looked at twice a second, so a limit can be passed for a moment, and `--time` is a second late at most.
- A process that leaves for a session of its own and loses its parent between two looks is not found. Looks are 5 seconds apart, or half a second with a memory limit.
- The memory counted is what `ps` calls RSS. Memory that several processes share is counted for each, and on a Mac compressed memory is not counted. Add `--min-free` to guard a Mac against a runaway.
- A command that becomes root, as with `sudo`, takes no signal from you, so no limit can end it. `run-limited` gives up five seconds after the KILL, says which process still runs, and exits with 124, 137 or the signal's code all the same. Put the limit inside instead: `sudo run-limited --time 20m -- command`.
- Under `nohup`, or in any shell that ignores HUP, a HUP does not end the command either. A TERM does.
- When `run-limited` itself is killed with `kill -9`, the command goes on without a limit.
- macOS removes `DYLD_*` variables whenever a system program such as `/bin/bash` starts. Set them in a script that is the command.
- Works on macOS and Linux, with Bash 3.2 or later. It does not work in Git Bash on Windows: the `ps` there cannot list what it needs, and it stops with exit code 125 before it starts the command.

## License

MIT

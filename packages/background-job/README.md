# background-job

Starts a command that outlives the shell, waits for it, and returns its exit status. It works on this machine or, over ssh, on another one that has nothing installed.

```sh
background-job start build -- make -j8
background-job wait build
```

A loop that waits for a marker in a log never ends when the job crashes before it writes the marker. `wait` watches the process as well as the result, so a job that dies is reported as dead.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/background-job@1.1.1/packages/background-job/background-job -o ~/.local/bin/background-job.new
chmod +x ~/.local/bin/background-job.new
mv ~/.local/bin/background-job.new ~/.local/bin/background-job
```

These lines also update an older version while its jobs run. Records and running jobs of 1.0.0 and 1.1.0 work with 1.1.1.

## Use

| Command | What it does |
| --- | --- |
| `start [-t seconds] [-i seconds] name -- command...` | Runs the command in the background. `-t` ends it after that long, `-i` when it has printed nothing for that long |
| `start [-t seconds] [-i seconds] name < script` | Runs a Bash script from standard input in the background |
| `start ... -e name -- command... < environment` | Reads `KEY=value` lines from standard input into the command's environment |
| `wait [-t seconds] [-n lines] name` | Waits, prints the end of the log and exits with the job's status. Gives up after 100 seconds unless `-t` says otherwise, and the job keeps running |
| `status name` | Prints the state and exits like `wait`, without waiting |
| `log [-n lines] [-f] name` | Prints the end of the log. `-f` goes on until the job ends |
| `stop name` | Ends the job and every process it started |
| `list` | Prints the state of every job |
| `remove name` | Deletes the record of a job that is not running |
| `prune [-d days]` | Deletes the records of jobs that ended more than 7 days ago, or `-d` days ago. `-d 0` deletes all that are not running |

| Exit status of `wait` and `status` | Meaning |
| --- | --- |
| The job's own | The job finished |
| 3 | There is no job with that name |
| 124 | The job is still running, or its own limit, `-t` or `-i`, ended it. The printed state says which |
| 125 | The job ended without leaving a status: it was killed, or the machine restarted |
| 143 | The job was stopped |

Starting a job under a name that has finished replaces its record. A name that is running is refused.

### On another host

`--on host` goes first. The host needs Bash and an ssh server, and the script is sent along each time:

```sh
background-job --on build-host start build <<'EOF'
cd ~/project && make -j8
EOF
background-job --on build-host wait -t 3600 build
```

`wait` goes on when the connection drops, for as long as its `-t` allows and at most 30 minutes without an answer. When the host cannot be reached at all, the exit status is 255, which is ssh's own. `$BACKGROUND_JOB_SSH` replaces `ssh`, for example `ssh -p 2222`. A host that asks for a password is refused, as in [`remote-run`](../remote-run).

A host that has `background-job` installed can also be used without `--on`, with nothing to quote twice:

```sh
ssh build-host background-job wait build
```

### Secrets

```sh
printf 'SIGNING_PASSWORD=%s\n' "$password" |
  background-job --on build-host start -e release -- make release
```

The values go into the command's environment and into no file and no argument list. The command line and the log are kept, so keep secrets out of both.

## What ends with a job

- `stop` and the limits end the job's process group, everything that descends from it, and processes that moved to a session of their own. Each gets a TERM signal and, two seconds later, a KILL.
- A process is known by its id and its start time, so nothing of another program is ended after a restart, when the ids belong to others.
- What a finished job leaves in the background keeps running.
- When a job is reported as ended without a status, some of it may still run. `stop` ends that too.

## Limits

- A command that becomes root, as with `sudo`, takes no signal from you, so neither `stop` nor a limit can end it. The job is then given up after about 15 seconds, and its state and log name the process that still runs: `build: stopped, but could not end process 4711, exit 143`.
- Records are in `~/.background-jobs`, or in `$BACKGROUND_JOB_DIR`. They are readable only by you and hold the command line and the log. With `--on` they are on the host, in its own folder.
- Jobs do not start again after a restart of the machine.
- The processes of a job are looked at every two seconds while it runs. One that leaves for a session of its own and loses its parent between two looks is not found. For the same reason `-i` may be a few seconds late.
- A program that saves up its output looks silent to `-i`. Use the program's own option to print at once.
- A job is recognised by its process id and start time, so `ps` has to work. A sandbox that blocks `ps` gets an error.
- Over ssh a command gets ssh's short `PATH`, on macOS without Homebrew. Use `bash -lc '...'`, or set `PATH` in the script.
- Jobs run on macOS and Linux. In Git Bash on Windows only `--on` works: `start`, `stop`, `status` and `wait` for a job on Windows itself fail, because its `ps` lacks the options they need.

## License

MIT

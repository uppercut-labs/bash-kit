# background-job

Starts a command that outlives the shell, waits for it, and returns its exit status.

```sh
background-job start build -- make -j8
background-job wait build
```

A loop that waits for a marker in a log never ends when the job crashes before it writes the marker. `wait` watches the process as well as the result, so a job that dies is reported as dead.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/background-job@1.0.0/packages/background-job/background-job -o ~/.local/bin/background-job
chmod +x ~/.local/bin/background-job
```

## Use

| Command | What it does |
| --- | --- |
| `start [-t seconds] name -- command...` | Runs the command in the background. `-t` ends it after that long |
| `start [-t seconds] name < script` | Runs a Bash script from standard input in the background |
| `wait [-t seconds] [-n lines] name` | Waits, prints the end of the log and exits with the job's status. Gives up after 100 seconds unless `-t` says otherwise, and the job keeps running |
| `status name` | Prints the state and exits like `wait`, without waiting |
| `log [-n lines] name` | Prints the end of the log |
| `stop name` | Ends the job and every process in its group |
| `list` | Prints the state of every job |
| `remove name` | Deletes the record of a job that is not running |

It works over ssh, with nothing to quote twice:

```sh
ssh build-host background-job start build <<'EOF'
cd ~/project && make -j8
EOF
ssh build-host background-job wait build
```

| Exit status of `wait` and `status` | Meaning |
| --- | --- |
| The job's own | The job finished |
| 3 | There is no job with that name |
| 124 | The job is still running, or its own time limit ended it. The printed state says which |
| 125 | The job ended without leaving a status: it was killed, or the machine restarted |
| 143 | The job was stopped |

Starting a job under a name that has finished replaces its record. A name that is running is refused.

## Limits

- Records are in `~/.background-jobs`, or in `$BACKGROUND_JOB_DIR`. They are readable only by you and hold the command line and the log.
- Jobs do not start again after a restart of the machine.
- A process that moves to a group of its own is not ended by `stop` or by the time limit.
- A job is recognised by its process id and start time, so `ps` has to work. A sandbox that blocks `ps` gets an error.
- macOS and Linux only. Git Bash on Windows lacks the `ps` options it needs.

## License

MIT

# bash-kit

Small, focused Bash commands from Uppercut Labs. Every command started at version 1.0.0 and is released as a git tag `<name>@<version>` in this repository. Each one is a single file with no dependencies on the others.

| Command | What it does | Runs on |
| --- | --- | --- |
| [`remote-run`](packages/remote-run) | Runs a Bash script on one or more hosts over ssh, with a time limit and the script's own exit status | From macOS, Linux and Git Bash on Windows, to macOS and Linux |
| [`background-job`](packages/background-job) | Starts a command that outlives the shell, here or on another host, waits for it, and returns its exit status | macOS and Linux; from Git Bash with `--on` |
| [`run-limited`](packages/run-limited) | Runs a command and stops it, with everything it started, at a time or memory limit | macOS and Linux |
| [`machine-lock`](packages/machine-lock) | Lets one job at a time, or N, use something that several jobs on a computer share | macOS, Linux and Git Bash |
| [`launchd-job`](packages/launchd-job) | Installs, restarts, checks, runs and removes a launchd job you own, and watches it come up | macOS |
| [`download-pinned`](packages/download-pinned) | Downloads a file over https and keeps it only if its SHA-256 is the pinned one | macOS, Linux and Git Bash |
| [`managed-copies`](packages/managed-copies) | Ties files copied from another repository to their version, and merges newer versions with local edits | macOS, Linux and Git Bash |
| [`env-file`](packages/env-file) | Reads named keys from a .env file without printing a value, and runs a command with only those keys | macOS, Linux and Git Bash |

Two files are for sourcing in a script of your own:

| File | What it gives a script | Runs on |
| --- | --- | --- |
| [`shell-basics.sh`](packages/shell-basics) | Stop with a message, check for tools, help from the script's header, temporary folders that are removed, and more | macOS, Linux and Git Bash |
| [`step-runner.sh`](packages/step-runner) | Runs checks by name with logs, limits and skips, and ends with one table and one exit code | macOS, Linux and Git Bash |

All work with Bash 3.2, the version macOS ships, and later. Each README says what does not work in Git Bash on Windows.

## Working in this repo

You need [ShellCheck](https://www.shellcheck.net):

```sh
tools/check.sh
```

`BASHES="/bin/bash /opt/homebrew/bin/bash" tools/check.sh` runs the tests under more than one Bash. Some tests need `curl`, `openssl`, `unzip`, `git`, `jq` and `python3`; those that would use `zip`, `perl` or `zsh` are left out when it is missing.

`tools/release_gate.py` is the one file that is not Bash: a Python 3 script that scans the source, the history and the released file. See [RELEASING.md](RELEASING.md) for how a version is released.

## License

MIT

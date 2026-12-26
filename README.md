# bash-kit

Small, focused Bash commands from Uppercut Labs. Every command started at version 1.0.0 and is released as a git tag `<name>@<version>` in this repository. Each one is a single file with no dependencies on the others.

| Command | What it does | Runs on |
| --- | --- | --- |
| [`remote-run`](packages/remote-run) | Runs a Bash script on one or more hosts over ssh, with a time limit and the script's own exit status | From macOS, Linux and Git Bash on Windows, to macOS and Linux |
| [`background-job`](packages/background-job) | Starts a command that outlives the shell, waits for it, and returns its exit status | macOS and Linux |

Both work with Bash 3.2, the version macOS ships, and later.

## Working in this repo

You need [ShellCheck](https://www.shellcheck.net):

```sh
tools/check.sh
```

`BASHES="/bin/bash /opt/homebrew/bin/bash" tools/check.sh` runs the tests under more than one Bash.

`tools/release_gate.py` is the one file that is not Bash: a Python 3 script that scans the source, the history and the released file. See [RELEASING.md](RELEASING.md) for how a version is released.

## License

MIT

# step-runner

Runs a project's checks by name from one Bash script. It times each check, keeps its log, carries on after a failure, skips with a reason, can run checks side by side, and ends with one table and one exit code.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/step-runner@1.0.1/packages/step-runner/step-runner.sh -o step-runner.sh
```

Copy it next to your scripts and commit it. The file keeps its `.sh`, because it is sourced and not run. Its second line says which version you have.

## Use

```bash
#!/usr/bin/env bash
# check.sh: everything that has to pass before a merge.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/step-runner.sh"

no_debug_prints() { ! grep -rn "DEBUG" src; }

steps_begin
step_bg "style" -- no_debug_prints
step "build" --limit 10m -- sh -c 'echo compiling; sleep 1; test -f src/main.c'
step "tests" --after "build" -- ./out/tests
step "refuses a bad file" --expect fail --output "not a PNG" -- sh -c 'echo "a.txt: not a PNG" >&2; exit 1'
step "iOS build" --needs xcodebuild -- xcodebuild -scheme App
steps_end
```

```text
==> build
FAIL  style (0s): exit 1
    src/a.c:1:// DEBUG
FAIL  build (1s): exit 1
    compiling
skip  tests: needs build, which failed
==> refuses a bad file
pass  refuses a bad file (0s)
skip  iOS build: xcodebuild is not installed

FAIL     0s  style: exit 1
FAIL     1s  build: exit 1
skip         tests: needs build, which failed
pass     0s  refuses a bad file
skip         iOS build: xcodebuild is not installed
1 passed, 2 failed, 2 skipped in 1s
logs: /tmp/steps.P6Kl02
```

| Call | What it does |
| --- | --- |
| `steps_begin` | Starts the run. `--logs DIR` keeps every log in `DIR`, `--json FILE` writes the results for another program, `--jobs N` limits how many `step_bg` steps run at once |
| `step NAME [options] -- COMMAND...` | Runs a step and waits for it |
| `step_bg NAME [options] -- COMMAND...` | Runs a step beside the ones after it |
| `step_skip NAME REASON` | Records a step that was left out |
| `steps_end` | Waits for the rest, prints the table and returns the result |

| Option of a step | What it does |
| --- | --- |
| `--after STEP` | Skips this step unless `STEP` passed. Waits for `STEP` when it is still running |
| `--needs TOOL` | Skips this step when `TOOL` is not installed |
| `--limit TIME` | Stops the step after `90s`, `20m` or `2h` and counts it as failed |
| `--expect CODE` | The exit code that passes: a number, or `fail` for any but 0 |
| `--output REGEX` | The step's output must also match this extended regular expression |

`steps_end` returns 0 when at least one step passed and none failed, and 1 otherwise. Wrong use, such as an unknown option, exits with 2.

The JSON file is written by `steps_end`; `steps_begin` removes an older one. It is `{"ok", "passed", "failed", "skipped", "seconds", "logs", "steps": [{"name", "status", "exit", "seconds", "reason"}]}`, with `status` one of `pass`, `fail` and `skip`. `exit` is `null` for a step that was skipped or could not be stopped.

## Rules it keeps

- A run that checked nothing is not a pass, and neither is a script that ends before `steps_end`.
- Skipped steps are counted apart from passed ones, each with its reason.
- `step` always returns 0, so `set -e` in the script does not end the run at the first failure. Use `--after` for a step that makes no sense without another.
- The command may be a function of the script. It runs in a subshell, so its `exit`, `cd` and variables do not reach the script. The script's `set -e` works inside it: the function stops at its first error.
- Each command has its own process group and no standard input. Its limit, Ctrl-C and `kill` end the whole group, first with TERM and after 5 seconds with KILL.
- Logs are kept when a step fails, or always with `--logs`. In that folder only the runner's own old files are replaced.

## Limits

- A command that becomes root, as with `sudo`, takes no signal from you, so its limit cannot end it. The step then fails at its limit, names the process that still runs, and the run goes on.
- A process that a step moves to a session of its own is not in the step's group, and is not stopped with it.
- A step gets no terminal, so it cannot ask a question. Its output shows up when it fails; until then, follow its file in the `--logs` folder.
- The script's own EXIT trap must be set before `steps_begin`. It still runs, first.
- Works on macOS and Linux, with Bash 3.2 or later. It also works in Git Bash on Windows.

## License

MIT

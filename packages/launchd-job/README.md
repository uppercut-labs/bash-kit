# launchd-job

Installs, restarts, checks, runs and removes a launchd job you own.

```sh
launchd-job install --keep-alive com.example.server -- ~/bin/server --port 8080
```

`launchctl bootout` returns before the old job is gone, and a `bootstrap` right after it fails with `5: Input/output error`, which leaves you with no job at all. `install` and `restart` wait until the old job is gone, load the new one, and watch it come up. When it doesn't, you see its exit status and what it wrote to its log.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/launchd-job@1.0.0/packages/launchd-job/launchd-job -o ~/.local/bin/launchd-job
chmod +x ~/.local/bin/launchd-job
```

It needs macOS 12 or later (for `plutil -extract ... raw`). It is one file for the Bash that macOS ships (3.2) and later, and uses `launchctl`, `plutil` and `curl`, which are there already.

## Use

```console
$ launchd-job install --daily-at 02:00 com.example.report -- ~/bin/report.sh
com.example.report: created
com.example.report: not running (gui/501)
$ launchd-job run com.example.report
config.json is missing
$ echo $?
4
$ launchd-job install --keep-alive --adopt-existing com.example.report -- ~/bin/report.sh
launchd-job: com.example.report did not come up: it ended with exit 4
launchd-job: its log since then (/Users/me/Library/Logs/com.example.report.log):
config.json is missing
```

| Command | What it does |
| --- | --- |
| `install [option]... label -- command [argument...]` | Writes the property list and replaces the job |
| `restart label` | Loads the property list that is there again, also after `stop` |
| `stop label` | Takes the job out and waits until it is gone. It loads again at the next sign-in or start |
| `status label` | Prints the state, the process id and the last exit status |
| `log [-n lines] label` | Prints the end of its log |
| `run [--time-limit seconds] label` | Starts an installed job now, waits for it and returns its status |
| `once [option]... -- command [argument...]` | Runs a command one time under launchd and returns its output and status |
| `remove label` | Stops the job and deletes its property list. The log stays |

`once` is for a command that needs the desktop session while you are connected over ssh: there the login keychain is open, so signing works.

| Option of `install` | What it does |
| --- | --- |
| `--at-load` | Runs when it is loaded: now, and at each sign-in or start |
| `--keep-alive` | Runs always. launchd starts it again whenever it ends |
| `--restart-on-failure` | The same, but a run that exits with 0 is left alone |
| `--repeat-every n` | Runs every `n` seconds |
| `--daily-at HH:MM` | Runs at this local time each day. Can be repeated |
| `--domain gui` | Runs as you while you are signed in at the desktop. The default |
| `--domain user` | Runs as you, also without a desktop |
| `--domain system --user name` | Runs as that account from the moment the Mac starts. Needs sudo |
| `--env NAME=value`, `--env NAME` | Sets a variable. A name alone takes the value from your environment |
| `--directory path`, `--log file` | The working directory, and where the output goes (default `~/Library/Logs/<label>.log`) |
| `--set KEY=value` | Any other single value of a launchd property list, such as `Nice=10` |
| `--health url` | Also waits until this address answers |
| `--wait seconds` | How long it may take to come up (default 30) |
| `--unload-wait seconds` | How long the old job may take to go (default 70) |
| `--adopt-existing` | Replaces a job with this label that runs another command |
| `--dry-run` | Prints the property list and changes nothing |

`once` takes `--domain`, `--user`, `--env`, `--directory`, `--set` and `--time-limit`, and starts in the current directory with your `PATH`.

It works over ssh with nothing installed there:

```sh
ssh mac bash -s -- status com.example.report < launchd-job
```

| Exit status | Meaning |
| --- | --- |
| 0 | It worked. For `status`: loaded, and the last run did not fail |
| 1 | It was refused, or the job did not come up. For `status`: the last run failed |
| 2 | Wrong use |
| 3 | There is no such job |
| 4 | The property list is there, but the job is not loaded, for example because nobody is signed in |
| 124, 125 | From `run` and `once`: the time limit passed, or nobody can say how it ended |
| Any other | From `run` and `once`: the command's own. `run` gives 128 plus the signal when a signal ended it, such as 134 for a program that aborts |

## What it holds to

- **A label is replaced only when you own it.** The file is yours, holds that label, runs as the same account and runs the same command. Otherwise nothing changes. `--adopt-existing` skips the check on the command and on where the job was loaded from. `remove` takes only what `launchd-job` installed, or `--adopt-existing`.
- **The old job is not lost.** The new property list is written beside the old one and checked before anything is stopped. When launchd refuses it, the old one goes back and is loaded again. An interrupt or a lost ssh connection in between, also during `restart`, waits until there is a job.
- **Up means up.** A job that starts at load has to end with 0 or be the same process for 3 seconds, and one with `--keep-alive` has to stay. A job that crashes later than that is seen by `status`, not by `install`.
- **One copy.** A job that moves between `gui` and `user` leaves the domain it was in.

These are the rules of the PowerShell module [OwnedTask](https://github.com/uppercut-labs/ps-kit/tree/main/packages/owned-task), which does this for Windows Task Scheduler.

## Limits

- launchd gives a job `PATH=/usr/bin:/bin:/usr/sbin:/sbin`. The program itself is stored with its full path. For anything it starts, use `--env PATH=...`.
- Values of `--env` are in the property list, which for a job of yours only you can read, and for a system job everybody.
- Programs, folders and logs on the Desktop, in Documents or on another disk can be closed to a job. launchd then gives exit 78, or the program cannot read its files.
- A `--domain user` job may not load by itself after the Mac restarts. Check it once with `status`, and use `system` for a job that has to be there.
- `--domain system` was tested against a stand-in for `launchctl` only, not with the real one.
- To turn a job of an account into a system job, remove it first.
- On macOS 27 a job of your account that has no `--set ExitTimeOut=n` gets 5 seconds to end before it is killed, and never more than 60, whatever `n` is. That was measured and is not in Apple's manual page.
- Apple does not promise the format of `launchctl print`. Only its state, process id, runs, last exit code and path are read, and when the state is missing `install` says so and fails.

## Tests

```sh
/bin/bash packages/launchd-job/tests/mac.sh
/bin/bash packages/launchd-job/tests/test.sh
```

The first is for a Mac where you are signed in at the desktop, in Terminal or over ssh. It installs, replaces, breaks, runs and removes a few small jobs of its own with the real launchd, in the `gui` and `user` domains, and prints what `launchctl` answered. macOS may show a "Background items added" notice for them, which needs no answer.

The second runs on macOS and Linux and needs Python 3. It uses a stand-in for `launchctl` that starts real processes, and also covers system jobs and what is hard to bring about on a Mac, such as a launchd that refuses a job. The head of `tests/stand-in/launchctl` says where its answers come from.

## License

MIT

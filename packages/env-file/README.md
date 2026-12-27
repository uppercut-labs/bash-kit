# env-file

Reads named keys from a .env file without ever printing a value, and runs a command with just the keys that command needs. An error names only the key and the file.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/env-file@1.0.1/packages/env-file/env-file -o ~/.local/bin/env-file
chmod +x ~/.local/bin/env-file
```

## Use

Take this file as `keys.env`:

```sh
# services
export MAIL_KEY = "mail-111"   # the live one
MAP_KEY=map-222
WRITER_KEY='writer-333'
MAP_KEY=map-444
PHOTO_KEY=
```

```console
$ env-file check keys.env MAIL_KEY MAP_KEY PHOTO_KEY OTHER_KEY
MAIL_KEY: set
MAP_KEY: set (2 lines set it, the last one counts)
PHOTO_KEY: empty
OTHER_KEY: missing

$ env-file run keys.env MAIL_KEY MODEL_KEY=WRITER_KEY -- sh -c 'echo "${#MAIL_KEY} ${#MODEL_KEY} [$MAP_KEY]"'
8 10 []

$ env-file names keys.env
MAIL_KEY
MAP_KEY
WRITER_KEY
PHOTO_KEY
```

`run` replaces itself with the command, so signals, standard input and the exit code are the command's own. The values go into its environment and into no argument list or file. To send a key to another machine, pipe it from inside the command:

```sh
env-file run keys.env MAIL_KEY -- sh -c 'printf "%s\n" "$MAIL_KEY" | ssh host "read -r MAIL_KEY; export MAIL_KEY; ./job"'
```

Inside a script, source it:

```bash
. "$(command -v env-file)"
env_file_load keys.env MAIL_KEY MAP_KEY || exit 1
```

There is no command that prints a value, on purpose.

| Call | What it does |
| --- | --- |
| `env-file run FILE NAME... -- COMMAND` | Runs a command with those keys |
| `env-file check FILE NAME...` | Says which keys can be used |
| `env-file names FILE` | Lists the names. Refused when a line is malformed, because the lines after it could be part of a value |
| `env_file_load FILE NAME...` | After sourcing: sets shell variables, not exported |
| `env_file_find NAME [OVERRIDE [PLACE...]]` | After sourcing: puts the path in `ENV_FILE_PATH`. It is the variable named `OVERRIDE` when that is set, then the nearest file called `NAME` in the current folder or above, then each `PLACE`. A folder of that name, such as a Python environment called `.env`, is passed over |

| Exit status | Meaning |
| --- | --- |
| 0 | Done |
| 1 | A key or the file cannot be used |
| 2 | Wrong arguments |
| The command's own | From `run`, or 126 or 127 when the command cannot be started |

## The rule

| Line | Answer |
| --- | --- |
| `A=one two` | `one two`. Spaces and tabs around the value are dropped, nothing else is |
| `export A = one` | `one` |
| `A=pa#ss` | `pa#ss`. A `#` starts a note only after a space or tab |
| `A=one # note` | `one` |
| `A=" one # two "  # note` | <code>&nbsp;one # two&nbsp;</code>, as written between the quotes |
| `A='it "is"'` | `it "is"` |
| `A="C:\new"` | `C:\new`. A backslash is an ordinary character in both kinds of quotes |
| `A=$HOME` | `$HOME`. Nothing is expanded or run |
| `A="first` then `last"` | Two lines. A quoted value goes on until its quote closes |
| `A="one"two`, or a quote that never closes | `A is malformed`. Other keys can still be read |
| `A=` or `A=" "` | `A is empty` |
| `A=old`, later `A=new` | `new`. The last line counts, also when it is empty or malformed |

- A key is letters, digits and underscores and does not start with a digit. Any other line is skipped.
- The file is UTF-8. A byte order mark at the start is skipped, and lines end with LF, CRLF or CR. Anything else, such as the UTF-16 that Windows PowerShell's `>` writes, is refused.
- `env_file_load` takes a key from the environment when it is set and not blank there, and from the file otherwise. The file is not opened when the environment has every key. `run`, `check` and `names` look at the file alone.
- `WANTED=STORED` looks for `WANTED` in the environment and `STORED` in the file, and answers as `WANTED`. It is for a program that wants another name than the one the file uses.
- One error names every key that is missing, empty or malformed.
- A lookup with no names is an error. A name that is not a key name is refused without repeating it, because it may be a value in the wrong place.

It differs from Node's `util.parseEnv` and `--env-file`, which cut `A=pa#ss` to `pa`, turn `\n` in double quotes into a line break, keep a byte order mark as part of the first key, and read `A="one"two` as `one`.

The rule is written down as cases in [`cases/cases.json`](cases/cases.json), so a reader in another language can be tested against the same file. Its `tokens` group is for readers that can refuse a value that would not fit in an HTTP header, which this one does not do.

## Limits

- It reads. It does not write or change a .env file.
- It has no default file. The caller names it.
- Tracing with `bash -x` is off while it works. A script that traces itself still shows the values it uses afterwards.
- `env_file_load` is for Bash. Zsh can use `env-file run`.
- Works on macOS and Linux, with Bash 3.2 or later. It also works in Git Bash on Windows.

## License

MIT

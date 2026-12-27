# shell-basics

The functions most Bash scripts start with, in one file to copy: stop with a message, check that commands are installed, print the script's own header as help, a file's SHA-256 and time on macOS and Linux, a temporary folder that is removed, one value from an env file, and a marked block in a profile file.

It is one file on purpose. A script that is copied to another computer, piped over ssh or run in a container keeps working when the file goes with it.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/shell-basics@1.0.1/packages/shell-basics/shell-basics.sh -o shell-basics.sh
```

Copy it next to your scripts and commit it. The file keeps its `.sh`, because it is sourced and not run. Its second line says which version you have.

## Use

```bash
#!/usr/bin/env bash
# backup.sh: packs a folder and prints the archive's hash.
#
#   backup.sh FOLDER ARCHIVE
#
# Exit codes: 0 done, 2 wrong use, 3 a tool is missing
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/shell-basics.sh"

[[ "${1:-}" != --help ]] || { usage_from_header; exit 0; }
[[ $# -eq 2 ]] || die "give a folder and an archive (see --help)" 2
need tar gzip
make_temp_dir work
tar -czf "$work/new.tar.gz" -C "$1" .
mv "$work/new.tar.gz" "$2"
echo "$2 $(sha256_of "$2") $(env_value deploy.env BACKUP_HOST)"
```

```text
$ bash backup.sh photos
backup.sh: give a folder and an archive (see --help)
$ bash backup.sh photos p.tgz
p.tgz 9e6ff361b35e5090526f82a1ae16124cf370583c1ad2ed56ccd42c3b2ae42847 backup.example.com
```

| Function | What it does |
| --- | --- |
| `die MESSAGE [CODE]` | Prints `<script>: MESSAGE` to stderr and exits with `CODE` (default 1) |
| `need COMMAND...` | Exits with 3 and names every command that is not installed |
| `usage_from_header [FILE]` | Prints the comment at the top of the script, up to the first line that is not a comment |
| `sha256_of FILE` | Prints the SHA-256 in lower case |
| `mtime_of FILE` | Prints when the file last changed, in seconds since 1970 |
| `make_temp_dir VARIABLE` | Makes a temporary folder, puts its path in `VARIABLE` and removes it when the script ends, also after Ctrl-C or `kill` |
| `env_value FILE KEY` | Prints one value from a `KEY=value` file without running the file. Fails when the key is missing or empty |
| `marked_block FILE NAME` | Puts the text on stdin between `# >>> NAME >>>` and `# <<< NAME <<<` in `FILE`, in place of what was there. Empty text removes the block |

## Rules it keeps

- Sourcing it sets no shell option and no trap, and prints nothing. `make_temp_dir` sets the EXIT trap on its first call. A trap the script set before that still runs, first.
- `sha256_of`, `mtime_of`, `env_value` and `marked_block` print what is wrong and return 1. Under `set -e`, `value="$(env_value FILE KEY)"` then stops the script. `die` and `need` exit.
- `env_value` accepts `export`, one pair of quotes, spaces around `=`, Windows line ends and a byte order mark. A `#` starts a note only after a space; `pa#ss` is all value. A repeated key gives the last value and a warning. A missing or empty key fails, and so does a value whose quotes do not close at the end of its line, such as a private key over several lines. No message contains a value.
- `marked_block` replaces the file in one move, keeps its mode, follows a symbolic link instead of replacing it, and writes nothing when nothing changes. It refuses a file whose markers do not pair up, since there is no telling where the block ends.

## Limits

- Bash only. In zsh or sh it prints a message and returns 1.
- A script that sets its own EXIT trap after `make_temp_dir` replaces the clean-up, and must call `shell_basics_remove_temp_dirs` itself. So does a trap from before that ends with `exit`.
- Bash gives a loop at the end of a pipe no EXIT trap. Write `list | ( while ... )`, not `list | while ...`, when the loop makes a temporary folder. In Bash 3.2 the same goes for everything in a pipe or in the background: `( work ) &`, not `work &`.
- `need git` and `need python3` pass on a Mac without the Xcode command line tools, because macOS has stand-ins that only offer to install them.
- Works on macOS and Linux, with Bash 3.2 or later. All of it also works in Git Bash on Windows, where `marked_block` cannot keep a file's mode, because Windows has none.

## License

MIT

# managed-copies

Ties files that a project copies from another repository to the version they came from. A lock file records the source, the version and a hash for each file. One command says which copies were edited or are behind, and another brings in a newer version and merges it with the edits made here.

It is for what has no package manager: shell scripts, Godot addons, config and workflow files, dotfiles, C sources. It can also fetch pinned packages for a build without committing them, in place of a `fetch.sh` in every project.

It is one Bash file. Every source is a git repository, so git is there already, and git brings the hashing and the three-way merge. Bash comes with macOS, Linux and Git for Windows. So the same file works in a project that has only Python, only Node, or neither.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/managed-copies@1.0.1/packages/managed-copies/managed-copies -o ~/.local/bin/managed-copies
chmod +x ~/.local/bin/managed-copies
```

Needs git 2.26 or later. A project can also keep the script as one of its own managed copies, and `update` then renews it too:

```sh
managed-copies add managed-copies uppercut-labs/bash-kit packages/managed-copies/managed-copies --version managed-copies@1.0.1 --to tools/
```

## Use

```console
$ managed-copies add pads uppercut-labs/game-kit packages/ps2-multitap-pads --version ps2-multitap-pads@1.0.0 --to third_party/pads
pads ps2-multitap-pads@1.0.0 is in third_party/pads
```

Commit the files and `managed-copies.lock`. Later, after someone edited one of them:

```console
$ managed-copies check --remote
FAIL  pads ps2-multitap-pads@1.0.0
  edited: third_party/pads/include/mpad/mpad.h
  behind: ps2-multitap-pads@1.1.0 is out
managed-copies: 1 of 1 copies need a look
$ managed-copies update pads
pads  ps2-multitap-pads@1.0.0 -> ps2-multitap-pads@1.1.0
  updated: third_party/pads/CMakeLists.txt
  merged with the change here: third_party/pads/include/mpad/mpad.h
  added: third_party/pads/include/mpad/padr.h
  ...
```

If the edit is meant to stay, `accept pads` records it, and `check` passes until the file changes again. If it is a fix that belongs in the source, `diff pads` prints it as a patch for that repository:

```sh
managed-copies diff pads | git -C ../game-kit apply
```

Files that were copied by hand before are taken in with `--adopt`. Name the version they started from, and what differs is kept as a local edit that the next `update` merges.

### Packages for a build, not committed

```sh
managed-copies add ps2-multitap-pads uppercut-labs/game-kit packages/ps2-multitap-pads --version ps2-multitap-pads@1.1.0 --fetched
eval "$(managed-copies env)"     # sets PS2_MULTITAP_PADS to the folder, in bash or zsh
make PADS="$PS2_MULTITAP_PADS"
```

The files go to `.managed-copies/`, which git ignores, in one folder per commit. `env`, `path` and `sync` fetch what is missing and refuse a folder that was changed. To build against a checkout on this machine instead:

```sh
eval "$(managed-copies env --local uppercut-labs/game-kit="$HOME/src/game-kit")"
```

## Commands

| Command | What it does |
| --- | --- |
| `add NAME SOURCE PATH --version V --to DEST` | Copies a file or a folder and writes the lock. `SOURCE` is `owner/repo` on GitHub or any URL git can read. `V` is a tag, a branch or a commit |
| `add ... --adopt` | Does the same over files that are already there and differ. They stay as they are |
| `add ... --fetched` | Records a package that is fetched for builds and never committed |
| `check [NAME ...]` | Compares the files with the lock, without a network. Reports `edited`, `missing`, `added` and `not executable` |
| `check --remote` | Also reports `behind`, when the source has a newer release, and `moved`, when a tag names another commit now |
| `update [NAME ...]` | Moves to the newest release and merges local edits. `--version V` picks one, for one name. `--conflicts` writes both versions into a text file when the same lines changed |
| `diff NAME` | Prints the local edits as a patch against the source |
| `accept NAME` | Records the local edits as meant |
| `sync [NAME ...]` | Restores missing files and fetches what is not there. Leaves edits alone |
| `path NAME`, `env [NAME ...]` | Print where a copy is, as a path or as `export` lines. `--local SOURCE=DIR` points at a checkout |
| `remove NAME` | Deletes an unedited copy, or the folder of a fetched one, and its lock entry. `--keep-files` only forgets it |

Every command takes `--root DIR`. Without it, the project is the nearest folder upward with a lock.

| Exit code | Meaning |
| --- | --- |
| 0 | Done, or clean |
| 1 | A copy was changed, is incomplete or is behind. `diff` found something |
| 2 | The command could not run: wrong input, no network, a damaged lock, or nothing to check |
| 3 | An update met edits it could not merge, or something else in its way |

## Rules it keeps

- An update decides about every file of a copy before it writes one. If a file needs a person, that copy stays as it was.
- A file that only exists here is never written over, not even one that git ignores. When a new version brings a file of that name, the update stops and says so.
- The lock is written last, and each file is replaced with one rename. An update that was interrupted can be run again.
- The newest release is the tag with the same text before its number and the highest `x.y.z`: `pads@1.10.0` comes after `pads@1.9.0`. Pre-releases do not count. It is never lower than the version you have, also when the source deleted that tag. A copy at a branch follows the branch, and one at a commit stays there.
- A tag that names another commit than the lock is reported, not followed.
- The hashes are git's own blob ids, so a CRLF checkout of an LF file is not an edit, and the lock can be compared with the source without a clone.
- Files git ignores, and the `.uid` and `.import` files Godot writes, do not count as added.
- Nothing is written through a symbolic link, outside the project or into `.git`. A URL with a user name or token in it is refused, because the lock is committed.

## Limits

- Symbolic links and submodules in the source are refused. Git LFS files come over as their pointer text.
- Deleting a file of a copy is not an edit it can keep: `sync` and `update` bring the file back.
- Each command downloads the whole tree of each commit it needs, without history.
- Works on macOS and Linux, with Bash 3.2 or later. It also works in Git Bash on Windows, except for what Windows does not have: `check` cannot see that a file has lost its executable bit there.

## License

MIT

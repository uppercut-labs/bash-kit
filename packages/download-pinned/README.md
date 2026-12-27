# download-pinned

Downloads a file over https and keeps it only if its SHA-256 is the one you pinned. It can unpack a zip or tar archive too, and take a list of files.

It is one Bash file that needs only curl, for scripts that run before Python, Node or PowerShell is there: a container's first lines, a toolchain set-up, a build machine. It follows the same rules, in the same words, as the PowerShell module [DownloadVerified](https://github.com/uppercut-labs/ps-kit/tree/main/packages/download-verified), and reads the same list format as the Python package [uppercut-pinned-sources](https://github.com/uppercut-labs/game-kit/tree/main/packages/uppercut-pinned-sources).

The hash you pass is the trust decision. Take it from a source you trust, such as a release page or an earlier download you looked at, not from the download itself.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/download-pinned@1.0.1/packages/download-pinned/download-pinned -o ~/.local/bin/download-pinned
chmod +x ~/.local/bin/download-pinned
```

## Use

```sh
download-pinned \
  https://github.com/koalaman/shellcheck/releases/download/v0.10.0/shellcheck-v0.10.0.linux.x86_64.tar.xz \
  6c881ab0698e4e6ea235245f22832860544f17ba386442fe7e9d629f8cbedf87 \
  --unpack tools/shellcheck-0.10.0 --drop-top
```

The first run prints `unpacked tools/shellcheck-0.10.0`. Every later run prints `kept tools/shellcheck-0.10.0` and fetches nothing. With one digit of the hash changed:

```text
download-pinned: SHA-256 mismatch for 'https://github.com/...tar.xz': expected 7c881a..., got 6c881a.... The file was discarded.
```

| Call | What it does |
| --- | --- |
| `download-pinned URL SHA256 FILE` | Downloads to `FILE` |
| `download-pinned URL SHA256 [FILE] --unpack DIR` | Unpacks the archive into `DIR`. Without `FILE` the archive itself is not kept |
| `download-pinned --list LIST DIR` | Downloads every file `LIST` names into `DIR` |

| Option | What it does |
| --- | --- |
| `--drop-top` | Leaves out the one folder at the top of the archive that holds everything else |
| `--base-url URL` | With `--list`, the address that paths in the list are below |
| `--tries N` | How often to try a download that breaks off, or a server that is busy (default 3) |
| `--force` | Downloads even when `FILE` already has the pinned hash |
| `--help`, `--version` | |

A list has one file a line: the SHA-256, the name in `DIR`, and a URL or a path below `--base-url`. Blank lines and lines starting with `#` are skipped.

```text
# sha256 name location
708373b2af7fd07ac8de1500556006aaf904c41a99985a849cacc78874f38eac rocks.jpg Textures/rocks/rocks_1k.jpg
4084ddd6c57d76e05ac7de9f563077aabd77d07f6b03593d0930a3fc515494b4 sky.jpg https://example.com/files/sky.jpg
```

| Exit code | Meaning |
| --- | --- |
| 0 | Done: every file is in place with its pinned hash |
| 1 | The download failed or was refused |
| 2 | Wrong use, an address that is not https, or a hash that is not one |
| 3 | curl or unzip is not installed |

## Rules it keeps

- Only `https://` addresses, redirects included. Nothing is fetched before the address and the hash are checked, and with a list, every line of it.
- The download goes to a temporary name beside `FILE` and replaces `FILE` only after its hash matches. After a mismatch, a failure or Ctrl-C, what was at `FILE` before is still there and the temporary file is gone.
- A `FILE` that already has the pinned hash is kept. One with another hash is never used: it is downloaded again.
- `DIR` appears only when the archive is completely unpacked, so an interrupted run is never taken for an installed tool. It holds a file `.download-pinned` with the archive's hash, which is how a later run knows to keep it.
- `DIR` must be new, empty, or unpacked from this same archive. Put the version in the folder's name, or remove the folder to replace it.
- An archive with a rooted path, a drive letter or a `..` in an entry is refused before anything is written.
- A connection that breaks off, a 5xx, a 408 or a 429 is tried again. A 404 is not.

## Limits

- No signature checks, no resuming, and no option for a request header. A header on the command line would show in the process list.
- zip and tar archives only, with whatever compression the computer's `tar` reads.
- It trusts a folder's `.download-pinned` file and does not hash what was unpacked again.
- Works on macOS and Linux, with Bash 3.2 or later. It also works in Git Bash on Windows, but an archive that holds symbolic links usually cannot be unpacked there. It then stops with exit code 1 and keeps nothing.

## License

MIT

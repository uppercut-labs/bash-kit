# Releasing

Every command is versioned and released on its own. A release only goes out after the release gate passes on the source tree, the git history and the file that is released.

1. Change the version in the script's `--version` line, or in its second line when it is sourced, and in the install command in its README.
2. `BASHES="/bin/bash /opt/homebrew/bin/bash" tools/check.sh` on macOS. The pull request's checks cover Linux and Bash 3.2 on macOS.
3. `python tools/release_gate.py --artifact packages/<name>/<name>`, or `<name>.sh` for a file that is sourced
   - The gate runs [`uppercut-publish-scan`](https://github.com/uppercut-labs/py-kit/tree/main/packages/uppercut-publish-scan) and `gitleaks`. They look at every file of any size, at every commit, and at the files inside the artifact.
   - The gate needs [`uv`](https://docs.astral.sh/uv/), `gitleaks` on `PATH` or in `GITLEAKS`, and `RELEASE_GATE_DENYLIST` (a private file of strings that must never ship, kept outside this repo).
   - The gate also needs `RELEASE_GATE_ALLOWED_EMAILS`, a comma-separated list of the commit author and committer emails it accepts.
   - Exit code 0 is the only passing result.
4. Tag the commit `<name>@<version>` and push the tag.
5. Create a GitHub release for the tag with the script attached.
6. Refresh the kits catalog in the repository that builds kits.uppercut-labs.com and open a pull request there.

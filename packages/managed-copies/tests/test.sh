#!/usr/bin/env bash
# Tests for managed-copies, through its command line, against real git repositories in a temporary folder.
#
#   bash tests/test.sh
#
# Needs bash 3.2 or later and git. Uses no network. Exit 0 when every check passed, 1 when one did not.
# shellcheck disable=SC2016 # the test scripts expand their own variables
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
tool=$here/managed-copies
# TMPDIR ends with a slash on macOS, and the paths below are compared as text.
lab=$(mktemp -d "${TMPDIR:-/tmp}/managed-copies-tests.XXXXXX")
lab=$(cd "$lab" && pwd)
trap 'rm -rf "${lab:?}"' EXIT
# The tool starts with the first bash on PATH, so that has to be the one that runs these tests.
mkdir "$lab/bin"
ln -s "$BASH" "$lab/bin/bash"
export PATH="$lab/bin:$PATH"
export HOME=$lab/home GIT_CONFIG_NOSYSTEM=1
mkdir "$HOME"
git config --global user.name Test
git config --global user.email test@example.com
git config --global init.defaultBranch main
git config --global advice.detachedHead false

checks=0
failed=0
subject=

fail() {
  failed=$((failed + 1))
  echo "FAIL  $subject: $1"
  sed 's/^/      /' "$lab/output"
}

# run EXIT-CODE COMMAND...: keeps what it printed for the shows and hides checks.
run() {
  local want=$1 got=0
  shift
  "$@" >"$lab/output" 2>&1 </dev/null || got=$?
  checks=$((checks + 1))
  [ "$got" -eq "$want" ] || fail "exit $got, not $want, from ${*##*/}"
}

shows() {
  checks=$((checks + 1))
  grep -qF -- "$1" "$lab/output" || fail "did not say: $1"
}

hides() {
  checks=$((checks + 1))
  ! grep -qF -- "$1" "$lab/output" || fail "should not say: $1"
}

holds() {
  checks=$((checks + 1))
  grep -qF -- "$2" "$1" 2>/dev/null || fail "$1 does not hold: $2"
}

same() {
  checks=$((checks + 1))
  cmp -s "$1" "$2" || fail "$1 and $2 differ"
}

gone() {
  checks=$((checks + 1))
  [ ! -e "$1" ] || fail "$1 is still there"
}

is_true() {
  local label=$1
  shift
  checks=$((checks + 1))
  "$@" || fail "$label"
}

# A repository with one script, one Godot addon and one C package, each released on its own tags.
kit=$lab/kit
kit_url=file://$kit

release() {
  git -C "$kit" add -A
  git -C "$kit" commit -qm "$1"
  shift
  local tag
  for tag in "$@"; do git -C "$kit" tag "$tag"; done
}

make_kit() {
  git init -q "$kit"
  mkdir -p "$kit/tools" "$kit/addons/flash/art" "$kit/packages/pads/include" "$kit/packages/pads/src"
  printf '#!/bin/sh\n# greet 1.0.0\nname=$1\n\n\n\necho "hello $name"\n\n\n\nexit 0\n' >"$kit/tools/greet.sh"
  chmod +x "$kit/tools/greet.sh"
  printf '[plugin]\nname="Flash"\nversion="1.0.0"\n' >"$kit/addons/flash/plugin.cfg"
  printf 'extends Node\n\nfunc flash() -> void:\n\tpass\n' >"$kit/addons/flash/flash.gd"
  printf 'extends Node\n' >"$kit/addons/flash/old.gd"
  printf 'PNG\000one' >"$kit/addons/flash/art/a b.png"
  echo 'int pads(void);' >"$kit/packages/pads/include/pads.h"
  echo 'int pads(void) { return 1; }' >"$kit/packages/pads/src/pads.c"
  release 'Version 1' greet-v1.0.0 flash-v1.0.0 pads@1.0.0

  printf '#!/bin/sh\n# greet 1.9.0\nname=$1\n\n\n\necho "hello $name"\n\n\n\nexit 0\n' >"$kit/tools/greet.sh"
  release 'Greet 1.9.0' greet-v1.9.0
  printf '#!/bin/sh\n# greet 1.10.0\nname=${1:?who}\n\n\n\necho "hello $name"\n\n\n\nexit 0\n' >"$kit/tools/greet.sh"
  printf '[plugin]\nname="Flash"\nversion="1.1.0"\n' >"$kit/addons/flash/plugin.cfg"
  printf 'PNG\000two' >"$kit/addons/flash/art/a b.png"
  echo 'extends Node2D' >"$kit/addons/flash/new.gd"
  rm "$kit/addons/flash/old.gd"
  echo 'int pads(void) { return 2; }' >"$kit/packages/pads/src/pads.c"
  release 'Greet 1.10.0, flash 1.1.0, pads 1.1.0' greet-v1.10.0 flash-v1.1.0 pads@1.1.0
  git -C "$kit" tag greet-v2.0.0-beta.1
  git -C "$kit" tag -a greeter-v9.0.0 -m 'A package whose name starts the same way'
}

# A new project folder, made the current one.
project() {
  subject=$1
  cd "$lab"
  rm -rf "${lab:?}/project"
  git init -q "$lab/project"
  cd "$lab/project"
}

add_greet() { "$tool" add greet "$kit_url" tools/greet.sh --version "$1" --to scripts/greet.sh >/dev/null; }
add_flash() { "$tool" add flash "$kit_url" addons/flash --version flash-v1.0.0 --to game/addons/flash >/dev/null; }

make_kit

project 'add a file'
run 0 "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to scripts/
is_true 'greet.sh is not executable' [ -x scripts/greet.sh ]
run 0 scripts/greet.sh Ada
shows 'hello Ada'
holds managed-copies.lock 'version greet-v1.0.0'
holds managed-copies.lock "commit $(git -C "$kit" rev-parse 'greet-v1.0.0^{commit}')"
holds managed-copies.lock "file 100755 $(git -C "$kit" rev-parse greet-v1.0.0:tools/greet.sh) greet.sh"
run 0 "$tool" check
shows 'ok    greet greet-v1.0.0'
run 2 "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to other.sh
mkdir -p deep/er
cd deep/er
run 0 "$tool" check
cd ../..

project 'nothing to check is not a pass'
run 2 "$tool" check
shows 'no managed-copies.lock'
printf '# managed-copies lock, format 1. Commit this file.\n' >managed-copies.lock
run 2 "$tool" check
shows 'nothing to work on'
add_greet greet-v1.0.0
run 2 "$tool" check gret
shows "no copy named 'gret'"

project 'local edits show'
add_greet greet-v1.0.0
add_flash
echo '# mine' >>scripts/greet.sh
rm game/addons/flash/flash.gd
echo x >game/addons/flash/extra.gd
echo uid://x >game/addons/flash/flash.gd.uid
echo log >game/addons/flash/debug.log
echo '*.log' >.gitignore
run 1 "$tool" check
shows 'edited: scripts/greet.sh'
shows 'missing: game/addons/flash/flash.gd'
shows 'added: game/addons/flash/extra.gd'
hides '.uid'
hides 'debug.log'
run 0 "$tool" sync
shows 'restored game/addons/flash/flash.gd'
shows 'left as it is here: scripts/greet.sh'
holds scripts/greet.sh '# mine'
run 1 "$tool" check flash
hides 'missing'

project 'the executable bit is part of the copy'
add_greet greet-v1.0.0
chmod -x scripts/greet.sh
run 1 "$tool" check
shows 'not executable: scripts/greet.sh'
run 0 "$tool" sync
run 0 "$tool" check

project 'check --remote finds newer releases by number'
add_greet greet-v1.0.0
run 0 "$tool" check
hides 'behind'
run 1 "$tool" check --remote
shows 'behind: greet-v1.10.0 is out'
run 0 "$tool" update
shows 'greet-v1.0.0 -> greet-v1.10.0'
run 0 "$tool" check --remote
run 0 "$tool" update
shows 'greet is at greet-v1.10.0'
run 0 "$tool" update greet --version greet-v1.9.0
holds scripts/greet.sh '# greet 1.9.0'

project 'an update keeps a local edit'
add_greet greet-v1.0.0
sed 's/^exit 0$/exit 7/' scripts/greet.sh >edited && cat edited >scripts/greet.sh
run 0 "$tool" update
shows 'merged with the change here: scripts/greet.sh'
holds scripts/greet.sh 'exit 7'
holds scripts/greet.sh 'name=${1:?who}'
is_true 'the merged file lost its executable bit' [ -x scripts/greet.sh ]
run 1 "$tool" check
shows 'edited: scripts/greet.sh'

project 'an accepted edit stays accepted through an update'
add_greet greet-v1.0.0
run 2 "$tool" accept greet
sed 's/^exit 0$/exit 7/' scripts/greet.sh >edited && cat edited >scripts/greet.sh
run 0 "$tool" accept greet
run 0 "$tool" check
shows 'accepted local change in scripts/greet.sh'
run 0 "$tool" update
run 0 "$tool" check
holds scripts/greet.sh 'exit 7'
echo '# again' >>scripts/greet.sh
run 1 "$tool" check
shows 'edited: scripts/greet.sh'

project 'overlapping edits stop the update and change nothing'
add_greet greet-v1.0.0
sed 's/^name=.*/name=Bob/' scripts/greet.sh >edited && cat edited >scripts/greet.sh
cp scripts/greet.sh before
cp managed-copies.lock lock-before
run 3 "$tool" update
shows 'scripts/greet.sh changed here and in greet-v1.10.0, on the same lines'
same scripts/greet.sh before
same managed-copies.lock lock-before
run 3 "$tool" update --conflicts
holds scripts/greet.sh '<<<<<<< this project'
holds scripts/greet.sh 'name=Bob'
holds scripts/greet.sh '>>>>>>> greet-v1.10.0'
holds managed-copies.lock 'version greet-v1.10.0'

project 'a folder update adds, replaces and removes files'
add_flash
run 0 "$tool" update flash
shows 'added: game/addons/flash/new.gd'
shows 'removed: game/addons/flash/old.gd'
gone game/addons/flash/old.gd
same "game/addons/flash/art/a b.png" "$kit/addons/flash/art/a b.png"
run 0 "$tool" check --remote

project 'a folder update that cannot finish changes no file'
add_flash
echo '# keep me' >>game/addons/flash/old.gd
echo mine >game/addons/flash/new.gd
echo mine >>"game/addons/flash/art/a b.png"
run 3 "$tool" update
shows 'old.gd changed here and is gone in flash-v1.1.0'
shows 'new.gd is already here and flash-v1.1.0 brings its own'
shows 'a b.png changed on both sides and is not text'
holds game/addons/flash/plugin.cfg 'version="1.0.0"'
holds game/addons/flash/old.gd '# keep me'
run 3 "$tool" update --conflicts
holds game/addons/flash/plugin.cfg 'version="1.0.0"'

# A source of its own, whose files turn into folders and back.
shapes=$lab/shapes
shapes_url=file://$shapes
release_shapes() { git -C "$shapes" add -A && git -C "$shapes" commit -qm "$1" && git -C "$shapes" tag "shapes@$1"; }
git init -q "$shapes"
mkdir "$shapes/kit"
echo one >"$shapes/kit/first.txt"
echo one >"$shapes/kit/turns"
echo one >"$shapes/kit/Case.h"
release_shapes 1.0.0
echo two >"$shapes/kit/first.txt"
echo defaults >"$shapes/kit/local.cfg"
echo theirs >"$shapes/kit/first.txt.uid"
release_shapes 1.1.0
git -C "$shapes" rm -q kit/turns kit/local.cfg kit/first.txt.uid
mkdir "$shapes/kit/turns"
echo three >"$shapes/kit/turns/inner.txt"
echo three >"$shapes/kit/first.txt"
release_shapes 1.2.0
git -C "$shapes" rm -qr kit/turns
echo four >"$shapes/kit/turns"
echo four >"$shapes/kit/first.txt"
release_shapes 1.3.0
git -C "$shapes" mv kit/Case.h kit/case.h
release_shapes 1.4.0
add_shapes() { "$tool" add shapes "$shapes_url" kit --version "shapes@$1" --to kit >/dev/null; }

project 'an update never writes over a file that only exists here'
add_shapes 1.0.0
echo local.cfg >.gitignore
echo 'my settings' >kit/local.cfg
echo mine >kit/first.txt.uid
run 0 "$tool" check
run 3 "$tool" update shapes --version shapes@1.1.0
shows 'kit/local.cfg is already here and shapes@1.1.0 brings its own'
shows 'kit/first.txt.uid is already here'
holds kit/local.cfg 'my settings'
holds kit/first.txt.uid mine
holds kit/first.txt one
rm kit/local.cfg kit/first.txt.uid
run 0 "$tool" update shapes --version shapes@1.1.0
holds kit/local.cfg defaults

project 'a file becomes a folder and a folder a file'
add_shapes 1.0.0
run 0 "$tool" update shapes --version shapes@1.2.0
holds kit/turns/inner.txt three
run 0 "$tool" check
mkdir kit/turns/empty
run 0 "$tool" update shapes --version shapes@1.3.0
holds kit/turns four
run 0 "$tool" check

project 'what is in the way stops the update before it writes'
add_shapes 1.2.0
echo kit/turns/mine.txt >.gitignore
echo mine >kit/turns/mine.txt
run 3 "$tool" update shapes --version shapes@1.3.0
shows 'kit/turns is a folder here, with mine.txt in it'
holds kit/turns/mine.txt mine
holds kit/first.txt three
mkdir elsewhere
rm kit/turns/mine.txt
mv kit/turns elsewhere/turns
ln -s ../elsewhere/turns kit/turns
run 3 "$tool" update shapes --version shapes@1.3.0
shows 'kit/turns/inner.txt goes through a symbolic link'
holds elsewhere/turns/inner.txt three
holds kit/first.txt three

project 'a file whose name only changes case is still there'
add_shapes 1.3.0
# On a disk that ignores case both names are one file. Elsewhere a hard link stands in for that, with an rm that takes
# both names away.
if [ ! -e kit/case.h ]; then
  ln kit/Case.h kit/case.h
  # shellcheck disable=SC2016 # for the script that is written
  printf '#!/bin/sh\ncase "$*" in *kit/Case.h) %s -f kit/case.h ;; esac\nexec %s "$@"\n' "$(type -P rm)" "$(type -P rm)" >"$lab/bin/rm"
  chmod +x "$lab/bin/rm"
fi
run 0 "$tool" update shapes --version shapes@1.4.0
rm -f "$lab/bin/rm"
hash -r
holds kit/case.h one
run 0 "$tool" check

project 'a release tag that was deleted never leads to an older version'
git -C "$shapes" tag old@1.0.0 shapes@1.0.0
git -C "$shapes" tag old@1.1.0 shapes@1.1.0
"$tool" add old "$shapes_url" kit --version old@1.1.0 --to kit >/dev/null
git -C "$shapes" tag -d old@1.1.0 >/dev/null
run 1 "$tool" check --remote
shows 'old@1.1.0 is gone'
hides 'is out'
run 2 "$tool" update
holds kit/first.txt two

project 'an interrupted update can be run again'
add_flash
cp managed-copies.lock lock-before
run 0 "$tool" update
cp lock-before managed-copies.lock
run 0 "$tool" update
hides 'STOP'
run 0 "$tool" check

project 'files that are already there'
mkdir scripts
sed 's/^exit 0$/exit 7/' "$kit/tools/greet.sh" >scripts/greet.sh
run 2 "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to scripts/greet.sh
shows 'differs: scripts/greet.sh'
gone managed-copies.lock
git -C "$kit" show greet-v1.0.0:tools/greet.sh | sed 's/^exit 0$/exit 7/' >scripts/greet.sh
chmod +x scripts/greet.sh
run 0 "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to scripts/greet.sh --adopt
holds scripts/greet.sh 'exit 7'
run 1 "$tool" check
run 0 "$tool" update
holds scripts/greet.sh 'exit 7'
holds scripts/greet.sh '# greet 1.10.0'

project 'a patch goes back to the source'
add_greet greet-v1.10.0
add_flash
run 0 "$tool" diff greet
sed 's/^exit 0$/exit 7/' scripts/greet.sh >edited && cat edited >scripts/greet.sh
echo 'extends Node3D' >game/addons/flash/more.gd
run 1 "$tool" diff greet
cp "$lab/output" "$lab/greet.patch"
run 1 "$tool" diff flash
cp "$lab/output" "$lab/flash.patch"
git clone -q "$kit" "$lab/kit-clone"
run 0 git -C "$lab/kit-clone" apply "$lab/greet.patch" "$lab/flash.patch"
same scripts/greet.sh "$lab/kit-clone/tools/greet.sh"
same game/addons/flash/more.gd "$lab/kit-clone/addons/flash/more.gd"

project 'fetched copies stay out of git and follow the lock'
run 0 "$tool" add pads "$kit_url" packages/pads --version pads@1.0.0 --fetched
is_true 'git sees the fetched files' [ -z "$(git status --porcelain | grep -v managed-copies.lock)" ]
folder=$("$tool" path pads)
holds "$folder/src/pads.c" 'return 1'
cp managed-copies.lock lock-1
rm -rf .managed-copies
run 1 "$tool" check
shows 'not fetched yet'
run 0 "$tool" sync
run 0 "$tool" check
run 0 "$tool" update
folder=$("$tool" path pads 2>/dev/null)
holds "$folder/src/pads.c" 'return 2'
cp lock-1 managed-copies.lock
folder=$("$tool" path pads 2>/dev/null)
holds "$folder/src/pads.c" 'return 1'
echo '/* poked */' >>"$folder/src/pads.c"
run 1 "$tool" check
shows 'changed after it was fetched'
run 2 "$tool" path pads
run 0 "$tool" add tool "$kit_url" tools/greet.sh --version greet-v1.0.0 --fetched
run 0 "$("$tool" path tool)" Ada

project 'env gives one variable for each copy'
"$tool" add ps2.pads-c "$kit_url" packages/pads --version pads@1.0.0 --fetched >/dev/null 2>&1
add_greet greet-v1.0.0
eval "$("$tool" env)"
holds "$PS2_PADS_C/include/pads.h" 'int pads'
same "$GREET" scripts/greet.sh
if command -v zsh >/dev/null; then
  run 0 zsh -c "eval \"\$('$tool' env)\"; cat \"\$PS2_PADS_C/include/pads.h\""
  shows 'int pads'
else
  echo 'note: zsh is not installed, so env was read by bash only'
fi
mkdir -p "$lab/it's here/packages/pads"
for folder in "$lab/it's here" "$lab//it's here/"; do
  eval "$("$tool" env --local "$kit_url=$folder" ps2.pads-c)"
  is_true "a quote in a path broke env, given as $folder" [ "$PS2_PADS_C" = "$lab/it's here/packages/pads" ]
done
run 2 "$tool" env --local "$kit_url=$lab/it's here"
shows 'has no tools/greet.sh, which greet needs'
hides 'export'

project 'env and path in folders whose names hold quote marks'
local_file="it's/greet.sh"
for folder in "it's here" "'" "a 'b' c" 'say "hi"' '$HOME `id`' 'back\slash'; do
  # Windows has no such folder names.
  case $(uname -s):$folder in MINGW*[\"\\]*) continue ;; esac
  mkdir -p "$lab/project/$folder" "$lab/checkout/$folder/packages/pads"
  cd "$lab/project/$folder"
  git init -q
  "$tool" add pads "$kit_url" packages/pads --version pads@1.0.0 --fetched >/dev/null 2>&1
  "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to "$local_file" >/dev/null
  "$tool" env >"$lab/env.sh"
  # shellcheck source=/dev/null
  . "$lab/env.sh"
  is_true "bash read a fetched folder in [$folder] as $PADS" [ "$PADS" = "$("$tool" path pads)" ]
  is_true "bash read a copy in [$folder] as $GREET" [ "$GREET" = "$(pwd -P)/$local_file" ]
  if command -v zsh >/dev/null; then
    is_true "zsh read another path than bash in [$folder]" [ "$(zsh -c '. "$1"; printf %s "$PADS"' zsh "$lab/env.sh")" = "$PADS" ]
  fi
  "$tool" env --local "$kit_url=$lab/checkout/$folder" pads >"$lab/env.sh"
  # shellcheck source=/dev/null
  . "$lab/env.sh"
  is_true "bash read a checkout in [$folder] as $PADS" [ "$PADS" = "$lab/checkout/$folder/packages/pads" ]
done

project 'branches and commits as versions'
git -C "$kit" branch -f edge greet-v1.0.0
"$tool" add greet "$kit_url" tools/greet.sh --version edge --to greet.sh >/dev/null
"$tool" add pads "$kit_url" packages/pads --version "$(git -C "$kit" rev-parse pads@1.0.0)" --to pads >/dev/null
run 0 "$tool" check --remote
git -C "$kit" branch -f edge greet-v1.9.0
run 1 "$tool" check --remote
shows 'behind: edge has newer files'
run 0 "$tool" update
shows 'pads stays at commit'
holds greet.sh '# greet 1.9.0'

project 'a tag that moved is not followed'
git -C "$kit" tag -f moving-v1.0.0 greet-v1.0.0 >/dev/null
"$tool" add greet "$kit_url" tools/greet.sh --version moving-v1.0.0 --to greet.sh >/dev/null
git -C "$kit" tag -f moving-v1.0.0 greet-v1.9.0 >/dev/null
run 1 "$tool" check --remote
shows 'moved: the tag moving-v1.0.0 names another commit'
run 2 "$tool" update
holds greet.sh '# greet 1.0.0'
git -C "$kit" tag -d moving-v1.0.0 >/dev/null
run 1 "$tool" check --remote
shows 'is gone from'

project 'an annotated tag gives its commit'
run 0 "$tool" add greet "$kit_url" tools/greet.sh --version greeter-v9.0.0 --to greet.sh
holds managed-copies.lock "commit $(git -C "$kit" rev-parse 'greeter-v9.0.0^{commit}')"

project 'CRLF checkouts are not edits'
printf '* text=auto\n' >.gitattributes
add_greet greet-v1.0.0
sed 's/$/\r/' scripts/greet.sh >crlf && cat crlf >scripts/greet.sh
run 0 "$tool" check
sed 's/^exit 0/exit 7/' scripts/greet.sh >edited && cat edited >scripts/greet.sh
run 1 "$tool" check
run 0 "$tool" update
holds scripts/greet.sh 'exit 7'
holds scripts/greet.sh '# greet 1.10.0'
sed 's/$/\r/' managed-copies.lock >crlf && cat crlf >managed-copies.lock
run 1 "$tool" check

project 'remove'
add_flash
add_greet greet-v1.0.0
run 0 "$tool" remove flash
gone game
hides 'greet'
echo '# mine' >>scripts/greet.sh
run 2 "$tool" remove greet
holds scripts/greet.sh '# mine'
run 0 "$tool" remove greet --keep-files
holds scripts/greet.sh '# mine'
run 2 "$tool" check
"$tool" add pads "$kit_url" packages/pads --version pads@1.0.0 --fetched >/dev/null 2>&1
echo '// mine' >>.managed-copies/pads-*/src/pads.c
run 2 "$tool" remove pads
shows 'was changed after it was fetched'
run 0 "$tool" remove pads --keep-files
grep -rqF '// mine' .managed-copies || fail 'the changed fetched copy is gone'

project 'nothing leaves the project folder'
mkdir "$lab/outside"
ln -s "$lab/outside" linked
# Git Bash on Windows makes a copy instead of a link.
if [ -L linked ]; then
  run 2 "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to linked/greet.sh
  shows 'symbolic link'
  gone "$lab/outside/greet.sh"
fi
run 2 "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to ../greet.sh
run 2 "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to .git/hooks/pre-commit
gone managed-copies.lock
add_greet greet-v1.0.0
sed 's|  to scripts/greet.sh|  to ../greet.sh|' managed-copies.lock >lock && cat lock >managed-copies.lock
run 2 "$tool" check
shows 'not a path inside the project'

project 'a damaged lock stops every command'
add_greet greet-v1.0.0
cp managed-copies.lock good
{ sed -n 1,3p good; echo '<<<<<<< HEAD'; sed -n '4,$p' good; } >managed-copies.lock
run 2 "$tool" check
shows "line 4: unknown word '<<<<<<<'"
sed '/  file/d' good >managed-copies.lock
run 2 "$tool" check
shows 'lists no files'
echo '{"version": 1}' >managed-copies.lock
run 2 "$tool" check

project 'sources that cannot be used'
run 2 "$tool" add x https://user:secret@example.com/kit.git a --version v1.0.0 --to a
hides 'secret'
run 2 "$tool" add x ../kit a --version v1.0.0 --to a
run 2 "$tool" add x "$kit_url" tools/greet.sh --version greet-v3.0.0 --to a
shows 'no tag or branch named greet-v3.0.0'
run 2 "$tool" add x "$kit_url" tools/nothing --version greet-v1.0.0 --to a
shows 'has no tools/nothing'
run 2 "$tool" add x "file://$lab/no-such-repository" a --version v1.0.0 --to a
shows 'could not read'
run 2 "$tool" add x "$kit_url" tools/greet.sh --to a
run 2 "$tool" check --adopt
shows 'check does not take --adopt'
git -C "$kit" checkout -q -b with-link greet-v1.0.0
ln -s greet.sh "$kit/tools/link.sh"
git -C "$kit" add -A && git -C "$kit" commit -qm link
git -C "$kit" checkout -q main
run 2 "$tool" add x "$kit_url" tools --version with-link --to tools
shows 'tools/link.sh is a symbolic link'
gone managed-copies.lock
gone tools

project 'two copies never share a file'
add_flash
run 2 "$tool" add greet "$kit_url" tools/greet.sh --version greet-v1.0.0 --to game/addons/flash/greet.sh
shows 'inside the copy flash'
run 2 "$tool" add all "$kit_url" addons --version flash-v1.0.0 --to game
shows 'already holds the copy flash'

project 'it runs inside a git hook'
add_greet greet-v1.10.0
run 0 "$tool" add pads "$kit_url" packages/pads --version pads@1.0.0 --fetched
printf '#!/bin/sh\n"%s" sync && exec "%s" check\n' "$tool" "$tool" >.git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
git add -A
run 0 git commit -m 'With the hook'
# In a linked worktree git gives the hook a GIT_DIR, and a fetch must not end up in that repository.
git worktree add -q "$lab/worktree" -b side
echo note >"$lab/worktree/note"
git -C "$lab/worktree" add -A
run 0 git -C "$lab/worktree" commit -m 'With the hook in a linked worktree'
gone .git/shallow
echo '# mine' >>scripts/greet.sh
git add -A
run 1 git commit -m 'With an edit'
shows 'edited: scripts/greet.sh'

project 'it can manage itself'
git init -q "$lab/self"
cp "$tool" "$lab/self/managed-copies"
git -C "$lab/self" add -A && git -C "$lab/self" commit -qm one && git -C "$lab/self" tag v1.0.0
echo '# the next version' >>"$lab/self/managed-copies"
git -C "$lab/self" commit -qam two && git -C "$lab/self" tag v1.1.0
run 0 "$tool" add managed-copies "file://$lab/self" managed-copies --version v1.0.0 --to tools/
run 0 tools/managed-copies update
holds tools/managed-copies '# the next version'
run 0 tools/managed-copies check --remote

project 'it leaves nothing behind'
mkdir "$lab/scratch"
TMPDIR=$lab/scratch add_greet greet-v1.0.0
TMPDIR=$lab/scratch run 1 "$tool" check --remote
is_true 'files are left in the temporary folder' [ -z "$(ls -A "$lab/scratch")" ]
run 0 "$tool" version
shows 'managed-copies 1.0.1'
run 0 "$tool" help
shows 'Exit codes'
hides '#!/'

if [ "$failed" -gt 0 ]; then echo "$failed of $checks checks failed"; exit 1; fi
echo "$checks checks passed on bash $BASH_VERSION and $(git --version)"

#!/usr/bin/env bash
# Tests for shell-basics.sh. Run from the package folder: bash tests/test.sh [test_name...]
# shellcheck source-path=SCRIPTDIR
set -uo pipefail
# shellcheck source=../../../tools/harness.sh
. "$(dirname "$0")/../../../tools/harness.sh"

load() {
  # shellcheck source=../shell-basics.sh
  . "$PACKAGE_DIR/shell-basics.sh"
}

# script NAME: writes a script that sources the library and goes on with the text on stdin.
script() {
  { printf '#!/usr/bin/env bash\n. "%s/shell-basics.sh"\n' "$PACKAGE_DIR"; cat; } >"$1"
}

folders_left() {
  find "$TEST_DIR/tmp" -mindepth 1 | wc -l | tr -d ' '
}

test_die_names_the_script_and_exits() {
  script job.sh <<<'die "no disc in the drive"; echo went on'
  capture bash job.sh
  equal "$code/$out/$err" "1//job.sh: no disc in the drive" "die"
  script job.sh <<<'die "bad option: -x" 2'
  capture bash job.sh
  equal "$code" 2 "die with a code"
}

test_need_names_every_missing_command() {
  script job.sh <<<'need bash cat; echo fine; need no-such-a cat no-such-b; echo went on'
  capture bash job.sh
  equal "$code/$out" "3/fine" "need"
  equal "$err" "job.sh: not installed: no-such-a no-such-b" "the message"
}

test_usage_is_the_whole_header_and_no_code() {
  cat >job.sh <<END
#!/usr/bin/env bash
# job.sh: does the job.
#
#   job.sh [--fast] FILE
# Exit codes: 0 done, 2 wrong use
# shellcheck disable=SC1091
set -euo pipefail

# Not part of the header.
. "$PACKAGE_DIR/shell-basics.sh"
usage_from_header
END
  capture bash job.sh
  equal "$out" "job.sh: does the job.

  job.sh [--fast] FILE
Exit codes: 0 done, 2 wrong use" "the help"
}

test_usage_finds_a_header_below_the_set_line() {
  printf '#!/bin/bash\nset -euo pipefail\n\n# The header.\necho code\n# later\n' >late.sh
  printf '#!/bin/bash\necho code\n# later\n' >none.sh
  load
  capture usage_from_header late.sh
  equal "$code/$out" "0/The header." "a header after set"
  capture usage_from_header none.sh
  equal "$code/$out" "1/" "a script without a header"
}

test_usage_of_the_library_lists_every_function() {
  local name
  load
  capture usage_from_header "$PACKAGE_DIR/shell-basics.sh"
  for name in die need usage_from_header sha256_of mtime_of make_temp_dir env_value marked_block; do
    contains "$out" "  $name " "the header"
    declare -F "$name" >/dev/null || fail "$name is not defined"
  done
}

test_sha256_with_either_tool() {
  local hash=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
  printf 'abc' >'a file\with odd name'
  mkdir only
  load
  capture sha256_of 'a file\with odd name'
  equal "$out" "$hash" "the hash"
  capture sha256_of missing
  equal "$code/$out" "1/" "a missing file"
  # A Mac without sha256sum has only shasum, which needs -a 256.
  # shellcheck disable=SC2016
  printf '#!%s\n[ "$1 $2" = "-a 256" ] && echo "%s  -"\n' "$(command -v sh)" "$hash" >only/shasum
  chmod +x only/shasum
  out="$(
    # shellcheck disable=SC2123
    PATH="$PWD/only"
    sha256_of 'a file\with odd name'
  )"
  equal "$out" "$hash" "the hash from shasum"
}

test_mtime() {
  load
  TZ=UTC0 touch -t 202001020304.05 file
  capture mtime_of file
  equal "$out" 1577934245 "the time"
  capture mtime_of missing
  equal "$code/$out" "1/" "a missing file"
}

test_mtime_with_the_mac_stat() {
  # BSD stat takes -f and refuses -c.
  mkdir bsd
  # shellcheck disable=SC2016
  printf '#!%s\n[ "$1 $2" = "-f %%m" ] || { echo "stat: illegal option" >&2; exit 1; }\necho 1577934245\n' \
    "$(command -v sh)" >bsd/stat
  chmod +x bsd/stat
  load
  : >file
  PATH="$PWD/bsd:$PATH"
  hash -r
  capture mtime_of file
  equal "$code/$out/$err" "0/1577934245/" "BSD stat"
}

test_temp_dirs_go_when_the_script_ends() {
  mkdir tmp
  export TMPDIR="$TEST_DIR/tmp/"
  script job.sh <<'END'
set -euo pipefail
trap 'echo "own trap, code $?, sees $(ls "$one")"' EXIT
make_temp_dir one
make_temp_dir two
[[ -d "$one" && -d "$two" && "$one" != "$two" ]] || exit 9
touch "$one/a file"
exit 4
END
  capture bash job.sh
  equal "$code/$out" "4/own trap, code 4, sees a file" "the script's own trap"
  equal "$(folders_left)" 0 "folders left"
}

with_signals_in_a_subshell() { (with_signals bash "$1"); }

test_temp_dirs_go_when_the_script_is_stopped() {
  local signal
  need_signals
  mkdir tmp
  export TMPDIR="$TEST_DIR/tmp"
  for signal in TERM INT; do
    script job.sh <<<"make_temp_dir work; kill -$signal \$\$; sleep 5; echo went on"
    capture with_signals_in_a_subshell job.sh
    equal "$out" "" "after $signal"
    equal "$(folders_left)" 0 "folders left after $signal"
  done
}

test_a_subshell_leaves_its_parents_folder_alone() {
  mkdir tmp
  export TMPDIR="$TEST_DIR/tmp"
  script job.sh <<'END'
trap 'echo parent trap' EXIT
make_temp_dir outer
( make_temp_dir inner; [[ -d "$inner" ]] || echo missing; ls "$TMPDIR" | wc -l | tr -d ' ' )
( make_temp_dir inner ) & wait
[[ -d "$outer" ]] && echo kept
ls "$TMPDIR" | wc -l | tr -d ' '
END
  capture bash job.sh
  equal "$out" "2
kept
1
parent trap" "subshells"
  equal "$(folders_left)" 0 "folders left"
}

test_a_loop_in_a_pipe_removes_its_folder_inside_parentheses() {
  mkdir tmp
  export TMPDIR="$TEST_DIR/tmp"
  script job.sh <<'END'
printf 'a\nb\n' | ( while read -r _; do make_temp_dir work; done; ls "$TMPDIR" | wc -l | tr -d ' ' )
END
  capture bash job.sh
  equal "$out" 2 "two folders while it runs"
  equal "$(folders_left)" 0 "folders left"
}

test_temp_dir_refuses_a_bad_name() {
  script job.sh <<<'make_temp_dir "x; touch gotcha"'
  capture bash job.sh
  equal "$code" 2 "a name that is not one"
  [[ ! -e gotcha ]] || fail "the name was run"
}

test_env_value() {
  load
  printf '\xef\xbb\xbfFIRST=1\r\n# KEY2=comment\nexport KEY2="two words # and a hash"\r\nLATIN=caf\351\r\n' >keys.env
  cat >>keys.env <<'END'
  S3_KEY = 'a"b'
URL=https://x.test/?a=b
XURL=no
QUOTE=5"
NOTE=one # the live key
QUOTED="one # two" # the live key
HASH=#pass
END
  # shellcheck disable=SC2016
  printf '%s' 'LAST=$(touch gotcha)`x`\n' >>keys.env
  equal "$(env_value keys.env FIRST)" 1 "after a byte order mark"
  equal "$(env_value keys.env KEY2)" "two words # and a hash" "export and double quotes"
  equal "$(env_value keys.env S3_KEY)" 'a"b' "spaces and single quotes"
  equal "$(env_value keys.env URL)" "https://x.test/?a=b" "an = in the value"
  equal "$(env_value keys.env QUOTE)" '5"' "a quote inside"
  equal "$(env_value keys.env NOTE)" one "a note"
  equal "$(env_value keys.env QUOTED)" "one # two" "a note after quotes"
  equal "$(env_value keys.env HASH)" "#pass" "a # first"
  equal "$(env_value keys.env LATIN)" "$(printf 'caf\351')" "a value that is not UTF-8"
  # shellcheck disable=SC2016
  equal "$(env_value keys.env LAST)" '$(touch gotcha)`x`\n' "a last line without a line end"
  [[ ! -e gotcha ]] || fail "a value was run"
}

test_env_value_never_gives_part_of_a_value() {
  local key
  load
  cat >keys.env <<'END'
PEM="-----BEGIN
secret
-----END"
JSON="{\"secret\":1}"
BLANK="  "
END
  for key in PEM JSON; do
    capture env_value keys.env "$key"
    equal "$code/$out/$err" "1//env_value: the quotes of $key in keys.env do not close at the end of its line" "$key"
  done
  capture env_value keys.env BLANK
  equal "$code/$out/$err" "1//env_value: BLANK is empty in keys.env" "quoted spaces"
}

test_env_value_says_what_is_wrong_and_never_the_value() {
  load
  printf 'EMPTY=\nTWICE=old-secret\nTWICE=new-secret\n' >keys.env
  capture env_value keys.env MISSING
  equal "$code/$out/$err" "1//env_value: keys.env has no MISSING" "a missing key"
  capture env_value keys.env EMPTY
  equal "$code/$out/$err" "1//env_value: EMPTY is empty in keys.env" "an empty value"
  capture env_value nowhere KEY
  equal "$code/$err" "1/env_value: cannot read nowhere" "a missing file"
  capture env_value keys.env '.*'
  equal "$code/$out" "1/" "a pattern for a key"
  capture env_value keys.env TWICE
  equal "$code/$out" "0/new-secret" "a repeated key"
  contains "$err" "sets TWICE 2 times" "the warning"
  lacks "$err" "secret" "the warning"
}

test_a_file_with_an_equals_sign_in_its_name() {
  load
  echo before >'a=b'
  marked_block 'a=b' tool <<<new || fail "adding failed"
  equal "$(cat 'a=b')" "before
# >>> tool >>>
new
# <<< tool <<<" "the file"
  printf '#!/bin/sh\n# The header.\n' >'c=d'
  capture usage_from_header 'c=d'
  equal "$code/$out" "0/The header." "the help"
}

test_marked_block_adds_replaces_and_removes() {
  load
  printf 'before' >profile
  chmod 640 profile
  # shellcheck disable=SC2016
  marked_block profile "my tool" <<<'export P="\t$HOME & more"' || fail "adding failed"
  printf 'after\n' >>profile
  # shellcheck disable=SC2016
  equal "$(cat profile)" 'before
# >>> my tool >>>
export P="\t$HOME & more"
# <<< my tool <<<
after' "the added block"
  marked_block profile "my tool" <<<'new' || fail "replacing failed"
  equal "$(cat profile)" "before
# >>> my tool >>>
new
# <<< my tool <<<
after" "the replaced block"
  # shellcheck disable=SC2012
  equal "$(ls -l profile | cut -c1-10)" "-rw-r-----" "the mode"
  marked_block profile "my tool" </dev/null || fail "removing failed"
  equal "$(cat profile)" "before
after" "the file without the block"
  marked_block new-file "my tool" <<<'x' || fail "a new file failed"
  equal "$(wc -l <new-file | tr -d ' ')" 3 "lines in a new file"
  equal "$(echo *)" "new-file profile" "files left"
}

test_marked_block_keeps_a_link_and_an_unchanged_file() {
  load
  mkdir dotfiles
  ln -s dotfiles/rc rc
  : >dotfiles/rc
  marked_block rc t <<<'x' || fail "through a link failed"
  [[ -L rc ]] || fail "the link was replaced"
  contains "$(cat dotfiles/rc)" "# >>> t >>>" "the real file"
  TZ=UTC0 touch -t 202001020304.05 dotfiles/rc
  marked_block rc t <<<'x' || fail "again failed"
  equal "$(mtime_of dotfiles/rc)" 1577934245 "an unchanged file's time"
}

test_marked_block_refuses_markers_that_do_not_pair_up() {
  local file
  load
  printf '# >>> t >>>\nold\nthe rest of the profile\n' >open
  printf 'a\n# <<< t <<<\nb\n' >closed
  for file in open closed; do
    cp "$file" "$file.copy"
    capture marked_block "$file" t <<<'x'
    equal "$code" 1 "$file"
    contains "$err" "nothing was changed" "$file"
    cmp -s "$file" "$file.copy" || fail "$file was changed"
  done
  equal "$(echo *)" "closed closed.copy open open.copy" "files left"
}

test_sourcing_changes_nothing_in_the_caller() {
  # shellcheck disable=SC2016
  capture bash -c 'before="$(set +o; shopt; trap)"; . "$0"; [[ "$before" == "$(set +o; shopt; trap)" ]]' \
    "$PACKAGE_DIR/shell-basics.sh"
  equal "$code/$out/$err" "0//" "options after sourcing"
}

test_another_shell_is_refused() {
  command -v zsh >/dev/null || skip "zsh is not installed"
  # shellcheck disable=SC2016
  capture zsh -c '. "$1" || echo "refused"' zsh "$PACKAGE_DIR/shell-basics.sh"
  equal "$out" "refused" "sourcing from zsh"
  contains "$err" "source this from bash" "the message"
}

test_version_matches_the_package() {
  local version
  version="$(readme_version)"
  contains "$(head -2 "$PACKAGE_DIR/shell-basics.sh")" "shell-basics.sh $version:" "the version line"
}

run_tests "$@"

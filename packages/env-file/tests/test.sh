#!/usr/bin/env bash
# The Bash reader against the shared cases, then its own commands. Needs jq, or CASES_FOLDER: a folder that
# unpack-cases.sh already filled, for a system without jq.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
script=$here/../env-file
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
passed=0
failed=0

# same NAME WANTED GOT
same() {
  if [[ $2 == "$3" ]]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'FAILED %s\n  wanted: %q\n  got:    %q\n' "$1" "$2" "$3"
  fi
}

# text FILE: its exact content in $text, trailing newlines included.
text() {
  text=$(cat "$1" && printf x)
  text=${text%x}
}

cases=${CASES_FOLDER:-}
if [[ -z $cases ]]; then
  cases=$work/cases
  bash "$here/unpack-cases.sh" "$here/../cases/cases.json" "$cases" || exit 1
fi

# The value of a variable, exactly, as a child process sees it.
# shellcheck disable=SC2016 # for the child
show='for name in "$@"; do eval "printf \"%s=%sx\\n\" \"$name\" \"\$$name\""; done'

lookups=0
for folder in "$cases"/lookups/*/; do
  lookups=$((lookups + 1))
  cd "$folder" || exit 1
  text name && name=$text
  keys=()
  wanted=()
  for file in expect/keys/*; do
    [[ -e $file ]] || continue
    text "$file"
    keys[${#keys[@]}]=$text
    wanted[${#wanted[@]}]=${text%%=*}
  done
  expected=''
  if [[ -e expect/error ]]; then
    text expect/error && expected="env-file: $text"$'\n'
  else
    for key in "${wanted[@]}"; do
      text "expect/values/$key" && expected+="$key=${text}x"$'\n'
    done
  fi

  # env_file_load, with the case's environment set before it.
  got=$(
    unset A B C
    for file in expect/environment/*; do
      [[ ! -e $file ]] || { text "$file" && export "${file##*/}=$text"; }
    done
    set -eu
    # shellcheck source=/dev/null
    . "$script"
    if env_file_load keys.env ${keys[@]+"${keys[@]}"} 2>"$work/errors"; then
      for key in "${wanted[@]}"; do printf '%s=%sx\n' "$key" "${!key}"; done
    fi
    cat "$work/errors"
    printf x
  )
  same "load: $name" "${expected}x" "$got"

  # run reads the file alone, so it has nothing to say about the environment. It needs one key or more.
  if [[ ! -d expect/environment ]] && ((${#keys[@]} > 0)); then
    got=$(bash "$script" run keys.env "${keys[@]}" -- sh -c "$show" sh "${wanted[@]}" 2>&1 && printf x || printf 'x')
    same "run: $name" "${expected}x" "$got"
  fi
done

listings=0
for folder in "$cases"/names/*/; do
  listings=$((listings + 1))
  cd "$folder" || exit 1
  text name && name=$text
  got=$(bash "$script" names keys.env 2>&1)
  if [[ -e expect/error ]]; then text expect/error && text="env-file: $text"; else text expect/names; fi
  same "names: $name" "$text" "$got"
done
same 'there were cases to read' yes "$( ((lookups > 50 && listings > 3)) && echo yes)"

cd "$work" || exit 1
printf 'A=hunter2\nB="hunter2"x\nC=\nD=1\nD=hunter2\n' >keys.env

got=$(bash "$script" check keys.env A B C D E WANTED=A 2>&1)
same 'check ends with 1 when a key cannot be used' 1 "$?"
same 'check says what is wrong with each key and shows no value' \
  $'A: set\nB: malformed\nC: empty\nD: set (2 lines set it, the last one counts)\nE: missing\nA: set' "$got"
bash "$script" check keys.env A D >/dev/null
same 'check ends with 0 when every key is set' 0 "$?"
bash "$script" check keys.env >/dev/null 2>&1
same 'check of nothing is refused' 2 "$?"

for arguments in '' 'run' 'run keys.env' 'run keys.env A' 'run keys.env A --' 'run keys.env -- true' 'names' 'other keys.env'; do
  # shellcheck disable=SC2086 # split on purpose
  got=$(bash "$script" $arguments 2>&1)
  same "wrong arguments: $arguments" 2 "$?"
  same "wrong arguments print the usage: $arguments" 'env-file: usage' "${got%%': env-file run '*}"
done

bash "$script" run keys.env A -- sh -c 'exit 7'
same "run ends with the command's exit code" 7 "$?"
bash "$script" run keys.env A -- ./no-such-command 2>/dev/null
status=$?
same 'run ends with 126 or 127 when there is no such command' yes "$( ((status == 126 || status == 127)) && echo yes)"
rm -f started
bash "$script" run keys.env A E -- touch started 2>/dev/null
same 'run ends with 1 when a key is missing' 1 "$?"
same 'run does not start the command when a key is missing' no "$([[ -e started ]] && echo yes || echo no)"
same 'run passes arguments and standard input on' 'a b|*|in' \
  "$(printf 'in' | bash "$script" run keys.env A -- sh -c 'printf "%s|%s|" "$1" "$2"; cat' sh 'a b' '*')"
same 'run takes the file over a stale variable' hunter2 \
  "$(A=stale bash "$script" run keys.env A -- sh -c 'printf %s "$A"')"
same 'run gives the command only the keys that were named' '' \
  "$(bash "$script" run keys.env WANTED=A -- env | grep -E '^(A|B|C|D|_ENV_FILE[A-Z_]*)=')"

# The value must not be in a process's arguments. Linux only: elsewhere ps is the only way to look.
if [[ -r /proc/self/cmdline ]]; then
  same 'the value is in no argument list' 0 \
    "$(bash "$script" run keys.env A -- sh -c 'cat /proc/[0-9]*/cmdline 2>/dev/null | tr "\000" "\n" | grep -c "^A=hunter2"')"
fi

# On macOS od puts more space between the bytes.
mkdir -p bin
printf '#!/bin/sh\n%s "$@" | sed "s/ /  /g; s/^/          /"\n' "$(command -v od)" >bin/od
chmod +x bin/od
printf 'A=caf\303\251\n' >accent.env
printf 'A=caf\303\n' >broken.env
same 'text is checked the same way with the spacing of od on macOS' 'A: set' \
  "$(PATH=$work/bin:$PATH bash "$script" check accent.env A 2>&1)"
same 'half a character is refused with the spacing of od on macOS' 'env-file: broken.env is not UTF-8 text' \
  "$(PATH=$work/bin:$PATH bash "$script" check broken.env A 2>&1)"

got=$(bash -x "$script" run keys.env A -- true 2>&1)
same 'a trace of the script shows no value' no "$([[ $got == *hunter2* ]] && echo yes || echo no)"
got=$(bash -xc '. "$1"; env_file_load keys.env A; [ -n "$A" ]; echo "${#A}"' bash "$script" 2>&1)
same 'a trace of a caller shows nothing while the keys are read' "+ '[' -n hunter2 ']'" "$(grep hunter2 <<<"$got")"
same 'the trace is back on after the keys are read' yes "$([[ $got == *'+ echo 7'* ]] && echo yes || echo no)"

printf 'names=one\nfile=two\n' >small.env
# shellcheck disable=SC2016 # for the child
same 'run hands over keys with everyday names' 'one two' "$(bash "$script" run small.env names file -- sh -c 'echo "$names $file"')"

mkdir -p work/repo/scripts other
touch work/shared.env other/shared.env
found() { (
  cd "$1" || exit 1
  shift
  # shellcheck source=/dev/null
  . "$script"
  env_file_find "$@" 2>&1 && printf '%s' "$ENV_FILE_PATH"
); }
real=$(pwd -P)
same 'find takes the file above the current folder' "$real/work/shared.env" "$(found work/repo/scripts shared.env)"
touch work/repo/shared.env
same 'find takes the nearest file' "$real/work/repo/shared.env" "$(found work/repo/scripts shared.env)"
mkdir work/repo/scripts/shared.env
same 'find passes over a folder of that name' "$real/work/repo/shared.env" "$(found work/repo/scripts shared.env)"
same 'find puts the override first' /gone/shared.env \
  "$(SHARED_ENV=/gone/shared.env found work/repo shared.env SHARED_ENV)"
same 'find tries the places last' "$real/other/shared.env" \
  "$(found / shared.env SHARED_ENV /gone/shared.env "$real/other/shared.env")"
same 'find says how to point at the file' 'env-file: shared.env was not found; set SHARED_ENV to its path' \
  "$(found / shared.env SHARED_ENV)"

printf '%s passed, %s failed (bash %s)\n' "$passed" "$failed" "$BASH_VERSION"
((failed == 0 && passed > 0))

# shellcheck shell=bash
# shell-basics.sh 1.0.0: the helpers most Bash scripts start with.
#
# Copy this file next to your scripts and source it. It sets no shell options and defines only the functions below.
# It runs on the bash 3.2 that macOS ships and on later versions, with the macOS and the Linux command line tools.
#
#   die MESSAGE [CODE]           prints "<script>: MESSAGE" to stderr and exits with CODE (1)
#   need COMMAND...              exits with 3 and names every command that is not installed
#   usage_from_header [FILE]     prints the comment at the top of the script, for --help
#   sha256_of FILE               prints the file's SHA-256 in lower case
#   mtime_of FILE                prints when the file last changed, in seconds since 1970
#   make_temp_dir VARIABLE       makes a temporary folder, puts its path in VARIABLE and removes it when the script ends
#   env_value FILE KEY           prints one value from a KEY=value file, without running the file
#   marked_block FILE NAME       puts the text on stdin between two marker lines in FILE, replacing what was there

if [ -z "${BASH_VERSION:-}" ]; then
  echo "shell-basics.sh: source this from bash, not another shell" >&2
  # shellcheck disable=SC2317  # reached when the file is run instead of sourced
  return 1 2>/dev/null || exit 1
fi

die() {
  printf '%s: %s\n' "${0##*/}" "$1" >&2
  exit "${2:-1}"
}

need() {
  local tool missing=""
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
  done
  [[ -z "$missing" ]] || die "not installed:$missing" 3
}

# The first block of comment lines, without the shebang or shellcheck's own lines. Blank lines and `set` lines may come
# before it. Reading up to the first line that is not a comment means the help cannot fall behind the header.
usage_from_header() {
  awk '
    NR == 1 && /^#!/ { next }
    /^# shellcheck / { next }
    /^#/ { sub(/^# ?/, ""); print; found = 1; next }
    !found && (/^[[:space:]]*$/ || /^set [-+]/) { next }
    { exit }
    END { exit !found }' "${1:-$0}" || {
    printf '%s: no comment at the top to show as help\n' "${1:-$0}" >&2
    return 1
  }
}

sha256_of() {
  local sum
  if command -v sha256sum >/dev/null 2>&1; then
    sum="$(sha256sum <"$1")" || return 1
  else
    sum="$(shasum -a 256 <"$1")" || return 1
  fi
  printf '%s\n' "${sum%% *}"
}

# GNU stat goes first: its -f means "file system" and would answer something else instead of failing.
mtime_of() {
  [[ -e "$1" ]] || { printf 'mtime_of: no such file: %s\n' "$1" >&2; return 1; }
  stat -c %Y -- "$1" 2>/dev/null || stat -f %m -- "$1"
}

# The script's own EXIT trap, if it set one before the first call, still runs, and runs first. A script that sets one
# later must call shell_basics_remove_temp_dirs in it. In bash 3.2 a background job needs parentheses, `( work ) &`, or
# its EXIT trap never runs.
# The local names are long because VARIABLE is set by name, and a local of the same name would swallow it.
make_temp_dir() {
  local shell_basics_dir shell_basics_trap
  [[ "${1:-}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "make_temp_dir needs a variable name" 2
  shell_basics_dir="${TMPDIR:-/tmp}"
  shell_basics_dir="$(mktemp -d "${shell_basics_dir%/}/${0##*/}.XXXXXX")" || die "could not make a temporary folder"
  # A subshell has folders and an exit of its own: it must not remove its parent's.
  if [[ "${SHELL_BASICS_LEVEL:-}" != "$BASH_SUBSHELL" ]]; then
    SHELL_BASICS_LEVEL=$BASH_SUBSHELL
    SHELL_BASICS_TEMP_DIRS=()
    shell_basics_trap=""
    if ((BASH_SUBSHELL == 0)); then
      # `trap -p` prints a command that sets the trap again; its third word is what the script asked for.
      shell_basics_trap="$(trap -p EXIT)"
      if [[ -n "$shell_basics_trap" ]]; then
        eval "set -- \"\$1\" $shell_basics_trap"
        shell_basics_trap="$4"
      fi
    fi
    # shellcheck disable=SC2064  # the script's own command goes into the trap now
    trap "${shell_basics_trap:+$shell_basics_trap
}shell_basics_remove_temp_dirs" EXIT
  fi
  SHELL_BASICS_TEMP_DIRS+=("$shell_basics_dir")
  printf -v "$1" '%s' "$shell_basics_dir"
}

shell_basics_remove_temp_dirs() {
  local dir
  for dir in ${SHELL_BASICS_TEMP_DIRS[@]+"${SHELL_BASICS_TEMP_DIRS[@]}"}; do
    rm -rf -- "$dir"
  done
}

# Takes the last line for KEY, as a shell that sourced the file would. A leading `export`, one pair of quotes around the
# value, Windows line ends and a byte order mark are left out; everything else, a # included, is part of the value.
# Fails when the key is missing or has no value. Its messages never show a value.
env_value() {
  local file="$1" key="$2" line name value="" count=0
  [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { printf 'env_value: not a key: %s\n' "$key" >&2; return 1; }
  [[ -f "$file" && -r "$file" ]] || { printf 'env_value: cannot read %s\n' "$file" >&2; return 1; }
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#$'\xef\xbb\xbf'}"
    [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=(.*)$ ]] || continue
    name="${BASH_REMATCH[2]}"
    [[ "$name" == "$key" ]] || continue
    value="${BASH_REMATCH[3]}"
    count=$((count + 1))
  done <"$file"
  ((count > 0)) || { printf 'env_value: %s has no %s\n' "$file" "$key" >&2; return 1; }
  ((count == 1)) || printf 'env_value: %s sets %s %s times; using the last\n' "$file" "$key" "$count" >&2
  # Spaces around the value go, and with them the \r of a Windows line end.
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  case "$value" in
    \"*\" | \'*\') ((${#value} < 2)) || value="${value:1:${#value}-2}" ;;
  esac
  [[ -n "$value" ]] || { printf 'env_value: %s is empty in %s\n' "$key" "$file" >&2; return 1; }
  printf '%s\n' "$value"
}

# The block goes where it was before, or at the end. Empty text removes it. The rest of the file and its mode stay as
# they are, a symbolic link to the file stays a link, and nothing is written when nothing changes. A file whose markers
# do not pair up is refused, since there is no telling where the block ends.
marked_block() {
  local file="$1" name="$2" text link new links=0
  text="$(cat)"
  while [[ -L "$file" ]]; do
    links=$((links + 1))
    ((links <= 40)) || { printf 'marked_block: links in a circle: %s\n' "$1" >&2; return 1; }
    link="$(readlink "$file")" || return 1
    case "$link" in
      /*) file="$link" ;;
      *) file="$(dirname -- "$file")/$link" ;;
    esac
  done
  if [[ ! -e "$file" ]]; then
    [[ -n "$text" ]] || return 0
    : >>"$file" || return 1
  fi
  [[ -f "$file" ]] || { printf 'marked_block: not a file: %s\n' "$file" >&2; return 1; }
  new="$(mktemp "$file.XXXXXX")" || return 1
  if ! { cp -p -- "$file" "$new" && BLOCK_NAME="$name" BLOCK_TEXT="$text" awk '
    function put() {
      if (ENVIRON["BLOCK_TEXT"] != "" && !done) { print first; print ENVIRON["BLOCK_TEXT"]; print last }
      done = 1
    }
    BEGIN { first = "# >>> " ENVIRON["BLOCK_NAME"] " >>>"; last = "# <<< " ENVIRON["BLOCK_NAME"] " <<<" }
    $0 == first { if (inside) exit (bad = 1); inside = 1; put(); next }
    $0 == last { if (!inside) exit (bad = 1); inside = 0; next }
    !inside { print }
    END { if (bad || inside) exit 1; put() }' "$file" >"$new"; }; then
    rm -f -- "$new"
    printf 'marked_block: the "%s" markers in %s do not pair up; nothing was changed\n' "$name" "$file" >&2
    return 1
  fi
  if cmp -s -- "$file" "$new"; then rm -f -- "$new"; else mv -f -- "$new" "$file"; fi
}

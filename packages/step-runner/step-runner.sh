# shellcheck shell=bash
# step-runner.sh 1.0.1: runs a project's checks by name and ends with one table and one exit code.
#
# Copy this file next to your check script and source it:
#
#   . "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/step-runner.sh"
#   steps_begin
#   step "build" -- make
#   step "tests" --after "build" -- make test
#   steps_end
#
#   steps_begin [--logs DIR] [--json FILE] [--jobs N]
#     --logs DIR       keep every step's log in DIR (otherwise logs are kept only when a step fails)
#     --json FILE      write the results as JSON, for another program
#     --jobs N         run at most N step_bg steps at once
#   step NAME [options] -- COMMAND...       runs a step and waits for it
#   step_bg NAME [options] -- COMMAND...    runs a step beside the others
#     --after STEP     skip this step unless STEP passed
#     --needs TOOL     skip this step when TOOL is not installed
#     --limit TIME     stop it after 90s, 20m or 2h, and count it as failed
#     --expect CODE    the exit code that passes: a number, or `fail` for any but 0 (default 0)
#     --output REGEX   its output must also match this extended regular expression
#   step_skip NAME REASON                   records a step that was left out
#   steps_end                               waits, prints the table, returns 0 or 1
#
# A failed step does not stop the script, `set -e` or not: the next step runs. COMMAND may be a function of the script.
# It runs in a subshell with its own process group and no standard input, so an `exit`, a `cd` or a variable set inside
# it stays inside. steps_end returns 1 when a step failed, and also when no step passed, because then nothing was
# checked. A script that ends before steps_end does not exit with 0 either. Wrong use of these functions exits with 2.
# Runs on bash 3.2, which macOS ships, and later, with the macOS and the Linux command line tools.

steps_begin() {
  [[ -z "${STEPS_DIR:-}" ]] || steps__misuse "steps_begin was already called"
  STEPS_STARTED=$SECONDS STEPS_COUNT=0 STEPS_JSON="" STEPS_JOBS=0 STEPS_KEEP="" STEPS_ENDED="" STEPS_COMMAND=""
  STEPS_NAMES=() STEPS_PIDS=()
  local own_trap logs=""
  while [[ $# -gt 0 ]]; do
    [[ -n "${2:-}" ]] || steps__misuse "steps_begin: $1 needs a value"
    case "$1" in
      --logs) logs="$2" ;;
      --json) STEPS_JSON="$2" ;;
      --jobs)
        [[ "$2" =~ ^[1-9][0-9]*$ ]] || steps__misuse "steps_begin: --jobs takes a number, not $2"
        STEPS_JOBS="$2"
        ;;
      *) steps__misuse "steps_begin: unknown option $1" ;;
    esac
    shift 2
  done
  if [[ -n "$logs" ]]; then
    { mkdir -p -- "$logs" && STEPS_DIR="$(cd -- "$logs" && pwd)"; } || steps__misuse "cannot make the log folder $logs"
    STEPS_KEEP=1
    rm -f -- "${STEPS_DIR:?}"/[0-9][0-9][0-9]-*.log "${STEPS_DIR:?}"/[0-9][0-9][0-9].result
  else
    logs="${TMPDIR:-/tmp}"
    STEPS_DIR="$(mktemp -d "${logs%/}/steps.XXXXXX")" || steps__misuse "cannot make a folder in $logs"
  fi
  # A run that ends early writes no results, and those of the run before must not stand in for them.
  [[ -z "$STEPS_JSON" ]] || rm -f -- "$STEPS_JSON"
  own_trap="$(trap -p EXIT)"
  if [[ -n "$own_trap" ]]; then
    # `trap -p` prints a command that sets the trap again; its third word is what the script asked for.
    eval "set -- $own_trap"
    own_trap="$3"
  fi
  # The script's own trap runs first and finds the exit code in $?, as it would without this file.
  # shellcheck disable=SC2064  # the script's own command goes into the trap now
  trap "STEPS_EXIT_CODE=\$?; set +e; steps__exit_code
$own_trap
steps__on_exit" EXIT
}

step() { steps__start here "$@"; }

step_bg() { steps__start beside "$@"; }

step_skip() {
  [[ $# -eq 2 ]] || steps__misuse "step_skip needs a name and a reason"
  steps__add "$1"
  steps__finish "$STEPS_COUNT" skip - 0 "$2"
}

steps_end() {
  local number pid status code seconds reason passed=0 failed=0 skipped=0
  steps__need_begin
  for pid in ${STEPS_PIDS[@]+"${STEPS_PIDS[@]}"}; do wait "$pid" 2>/dev/null || true; done
  echo
  for ((number = 1; number <= STEPS_COUNT; number++)); do
    [[ -f "$(steps__result "$number")" ]] || steps__finish "$number" FAIL - 0 "it ended without a result"
    steps__read "$number"
    case "$status" in
      pass) passed=$((passed + 1)) ;;
      skip) skipped=$((skipped + 1)) seconds="" ;;
      *) failed=$((failed + 1)) ;;
    esac
    printf '%-4s %6s  %s\n' "$status" "${seconds:+${seconds}s}" "${STEPS_NAMES[number]}${reason:+: $reason}"
  done
  echo "$passed passed, $failed failed, $skipped skipped in $((SECONDS - STEPS_STARTED))s"
  ((passed + failed > 0)) || echo "Nothing was checked, so this is not a pass."
  if ((failed > 0)); then STEPS_KEEP=1; fi
  [[ -z "$STEPS_KEEP" ]] || echo "logs: $STEPS_DIR"
  STEPS_ENDED=1
  [[ -z "$STEPS_JSON" ]] || steps__write_json "$passed" "$failed" "$skipped" || return 1
  ((failed == 0 && passed > 0))
}

# Everything below is for the functions above.

steps__misuse() {
  printf 'step-runner: %s\n' "$1" >&2
  exit 2
}

steps__need_begin() {
  [[ -n "${STEPS_DIR:-}" ]] || steps__misuse "call steps_begin first"
  [[ -z "$STEPS_ENDED" ]] || steps__misuse "steps_end was already called"
}

steps__result() { printf '%s/%03d.result' "$STEPS_DIR" "$1"; }

steps__add() {
  steps__need_begin
  [[ -n "$1" && "$1" != *$'\n'* ]] || steps__misuse "a step needs a name on one line"
  STEPS_COUNT=$((STEPS_COUNT + 1))
  STEPS_NAMES[STEPS_COUNT]="$1"
}

# Reads a result into status, code, seconds and reason, which are local to the caller.
steps__read() {
  # shellcheck disable=SC2034  # the caller reads them
  {
    IFS= read -r status
    IFS= read -r code
    IFS= read -r seconds
    IFS= read -r reason
  } <"$(steps__result "$1")"
}

# steps__finish NUMBER STATUS CODE SECONDS REASON [LOG]: records a result and prints it in one write, since steps that
# run beside each other print to the same place.
steps__finish() {
  local text file log
  file="$(steps__result "$1")"
  printf '%s\n%s\n%s\n%s\n' "$2" "$3" "$4" "$5" >"$file.new"
  mv -f -- "$file.new" "$file"
  text="$2  ${STEPS_NAMES[$1]}"
  [[ "$2" == skip ]] || text="$text (${4}s)"
  [[ -z "$5" ]] || text="$text: $5"
  if [[ "$2" == FAIL && -s "${6:-}" ]]; then
    log="$(tail -n 40 "$6" | sed 's/^/    /')"
    text="$text"$'\n'"$log"
  fi
  printf '%s\n' "$text"
}

# The locals of steps__start and steps__run have long names because a step may be a function of the script, and that
# function would see these instead of the script's own variables of the same name.
steps__start() {
  local steps__where="$1" steps__name="${2:-}" steps__after="" steps__needs="" steps__limit=0 steps__expect=0
  local steps__output="" steps__number steps__log
  shift 2 || steps__misuse "a step needs a name"
  while [[ $# -gt 0 && "$1" != -- ]]; do
    [[ $# -ge 2 && "$2" != -- ]] || steps__misuse "$steps__name: $1 needs a value, and -- goes before the command"
    case "$1" in
      --after) steps__after="$2" ;;
      --needs) steps__needs="$2" ;;
      --output) steps__output="$2" ;;
      --expect)
        [[ "$2" =~ ^([0-9]+|fail)$ ]] || steps__misuse "$steps__name: --expect takes a number or fail, not $2"
        # Without the 10# a leading zero would make an octal number of it, and 08 none at all.
        steps__expect="$2"
        [[ "$2" == fail ]] || steps__expect=$((10#$2))
        ;;
      --limit)
        [[ "$2" =~ ^([1-9][0-9]*)([smh])$ ]] ||
          steps__misuse "$steps__name: --limit takes a time such as 90s, 20m or 2h, not $2"
        steps__limit="${BASH_REMATCH[1]}"
        case "${BASH_REMATCH[2]}" in
          m) steps__limit=$((steps__limit * 60)) ;;
          h) steps__limit=$((steps__limit * 3600)) ;;
        esac
        ;;
      *) steps__misuse "$steps__name: unknown option $1" ;;
    esac
    shift 2
  done
  [[ $# -ge 2 ]] || steps__misuse "$steps__name: no command after --"
  shift
  steps__add "$steps__name"
  steps__number=$STEPS_COUNT
  if ! steps__may_run "$steps__number" "$steps__after" "$steps__needs"; then return 0; fi

  steps__log="$(printf '%s' "$steps__name" | tr -cs 'A-Za-z0-9._-' '-')"
  steps__log="$(printf '%s/%03d-%s.log' "$STEPS_DIR" "$steps__number" "$steps__log")"
  if [[ "$steps__where" == here ]]; then
    echo "==> $steps__name"
    steps__run "$@"
  else
    while ((STEPS_JOBS > 0 && $(steps__running) >= STEPS_JOBS)); do sleep 0.1; done
    (
      trap steps__stop_command EXIT
      trap 'exit 143' TERM
      steps__run "$@"
    ) &
    STEPS_PIDS[steps__number]=$!
  fi
}

# steps__may_run NUMBER AFTER NEEDS: false, with the skip recorded, when the step before it did not pass or its tool is
# missing.
steps__may_run() {
  local number="$1" after="$2" needs="$3" i status="" code seconds reason
  if [[ -n "$after" ]]; then
    for ((i = number - 1; i > 0; i--)); do [[ "${STEPS_NAMES[i]}" != "$after" ]] || break; done
    ((i > 0)) || steps__misuse "${STEPS_NAMES[number]}: no step named $after came before it"
    [[ -z "${STEPS_PIDS[i]:-}" ]] || wait "${STEPS_PIDS[i]}" 2>/dev/null || true
    [[ ! -f "$(steps__result "$i")" ]] || steps__read "$i"
    if [[ "$status" != pass ]]; then
      reason="needs $after, which failed"
      [[ "$status" != skip ]] || reason="needs $after, which was skipped"
      steps__finish "$number" skip - 0 "$reason"
      return 1
    fi
  fi
  if [[ -n "$needs" ]] && ! command -v "$needs" >/dev/null 2>&1; then
    steps__finish "$number" skip - 0 "$needs is not installed"
    return 1
  fi
}

steps__running() {
  local pid running=0
  for pid in ${STEPS_PIDS[@]+"${STEPS_PIDS[@]}"}; do ! kill -0 "$pid" 2>/dev/null || running=$((running + 1)); done
  echo "$running"
}

# Runs the command for steps__start, whose locals it reads, and records how it went.
steps__run() {
  local steps__started=$SECONDS steps__code=0 steps__late="" steps__left="" steps__reason="" steps__status=pass
  # Job control gives the command a process group of its own, so that what it started can be stopped with it. It starts
  # as a plain command and not inside a condition, so the script's `set -e` works in a function that is a step.
  set -m
  ("$@") >"$steps__log" 2>&1 </dev/null &
  STEPS_COMMAND=$!
  set +m
  while ((steps__limit > 0)) && steps__is_alive "$STEPS_COMMAND"; do
    if ((SECONDS - steps__started > steps__limit)); then
      steps__late=1
      steps__stop_command
      steps__left="$(steps__members "$STEPS_COMMAND")"
      # What just got a KILL may still be listed for a moment.
      [[ -z "$steps__left" ]] || { sleep 0.5; steps__left="$(steps__members "$STEPS_COMMAND")"; }
      break
    fi
    sleep 0.1
  done
  if [[ " $steps__left " == *" $STEPS_COMMAND "* ]]; then
    steps__code=-
  else
    wait "$STEPS_COMMAND" 2>/dev/null || steps__code=$?
  fi
  STEPS_COMMAND=""
  if [[ -n "$steps__left" ]]; then
    steps__reason="passed its limit of ${steps__limit}s and could not be stopped: process $steps__left still runs"
  elif [[ -n "$steps__late" ]]; then
    steps__reason="stopped at its limit of ${steps__limit}s"
  elif [[ "$steps__expect" == fail ]]; then
    ((steps__code != 0)) || steps__reason="exit 0, but it should fail"
  elif ((steps__code != steps__expect)); then
    steps__reason="exit $steps__code"
    ((steps__expect == 0)) || steps__reason="exit $steps__code, expected $steps__expect"
  fi
  if [[ -z "$steps__reason" && -n "$steps__output" ]] && ! grep -Eq -e "$steps__output" "$steps__log"; then
    steps__reason="its output does not match $steps__output"
  fi
  [[ -z "$steps__reason" ]] || steps__status=FAIL
  steps__finish "$steps__number" "$steps__status" "$steps__code" "$((SECONDS - steps__started))" "$steps__reason" \
    "$steps__log"
}

# Whether a process runs. kill -0 alone cannot tell: it fails for a process of another user, such as one that sudo
# started, just as it does for one that has ended.
steps__is_alive() {
  kill -0 "$1" 2>/dev/null || case "$(ps -o stat= -p "$1" 2>/dev/null)" in "" | Z*) return 1 ;; esac
}

# The processes of a group that still run, on one line. None where ps cannot list them, as in Git Bash.
steps__members() {
  { ps -A -o pid=,pgid=,stat= 2>/dev/null || true; } |
    awk -v group="$1" '$2 == group && $3 !~ /^Z/ { printf "%s%s", (found++ ? " " : ""), $1 }'
}

# Ends the running command and its process group: TERM, then KILL for what is left after 5 seconds.
steps__stop_command() {
  local tries
  [[ -n "$STEPS_COMMAND" ]] || return 0
  kill -TERM -- "-$STEPS_COMMAND" 2>/dev/null || return 0
  for ((tries = 0; tries < 50; tries++)); do
    kill -0 -- "-$STEPS_COMMAND" 2>/dev/null || return 0
    sleep 0.1
  done
  kill -KILL -- "-$STEPS_COMMAND" 2>/dev/null || true
}

steps__exit_code() { return "$STEPS_EXIT_CODE"; }

steps__on_exit() {
  local pid
  if [[ -z "$STEPS_ENDED" ]]; then
    steps__stop_command
    for pid in ${STEPS_PIDS[@]+"${STEPS_PIDS[@]}"}; do kill -TERM "$pid" 2>/dev/null; done
    for pid in ${STEPS_PIDS[@]+"${STEPS_PIDS[@]}"}; do wait "$pid" 2>/dev/null; done
    echo "step-runner: the script ended before steps_end, so this is not a pass. logs: $STEPS_DIR" >&2
    ((STEPS_EXIT_CODE != 0)) || STEPS_EXIT_CODE=1
  elif [[ -z "$STEPS_KEEP" ]]; then
    rm -rf -- "${STEPS_DIR:?}"
  fi
  exit "$STEPS_EXIT_CODE"
}

steps__write_json() {
  local number status code seconds reason ok=false comma=","
  (($2 > 0 || $1 == 0)) || ok=true
  {
    printf '{"ok": %s, "passed": %s, "failed": %s, "skipped": %s, "seconds": %s, "logs": %s, "steps": [\n' \
      "$ok" "$1" "$2" "$3" "$((SECONDS - STEPS_STARTED))" "$(steps__json_text "${STEPS_KEEP:+$STEPS_DIR}")"
    for ((number = 1; number <= STEPS_COUNT; number++)); do
      steps__read "$number"
      [[ "$code" != - ]] || code=null
      ((number < STEPS_COUNT)) || comma=""
      printf '  {"name": %s, "status": "%s", "exit": %s, "seconds": %s, "reason": %s}%s\n' \
        "$(steps__json_text "${STEPS_NAMES[number]}")" "$(printf '%s' "$status" | tr '[:upper:]' '[:lower:]')" \
        "$code" "$seconds" "$(steps__json_text "$reason")" "$comma"
    done
    printf ']}\n'
  } >"$STEPS_JSON.new" && mv -f -- "$STEPS_JSON.new" "$STEPS_JSON"
}

# Names and reasons are one line each; a control character other than a tab is left out.
steps__json_text() {
  local text
  text="$(printf '%s' "$1" | tr -d '\000-\010\012-\037')"
  text="${text//\\/\\\\}"
  text="${text//\"/\\\"}"
  text="${text//$'\t'/\\t}"
  printf '"%s"' "$text"
}

#!/usr/bin/env bash
# Turn cases/cases.json into one folder for each case, so the Bash tests can read them without a JSON reader.
#   unpack-cases.sh CASES.json FOLDER        needs jq
set -euo pipefail

cases=${1:?usage: unpack-cases.sh CASES.json FOLDER}
folder=${2:?usage: unpack-cases.sh CASES.json FOLDER}
command -v jq >/dev/null || {
  echo 'unpack-cases: jq is needed' >&2
  exit 1
}

# One line for each file to write: its path and its content in base64.
jq -r '
  to_entries[] | .key as $group | .value | to_entries[]
  | "\($group)/\(.key + 1000)" as $at | .value as $case
  | def file($name; $content): "\($at)/\($name) \($content | @base64)";
    file("name"; $case.name),
    (if $case.text != null then file("keys.env"; $case.text) else empty end),
    (if $case.base64 != null then "\($at)/keys.env \($case.base64)" else empty end),
    (if $case.error != null then file("expect/error"; $case.error) else empty end),
    (if $case.names != null then file("expect/names"; $case.names | join("\n")) else empty end),
    (($case.keys // []) | to_entries[] | file("expect/keys/\(.key + 1000)"; .value)),
    (($case.environment // {}) | to_entries[] | file("expect/environment/\(.key)"; .value)),
    (($case.values // {}) | to_entries[] | file("expect/values/\(.key)"; .value))
' "$cases" | tr -d '\r' | while IFS=' ' read -r path content; do
  mkdir -p "$folder/${path%/*}"
  printf '%s' "$content" | base64 -d >"$folder/$path"
done

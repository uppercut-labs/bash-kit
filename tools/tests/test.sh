#!/usr/bin/env bash
# Tests that a test file stops when it gets no temporary folder. It would go on in a folder that is not its own.
# Nothing is removed here if that ever breaks: a stand-in for rm only writes down what it was asked.
set -u
tools=$(cd "$(dirname "$0")/.." && pwd)
. "$tools/assert.sh"

mkdir -p "$scratch/bin" "$scratch/tmp" "$scratch/package/tests"
cd "$scratch/tmp" || exit 1
printf '#!/bin/sh\necho "$*" >> "%s"\n' "$scratch/removed" > "$scratch/bin/rm"
# The disk is full by the time a test asks for its folder. The folder before that is made here.
cat > "$scratch/bin/mktemp" <<END
#!/bin/sh
case \$2 in */test.XXXXXX | */bash-kit-test.XXXXXX) echo 'mktemp: no space left' >&2; exit 1 ;; esac
mkdir -p "$scratch/tmp/links" && echo "$scratch/tmp/links"
END
chmod +x "$scratch/bin/rm" "$scratch/bin/mktemp"

echo '. "$1/assert.sh"; echo "went on in [$scratch]"' > "$scratch/plain.sh"
run env PATH="$scratch/bin:$PATH" "$BASH" "$scratch/plain.sh" "$tools"
is 'assert.sh stops without a temporary folder' '1:mktemp: no space left:' "$status:$err:$out"

echo '. "$1/harness.sh"; test_one() { echo "went on"; }; run_tests' > "$scratch/package/tests/test.sh"
run env PATH="$scratch/bin:$PATH" "$BASH" "$scratch/package/tests/test.sh" "$tools"
is 'harness.sh stops too' '1:mktemp: no space left' "$status:$err"
is 'before it runs the test' '' "$(grep 'went on' <<< "$out")"
is 'and removes nothing but its links' "-rf -- $scratch/tmp/links" "$(cat "$scratch/removed")"
finish

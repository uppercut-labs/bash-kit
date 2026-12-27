#!/usr/bin/env bash
# Tests for download-pinned. Run from the package folder: bash tests/test.sh [test_name...]
# They download with the real curl from an https server on this computer (openssl s_server) with a certificate made here.
# shellcheck source-path=SCRIPTDIR
set -uo pipefail
# shellcheck source=../../../tools/harness.sh
. "$(dirname "$0")/../../../tools/harness.sh"

for tool in curl openssl unzip tar; do
  command -v "$tool" >/dev/null || { echo "these tests need $tool" >&2; exit 3; }
done
export no_proxy=localhost NO_PROXY=localhost

hash_of() { openssl dgst -sha256 "$1" | sed 's/.*= *//'; }

# Starts the server for this test. It answers https://localhost:PORT/NAME with the bytes of srv/NAME, headers included.
start_server() {
  local tries
  mkdir -p srv out
  openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=localhost \
    -addext subjectAltName=DNS:localhost 2>/dev/null || fail "openssl made no certificate"
  export CURL_CA_BUNDLE="$TEST_DIR/cert.pem"
  for ((tries = 0; tries < 20; tries++)); do
    port=$((20000 + RANDOM))
    (cd srv && exec openssl s_server -accept "$port" -cert ../cert.pem -key ../key.pem -HTTP >../requests 2>&1 </dev/null) &
    server=$!
    # shellcheck disable=SC2064
    trap "kill $server 2>/dev/null" EXIT
    wait_until 5 grep -q -e "^ACCEPT" -e "rror" requests
    if grep -q "^ACCEPT" requests && kill -0 "$server" 2>/dev/null; then
      url="https://localhost:$port"
      return 0
    fi
  done
  fail "no server started"
}

# answer NAME STATUS_LINE [HEADER...]: makes srv/NAME from the text or file on stdin.
answer() {
  local name="$1" status="$2"
  shift 2
  cat >body
  {
    printf 'HTTP/1.0 %s\r\n' "$status"
    [[ $# -eq 0 ]] || printf '%s\r\n' "$@"
    printf '\r\n'
    cat body
  } >"srv/$name"
}

# offer FILE NAME: serves FILE as NAME.
offer() { answer "$2" "200 OK" "Content-Length: $(wc -c <"$1" | tr -d ' ')" <"$1"; }

requests() { grep -c "^FILE:$1" requests; }

download() { capture bash "$PACKAGE_DIR/download-pinned" "$@"; }

test_downloads_then_keeps() {
  start_server
  printf 'the tool' >tool
  offer tool tool
  download "$url/tool" "$(hash_of tool)" "out/deep/my tool"
  equal "$code/$out/$err" "0/downloaded out/deep/my tool/" "the first run"
  cmp -s tool "out/deep/my tool" || fail "the file differs"
  # shellcheck disable=SC2012
  equal "$(umask 022; ls -l "out/deep/my tool" | cut -c1-10)" "-rw-r--r--" "the mode"
  download "$url/tool" "sha256:$(hash_of tool | tr '[:lower:]' '[:upper:]')" "out/deep/my tool"
  equal "$code/$out" "0/kept out/deep/my tool" "the second run"
  equal "$(requests tool)" 1 "requests so far"
  download --force "$url/tool" "$(hash_of tool)" "out/deep/my tool"
  equal "$out/$(requests tool)" "downloaded out/deep/my tool/2" "with --force"
}

test_a_wrong_download_is_discarded() {
  start_server
  printf 'pinned' >good
  printf 'changed upstream' >bad
  offer bad tool
  printf 'what was there' >out/tool
  download "$url/tool" "$(hash_of good)" out/tool
  equal "$code/$out" "1/" "the exit code"
  equal "$err" "download-pinned: SHA-256 mismatch for '$url/tool': expected $(hash_of good), got $(hash_of bad). The file was discarded." "the message"
  equal "$(cat out/tool)" "what was there" "the file that was there"
  equal "$(ls -A out)" "tool" "files left"
}

test_a_wrong_file_in_place_is_replaced() {
  start_server
  printf 'pinned' >good
  offer good tool
  printf 'half of it' >out/tool
  download "$url/tool" "$(hash_of good)" out/tool
  equal "$code/$(cat out/tool)" "0/pinned" "a file with the wrong hash"
}

test_a_missing_file_fails_at_once() {
  start_server
  answer gone "404 Not Found" <<<"not here"
  download "$url/gone" "$(printf '%064d' 0)" out/tool
  equal "$code/$out" "1/" "a 404"
  contains "$err" "The download of '$url/gone' failed." "a 404"
  equal "$(requests gone)" 1 "requests"
  equal "$(ls -A out)" "" "files left"
}

test_a_download_that_breaks_off_is_tried_again() {
  start_server
  printf 'whole file' >good
  answer tool "200 OK" "Content-Length: 10" <<<"whole"
  bash "$PACKAGE_DIR/download-pinned" --tries 3 "$url/tool" "$(hash_of good)" out/tool >printed 2>&1 &
  wait_until 5 grep -qs "trying again" printed || fail "no second try: $(cat printed)"
  offer good tool.new
  mv srv/tool.new srv/tool
  wait $! || fail "the second try failed: $(cat printed)"
  equal "$(cat out/tool)" "whole file" "the file"
  answer tool "503 Busy" <<<"later"
  download --tries 2 --force "$url/tool" "$(hash_of good)" out/tool
  equal "$code" 1 "a server that stays busy"
  contains "$err" "try 1 of 2 failed" "a server that stays busy"
  equal "$(cat out/tool)" "whole file" "the file that was there"
}

test_stopping_leaves_no_part_file() {
  local job
  start_server
  head -c 3000000 /dev/zero >big
  offer big big
  printf 'limit-rate = 10k\n' >.curlrc
  set -m
  HOME="$TEST_DIR" CURL_HOME="$TEST_DIR" bash "$PACKAGE_DIR/download-pinned" "$url/big" "$(hash_of big)" out/big 2>/dev/null &
  job=$!
  set +m
  wait_until 5 part_has_bytes || fail "the download did not start"
  kill -TERM -- "-$job"
  if wait "$job" 2>/dev/null; then fail "a stopped download exited with 0"; fi
  equal "$(ls -A out)" "" "files left"
}

part_has_bytes() { [[ -n "$(find out -name 'big.part.*' -size +0)" ]]; }

test_only_https() {
  local address
  start_server
  for address in "http://localhost/tool" "file:///etc/hosts" "ftp://localhost/tool" "/etc/hosts" "https://"; do
    download "$address" "$(printf '%064d' 0)" out/tool
    equal "$code/$err" "2/download-pinned: Only https downloads are allowed. Got '$address'." "$address"
  done
  answer moved "302 Found" "Location: http://localhost:$port/tool" "Content-Length: 0" </dev/null
  download "$url/moved" "$(printf '%064d' 0)" out/tool
  equal "$code" 1 "a redirect to http"
  contains "$err" "curl: (1) " "curl refuses the protocol"
  printf 'x' >tool
  offer tool tool
  answer moved "302 Found" "Location: $url/tool" "Content-Length: 0" </dev/null
  download "$url/moved" "$(hash_of tool)" out/tool
  equal "$code" 0 "a redirect to https"
}

test_a_hash_that_is_not_one() {
  local hash
  start_server
  for hash in "" abc "$(printf '%063d' 0)g" "sha512:$(printf '%064d' 0)"; do
    download "$url/tool" "$hash" out/tool
    equal "$code" 2 "[$hash]"
    contains "$err" "The expected SHA-256 must be 64 hexadecimal digits. Got '$hash'." "[$hash]"
  done
  equal "$(requests tool)" 0 "requests"
}

# make_archives: a folder tool-1.0 with a program and a link, as tool.tar.gz and tool.zip.
make_archives() {
  mkdir -p tool-1.0/bin
  printf '#!/bin/sh\necho works\n' >tool-1.0/bin/tool
  chmod 755 tool-1.0/bin/tool
  ln -s bin/tool tool-1.0/start
  tar -czf tool.tar.gz tool-1.0
  if command -v zip >/dev/null; then zip -qry tool.zip tool-1.0; fi
}

test_unpacks_a_tar_and_a_zip() {
  local archive
  start_server
  make_archives
  for archive in tool.tar.gz tool.zip; do
    if [[ ! -e "$archive" ]]; then
      echo "    no zip command here, so only the tar was unpacked"
      continue
    fi
    rm -rf out/tool requests
    : >requests
    offer "$archive" "$archive"
    download "$url/$archive" "$(hash_of "$archive")" --unpack out/tool --drop-top
    equal "$code/$out/$err" "0/unpacked out/tool/" "$archive"
    equal "$(out/tool/bin/tool) $(out/tool/start)" "works works" "the program and the link in $archive"
    equal "$(ls -A out)" "tool" "files left beside it"
    download "$url/$archive" "$(hash_of "$archive")" --unpack out/tool --drop-top
    equal "$code/$out" "0/kept out/tool" "$archive again"
  done
  offer tool.tar.gz tool.tar.gz
  download "$url/tool.tar.gz" "$(hash_of tool.tar.gz)" out/tool.tgz --unpack out/whole
  equal "$out" "downloaded out/tool.tgz
unpacked out/whole" "with the archive kept"
  [[ -x out/whole/tool-1.0/bin/tool ]] || fail "the top folder is missing without --drop-top"
}

test_unpacks_an_archive_with_a_colon_in_its_name() {
  # Windows has no such file names.
  case "$(uname -s)" in MINGW* | MSYS*) skip "no colon in a file name here" ;; esac
  echo code >tool
  tar -cf ./tool:2.tar tool
  # The archive is already there with its hash, so nothing is fetched.
  download https://localhost/tool.tar "$(hash_of tool:2.tar)" tool:2.tar --unpack out
  equal "$code/$out/$err" "0/kept tool:2.tar
unpacked out/" "the run"
  equal "$(cat out/tool)" code "the file"
}

test_unpack_refuses_a_folder_with_something_in_it() {
  start_server
  make_archives
  offer tool.tar.gz tool
  mkdir out/mine
  : >out/mine/notes
  download "$url/tool" "$(hash_of tool.tar.gz)" --unpack out/mine
  equal "$code/$err" "1/download-pinned: The destination is not empty: out/mine" "a folder in use"
  equal "$(ls -A out/mine) $(ls -A out)" "notes mine" "files left"
  mkdir out/empty
  download "$url/tool" "$(hash_of tool.tar.gz)" --unpack out/empty/
  equal "$code" 0 "an empty folder"
  # Another version in the same folder is not mixed into the first.
  printf 'more' >tool-1.0/more
  tar -czf newer.tar.gz tool-1.0
  offer newer.tar.gz tool
  download "$url/tool" "$(hash_of newer.tar.gz)" --unpack out/empty
  equal "$code" 1 "another version"
}

test_unpack_refuses_entries_that_leave_the_folder() {
  local name
  command -v python3 >/dev/null || skip "making such archives needs python3"
  start_server
  python3 - <<'END' || fail "python3 made no archives"
import io, tarfile, zipfile

for name, entry in (("up.tar", "a/../../escaped"), ("root.tar", "/tmp/escaped-from-tar")):
    with tarfile.open(name, "w") as archive:
        info = tarfile.TarInfo(entry)
        info.size = 1
        archive.addfile(info, io.BytesIO(b"x"))
for name, entry in (("up.zip", "../escaped"), ("windows.zip", "..\\escaped"), ("drive.zip", "C:/escaped")):
    with zipfile.ZipFile(name, "w") as archive:
        archive.writestr(entry, "x")
# A link that leaves the folder, then a file written through it.
with tarfile.open("link.tar", "w") as archive:
    info = tarfile.TarInfo("way-out")
    info.type = tarfile.SYMTYPE
    info.linkname = "../../.."
    archive.addfile(info)
    info = tarfile.TarInfo("way-out/escaped")
    info.size = 1
    archive.addfile(info, io.BytesIO(b"x"))
END
  for name in up.tar root.tar up.zip windows.zip drive.zip; do
    offer "$name" "$name"
    download "$url/$name" "$(hash_of "$name")" --unpack out/dir
    equal "$code" 1 "$name"
    contains "$err" "would extract outside the destination. Nothing was kept." "$name"
    equal "$(ls -A out)" "" "files left by $name"
  done
  offer link.tar link.tar
  download "$url/link.tar" "$(hash_of link.tar)" --unpack out/dir
  equal "$(find "$TEST_DIR" /tmp -maxdepth 1 -name 'escaped*')" "" "files written through a link"
}

test_unpack_refuses_what_is_not_an_archive() {
  start_server
  printf 'just text, and enough of it to look at' >text
  offer text text
  download "$url/text" "$(hash_of text)" --unpack out/dir
  equal "$code" 1 "a text file"
  contains "$err" "not a zip or tar archive" "a text file"
  make_archives
  mkdir second
  tar -cf two.tar tool-1.0 second
  offer two.tar two.tar
  download "$url/two.tar" "$(hash_of two.tar)" --unpack out/dir --drop-top
  equal "$code" 1 "--drop-top with two folders"
  equal "$(ls -A out)" "" "files left"
}

test_list() {
  start_server
  printf 'one' >one
  printf 'two' >two
  offer one 1.bin
  offer two 2.bin
  printf '# sources\r\n\n%s one.bin %s/1.bin\r\n%s\ttwo.bin 2.bin' "$(hash_of one)" "$url" "$(hash_of two)" >sources.txt
  download --list sources.txt out/art --base-url "$url/"
  equal "$code/$out" "0/downloaded out/art/one.bin
downloaded out/art/two.bin" "the list"
  equal "$(cat out/art/one.bin out/art/two.bin)" "onetwo" "the files"
  download --list sources.txt out/art --base-url "$url/"
  equal "$out" "kept out/art/one.bin
kept out/art/two.bin" "the list again"
}

test_a_bad_list_fetches_nothing() {
  local hash bad
  start_server
  printf 'one' >one
  offer one 1.bin
  hash="$(hash_of one)"
  while IFS= read -r bad; do
    printf '%s one.bin %s/1.bin\n%s\n' "$hash" "$url" "$bad" >sources.txt
    download --list sources.txt out
    equal "$code" 2 "$bad"
  done <<END
$hash two.bin
$hash ../two.bin $url/1.bin
$hash one.bin $url/1.bin
$hash two.bin http://localhost/1.bin
$hash two.bin 2.bin
abc two.bin $url/1.bin
$hash two.bin $url/1.bin extra
END
  : >sources.txt
  download --list sources.txt out
  equal "$code" 2 "an empty list"
  equal "$(requests 1.bin)$(ls -A out)" 0 "requests and files"
}

test_wrong_use_exits_with_2() {
  local arguments zeros
  zeros="$(printf '%064d' 0)"
  while IFS= read -r arguments; do
    # shellcheck disable=SC2086
    download $arguments
    equal "$code" 2 "[$arguments]"
  done <<END

https://localhost/x
https://localhost/x $zeros
https://localhost/x $zeros a b
https://localhost/x $zeros file --drop-top
https://localhost/x $zeros file --tries none
https://localhost/x $zeros file --base-url https://localhost
https://localhost/x $zeros file --unpack /
--unpack
--colour
--list
END
}

test_help_version_and_a_missing_tool() {
  local version
  version="$(readme_version)"
  download --version
  equal "$out" "$version" "--version"
  download --help
  contains "$out" "download-pinned $version: " "--help"
  contains "$out" "3 a tool is missing" "--help"
  mkdir only
  ln -s "$(command -v bash)" only/bash
  capture env PATH="$PWD/only" bash "$PACKAGE_DIR/download-pinned" https://localhost/x "$(printf '%064d' 0)" file
  equal "$code/$err" "3/download-pinned: curl is not installed" "without curl"
}

run_tests "$@"

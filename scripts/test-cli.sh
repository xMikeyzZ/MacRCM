#!/bin/zsh
# Runs the finished tool from start to end, with disk images in place of an SD card. Touches nothing outside a temporary folder.
#   scripts/test-cli.sh                         builds, then runs all parts at the same time
#   scripts/test-cli.sh commands|fat|exfat|guess   one part, with the tool built before
set -eu
here="${0:A:h}/.."
tool="$here/.build/release/macrcm"

if [[ $# -eq 0 ]]; then
  (cd "$here" && swift build -c release --product macrcm 2>&1 | tail -1)
  logs=$(mktemp -d); parts=(commands fat exfat guess); pids=(); failed=0
  for part in $parts; do
    "${0:A}" $part > "$logs/$part" 2>&1 &
    pids+=(${!})
  done
  for i in {1..$#parts}; do wait $pids[i] || failed=1; cat "$logs/$parts[i]"; done
  rm -rf "$logs"
  [[ $failed == 0 ]] && print "All passed." || { print "Something failed."; exit 1; }
  exit 0
fi

work=$(mktemp -d); disks=()
cleanup() { for d in $disks; do hdiutil detach -quiet "$d" || hdiutil detach -quiet -force "$d" || true; done; rm -rf "$work"; }
trap cleanup EXIT
export MACRCM_HOME="$work/home"

ok() { print "ok    $1"; }
fail() { print "FAIL  $1"; exit 1; }
# expect <exit code> <description> <command>...
expect() {
  local want=$1 what=$2 got=0; shift 2
  "$@" > "$work/out" 2>&1 || got=$?
  [[ $got == $want ]] || { cat "$work/out"; fail "$what (exit code $got instead of $want)"; }
  ok "$what"
}
# mount <name> <format>: creates a disk image and sets $card
mount() {
  hdiutil create -quiet -size 100m -fs "$2" -volname "$1" "$work/$1.dmg"
  card="/Volumes/$1"
  [[ ! -e $card ]] || fail "$card is already in use"
  hdiutil attach -quiet -noautoopen "$work/$1.dmg"
  disks+=("$card")
  mkdir -p "$card/bootloader"
}

if [[ $1 != guess ]]; then
  head -c 100000 /dev/urandom > "$work/test.bin"; head -c 70000 /dev/urandom > "$work/other.bin"
  expect 0 "$1: add payloads" "$tool" payload add "$work/test.bin" "$work/other.bin"
fi

case $1 in
commands)
  expect 0 "select a payload" "$tool" payload select test
  [[ $("$tool" payload path) -ef "$MACRCM_HOME/Payloads/test.bin" ]] && ok "path for scripts" || fail "path for scripts"
  print other > "$work/new.bin"; mkdir "$work/x"; mv "$work/new.bin" "$work/x/test.bin"
  expect 3 "existing payloads are kept" "$tool" payload add "$work/x/test.bin"
  expect 2 "wrong usage" "$tool" send x.bin
  expect 2 "no replacing over MTP" "$tool" send test --mtp --replace
  expect 2 "unknown option" "$tool" status --foo
  expect 0 "dry run" "$tool" send test --sd --dry-run
  "$tool" status --json | python3 -c 'import json,sys; json.load(sys.stdin)["console"]' && ok "status is valid JSON" || fail "status is valid JSON"
  "$tool" payload list --json | python3 -c 'import json,sys; assert [p["name"] for p in json.load(sys.stdin) if p["selected"]] == ["test.bin"]' && ok "list is valid JSON" || fail "list is valid JSON"
  ;;
fat|exfat)
  [[ $1 == fat ]] && mount RCMTESTF "MS-DOS FAT32" || mount RCMTESTX ExFAT
  files=(other test); dir="$card/bootloader/payloads"
  mkdir "$dir"; print -n mine > "$dir/test.bin"; rm -f "$dir"/._* "$card"/bootloader/._*
  expect 3 "$1: an existing file is kept" "$tool" send $files --sd --volume "$card"
  [[ $(cat "$dir/test.bin") == mine && ! -e "$dir/other.bin" ]] && ok "$1: nothing was written" || fail "$1: nothing was written"
  expect 0 "$1: replace with a backup" "$tool" send $files --sd --volume "$card" --replace
  [[ $(cat "$card"/MacRCM-backup/*/bootloader/payloads/test.bin) == mine ]] && ok "$1: old file is in the backup" || fail "$1: old file is in the backup"
  cmp "$dir/test.bin" "$work/test.bin" && cmp "$dir/other.bin" "$work/other.bin" && ok "$1: contents match" || fail "$1: contents match"
  rm -r "$dir"
  expect 0 "$1: the folder is created if it is missing" "$tool" send $files --sd --volume "$card"
  expect 0 "$1: sending again is fine" "$tool" send $files --sd --volume "$card"
  left=$(find "$card/bootloader" -name '.*'); [[ -z $left ]] && ok "$1: no leftovers" || { print -r -- "$left"; fail "$1: no leftovers"; }
  "$tool" status > "$work/out"; grep -q "$card.*free$" "$work/out" && ok "$1: recognized as a Switch card" || fail "$1: recognized as a Switch card"
  ;;
guess)
  mount RCMTESTA "MS-DOS FAT32"; mount RCMTESTB "MS-DOS FAT32"
  print x > "$work/a.bin"
  expect 1 "guess: several cards are refused" "$tool" send "$work/a.bin" --sd
  grep -q "Several cards" "$work/out" && [[ ! -e /Volumes/RCMTESTA/bootloader/payloads && ! -e /Volumes/RCMTESTB/bootloader/payloads ]] && ok "guess: nothing was written" || fail "guess: nothing was written"
  ;;
*) fail "unknown part: $1" ;;
esac

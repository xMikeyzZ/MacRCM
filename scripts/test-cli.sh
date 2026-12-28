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
  python3 - "$work/My Image.bmp" <<'P'
import struct, sys
w, h = 1920, 1080
rows = b"".join(bytes(v for x in range(w) for v in (x * 255 // w, y * 255 // h, 128)) for y in range(0, h, 40) for y in [y])
row = w * 3
data = b"".join(rows[y // 40 * row:(y // 40 + 1) * row] for y in range(h))
open(sys.argv[1], "wb").write(b"BM" + struct.pack("<IIIIiiHHIIiiII", 54 + len(data), 0, 54, 40, w, h, 1, 24, 0, len(data), 2834, 2834, 0, 0) + data)
P
  head -c 100000 /dev/urandom > "$work/test.bin"
  expect 0 "$1: add a payload" "$tool" payload add "$work/test.bin"
  expect 0 "$1: themes for all menus" "$tool" theme create "$work/My Image.bmp" --menu all --name "My Theme"
  expect 0 "$1: hekate background" "$tool" hekate background "$work/My Image.bmp"
  expect 0 "$1: hekate boot logo" "$tool" hekate bootlogo "$work/My Image.bmp"
fi

case $1 in
commands)
  expect 0 "select a payload" "$tool" payload select test
  [[ $("$tool" payload path) -ef "$MACRCM_HOME/Payloads/test.bin" ]] && ok "path for scripts" || fail "path for scripts"
  [[ $(ls "$MACRCM_HOME/Themes" | wc -l) -eq 7 ]] && ok "seven themes" || fail "seven themes"
  expect 0 "check a theme" "$tool" theme info "$MACRCM_HOME/Themes/My-Theme-home.nxtheme"
  expect 3 "existing themes are kept" "$tool" theme create "$work/My Image.bmp" --menu home --name "My Theme" --author Other
  expect 2 "wrong usage" "$tool" send x.bin
  expect 2 "no replacing over MTP" "$tool" send test --mtp --replace
  expect 2 "unknown option" "$tool" status --foo
  expect 0 "dry run" "$tool" send test --sd --dry-run
  "$tool" status --json | python3 -c 'import json,sys; json.load(sys.stdin)["console"]' && ok "status is valid JSON" || fail "status is valid JSON"
  "$tool" payload list --json | python3 -c 'import json,sys; assert json.load(sys.stdin)[0]["selected"]' && ok "list is valid JSON" || fail "list is valid JSON"
  ;;
fat|exfat)
  [[ $1 == fat ]] && mount RCMTESTF "MS-DOS FAT32" || mount RCMTESTX ExFAT
  files=("$MACRCM_HOME"/Themes/*.nxtheme "$MACRCM_HOME"/Hekate/*.bmp test)
  print -n mine > "$card/bootloader/bootlogo.bmp"
  expect 3 "$1: an existing boot logo is kept" "$tool" send $files --sd --volume "$card"
  [[ $(cat "$card/bootloader/bootlogo.bmp") == mine && ! -e "$card/themes" ]] && ok "$1: nothing was written" || fail "$1: nothing was written"
  expect 0 "$1: replace with a backup" "$tool" send $files --sd --volume "$card" --replace
  [[ $(cat "$card"/MacRCM-backup/*/bootloader/bootlogo.bmp) == mine ]] && ok "$1: old file is in the backup" || fail "$1: old file is in the backup"
  cmp "$card/bootloader/payloads/test.bin" "$work/test.bin" && cmp "$card/bootloader/res/background.bmp" "$MACRCM_HOME"/Hekate/*-background.bmp \
    && cmp "$card/bootloader/bootlogo.bmp" "$MACRCM_HOME"/Hekate/*-bootlogo.bmp \
    && cmp "$card/themes/My-Theme-psl.nxtheme" "$MACRCM_HOME/Themes/My-Theme-psl.nxtheme" && ok "$1: contents match" || fail "$1: contents match"
  expect 0 "$1: sending again is fine" "$tool" send $files --sd --volume "$card"
  left=$(find "$card/themes" "$card/bootloader" -name '.*'); [[ -z $left ]] && ok "$1: no leftovers" || { print -r -- "$left"; fail "$1: no leftovers"; }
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

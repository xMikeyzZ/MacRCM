# MacRCM

Manage payloads for a modded Nintendo Switch, from the terminal. No other packages needed.

Keep payloads in one place, see what they are, mark the one to use, then send: boot a console in RCM directly over USB,
copy to the SD card in the Mac, or copy over USB to DBI's MTP responder.

## Install

Needs macOS 12 or later and Xcode or the Xcode Command Line Tools.

```sh
swift build -c release
install .build/release/macrcm /opt/homebrew/bin/
```

This uses Homebrew's folder on Apple silicon. Without Homebrew, use `/usr/local/bin` with `sudo`.
Repeat both commands after changing the code.

## Menu

Run `macrcm`. In the Payloads list, Enter sends the payload at the cursor — directly to a console in RCM if one is
connected, otherwise to the one writable Switch SD card in the Mac. `s` marks a payload as the one to use by default.
The keys are always shown on the last line: arrows or numbers, Enter, `b` or Esc for back, `q` to quit.

## Commands

```sh
macrcm payload add ~/Downloads/hekate_ctcaer_6.5.3.bin
macrcm payload select hekate_ctcaer_6.5.3
macrcm payload path                 # for scripts

macrcm send hekate_ctcaer_6.5.3 --rcm   # boot a console in RCM directly
macrcm send hekate_ctcaer_6.5.3 --sd    # copy to the SD card in this Mac
macrcm send hekate_ctcaer_6.5.3 --mtp   # copy over MTP to the console (needs DBI)
```

`macrcm help` lists everything. `payload list`, `payload info` and `status` also take `--json`.
Set `NO_COLOR` to turn colors off.

| Exit code | Meaning |
|---|---|
| 0 | done, or exactly the same file was already there |
| 1 | failed |
| 2 | wrong usage |
| 3 | a different file is already there; nothing was changed |

Everything is kept in `~/Documents/MacRCM`, or in the folder named by `MACRCM_HOME`.

On the SD card, payloads go to `bootloader/payloads/`, where hekate lists them under Payloads.

## Nothing is overwritten by accident

- If one file is in the way, none are written.
- `--replace` first moves the old file to `MacRCM-backup/` on the same card or in the same folder.
- Over MTP nothing can be replaced. Delete the old file on the console first.
- Over MTP only the SD card is written to, never a system partition.
- Files are read back and compared after writing.
- With several Switch cards connected, MacRCM asks for `--volume` instead of guessing.

## Booting a payload in RCM

With a console in RCM (volume + while connecting, through a jig or a patched console), `macrcm send <payload> --rcm`
sends the payload over USB and the console boots it immediately. In the interactive menu, Enter does the same when
a console in RCM is connected. No external tool is launched.

## Tested and not tested yet

Tested on hardware:

- RCM payload injection — hekate 6.5.3 boots on an unpatched Switch (see [HANDOVER.md](HANDOVER.md))
- Recognizing a console in RCM (USB ID 0955:7321)

Tested on a Mac, without a console:

- The payload library and the menu
- Copying to FAT32 and exFAT disk images
- MTP against a simulated console

**Still needs a real console or card:**

- [ ] Sending to DBI over MTP, above all creating missing folders, which macmtp never did
- [ ] A real SD card in a card reader

## Development

```sh
swift run selftest       # core, with a simulated console
scripts/test-cli.sh      # the finished tool, with disk images as SD cards
```

[HANDOVER.md](HANDOVER.md) explains the structure and the decisions.

## License

GNU General Public License, version 2 only, see [LICENSE](LICENSE). It contains code from Fusée Launcher;
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) lists everything that comes from others.

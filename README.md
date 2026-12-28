# MacRCM

Manage payloads and make backgrounds for a modded Nintendo Switch, from the terminal. No other packages needed.

- **Payloads**: keep them in one place, see what they are, mark the one to use, copy them to the SD card.
- **Switch backgrounds**: turn any image into `.nxtheme` files for seven menus.
- **hekate**: background for its menu, and the boot logo.
- **Sending**: to an SD card in the Mac, or over USB to DBI's MTP responder.

> **Not tested on a console yet.** See [what was tested and what was not](#tested-and-not-tested-yet).

## Install

Needs macOS 12 or later and Xcode or the Xcode Command Line Tools.

```sh
swift build -c release
install .build/release/macrcm /opt/homebrew/bin/
```

This uses Homebrew's folder on Apple silicon. Without Homebrew, use `/usr/local/bin` with `sudo`.
Repeat both commands after changing the code.

## Menu

Run `macrcm`. The keys are always shown on the last line: arrows or numbers, Enter, Space to mark, `b` or Esc for back, `q` to quit.

## Commands

```sh
macrcm payload add ~/Downloads/hekate_ctcaer_6.5.3.bin
macrcm payload select hekate_ctcaer_6.5.3
macrcm payload path                 # for scripts

macrcm theme create photo.jpg --menu home,lock --name "My Theme"
macrcm theme create photo.jpg --menu all --fit contain
macrcm hekate background photo.jpg
macrcm hekate bootlogo photo.jpg

macrcm send ~/Documents/MacRCM/Themes/*.nxtheme --sd
macrcm send hekate_ctcaer_6.5.3 --mtp
```

`macrcm help` lists everything. `payload list`, `payload info`, `theme info` and `status` also take `--json`.
Set `NO_COLOR` to turn colors off.

| Exit code | Meaning |
|---|---|
| 0 | done, or exactly the same file was already there |
| 1 | failed |
| 2 | wrong usage |
| 3 | a different file is already there; nothing was changed |

Everything is kept in `~/Documents/MacRCM`, or in the folder named by `MACRCM_HOME`.

## Where files go on the SD card

| File | Place | Then |
|---|---|---|
| `.nxtheme` | `themes/` | install it with [NXThemes Installer](https://github.com/exelix11/SwitchThemeInjector) on the console |
| hekate background | `bootloader/res/background.bmp` | shows up the next time hekate starts |
| hekate boot logo | `bootloader/bootlogo.bmp` | a boot entry with its own `logopath=` keeps showing that one |
| payload | `bootloader/payloads/` | start it in hekate under Payloads |

## Nothing is overwritten by accident

- If one file is in the way, none are written.
- `--replace` first moves the old file to `MacRCM-backup/` on the same card or in the same folder.
- Over MTP nothing can be replaced. Delete the old file on the console first.
- Over MTP only the SD card is written to, never a system partition.
- Files are read back and compared after writing.
- With several Switch cards connected, MacRCM asks for `--volume` instead of guessing.

## Starting a payload

MacRCM recognizes a console in RCM, but **does not send payloads to it**. `macrcm payload launcher` opens
[CrystalRCM](https://github.com/prayerie/CrystalRCM) and shows the file in the Finder. If auto-push is on in CrystalRCM,
it sends its own last payload as soon as a console is in RCM.

## Tested and not tested yet

Tested on a Mac, without a console:

- Payload library, all image formats and themes. A second reader, written after the installer's source code, reads the themes too.
- Copying to FAT32 and exFAT disk images.
- MTP against a simulated console.

**Still needs a real Switch:**

- [ ] Installing a theme, for each of the seven menus
- [ ] hekate background and boot logo: orientation and colors
- [ ] Sending to DBI over MTP, above all creating missing folders, which macmtp never did
- [ ] Recognizing a console in RCM (USB ID 0955:7321)
- [ ] A real SD card in a card reader

## Development

```sh
swift run selftest       # core, with a simulated console
scripts/test-cli.sh      # the finished tool, with disk images as SD cards
```

[HANDOVER.md](HANDOVER.md) explains the structure and the decisions.

## License

[MIT](LICENSE). See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

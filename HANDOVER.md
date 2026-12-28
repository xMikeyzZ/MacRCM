# Handover

## Structure

| Place | What it does |
|---|---|
| `Sources/MTPKit` | USB and MTP, copied from macmtp. Added: `makeFolder`, and `send(as:)` for a different name on the device |
| `Sources/SwitchKit` | Everything else without an interface. `Files` safe writing, `Payload` payloads and library, `Picture` images, BMP, JPEG, `Archive` Yaz0 and SARC, `Theme` nxtheme, `Target` where files go and sending, `Console` USB detection |
| `Sources/TerminalUI` | Keyboard, screen, lists, logo, file window. Based on macmtp |
| `Sources/macrcm` | `Commands` for scripts, `Menus` interactive. Both use the same functions |
| `Sources/selftest` | Tests with a simulated console |
| `scripts/test-cli.sh` | Tests of the finished tool; the parts run at the same time |

## Formats

- **nxtheme**: a Yaz0-compressed SARC with `info.json` and `image.jpg` (baseline, 1280 × 720). Version 17 of the format
  brought ZIP files. MacRCM writes version 16, which old and new installers accept according to their source code.
- **hekate background**: BMP, 1280 × 720, 32 bit, opaque.
- **hekate boot logo**: BMP, at most 720 × 1280, 32 bit, last line first, turned 90° counterclockwise.
- **Payload limit**: RCM takes 0x30298 bytes in pages of 0x1000; 0x32A8 of them are taken by the launcher.
- Sources: SwitchThemeInjector (`NXTheme.cpp`, `Sarc.cpp`, `Yaz0.cpp`), hekate (`README_BOOTLOGO.md`, `nyx/README_RES.md`,
  `bootloader/main.c`), CrystalRCM (`TegraDevice.swift`). All are GPL; only the formats were taken from them, no code.

## Decisions

- **MTPKit is a copy**, so that this project builds on its own and macmtp stays as it is. Fixes have to be carried over by hand.
- **No sending in RCM.** Nothing about it can be checked without a console, and CrystalRCM already does it.
- **All or nothing.** All conflicts are looked for before the first file is written.
- **`._` files** that macOS creates on FAT and exFAT are removed, but only those next to files and folders MacRCM created.
- **MTP never replaces**, because that would need deleting on the console.

## Known limits

- Themes contain only a background, no layout or icons.
- Themes in the newer ZIP format can be sent, but `theme info` can't read them.
- The kind of a payload is a guess from its first bytes, not proof of where it comes from.

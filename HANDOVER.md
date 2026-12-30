# Handover

## Structure

| Place | What it does |
|---|---|
| `Sources/MTPKit` | USB and MTP, copied from macmtp. Added: `makeFolder`, and `send(as:)` for a different name on the device |
| `Sources/SwitchKit` | Everything else without an interface. `Files` safe writing, `Payload` payloads and library, `Target` where files go and sending, `Console` USB detection, `RCM` payload injection |
| `Sources/TerminalUI` | Keyboard, screen, lists, logo, file window. Based on macmtp |
| `Sources/macrcm` | `Commands` for scripts, `Menus` interactive. Both use the same functions |
| `Sources/selftest` | Tests with a simulated console |
| `scripts/test-cli.sh` | Tests of the finished tool; the parts run at the same time |

## Formats

- **Payload limit**: RCM takes 0x30298 bytes in pages of 0x1000; 0x32A8 of them are taken by the launcher.
- Sources: hekate (`bootloader/main.c`). The payload formats are documented in the project sources.
  from them, no code.

## Decisions

- **No images.** Making themes, hekate backgrounds and boot logos was removed on request. It is still in the history, in
  the first commit.
- **MTPKit is a copy**, so that this project builds on its own and macmtp stays as it is. Fixes have to be carried over by hand.
- **Three ways to send.** Directly to a console in RCM (payload injection over USB), to the SD card in the Mac, or over USB to DBI's MTP responder on the console.
- **All or nothing.** All conflicts are looked for before the first file is written.
- **`._` files** that macOS creates on FAT and exFAT are removed, but only those next to files and folders MacRCM created.
- **MTP never replaces**, because that would need deleting on the console.
- **Menu: Enter sends directly.** In the Payloads list, Enter sends the payload at the cursor — to a Switch in RCM if one is connected, otherwise to the one writable Switch SD card. There is no destination submenu; s marks a payload as selected.

## Known limits

- The kind of a payload is a guess from its first bytes, not proof of where it comes from.

## License

GPL-2.0-only since 2026-12-30, because `RCM.swift` contains `intermezzo.bin` from Fusée Launcher. Its source is in `third-party/intermezzo`.
Open: CrystalRCM, which `RCM.swift` follows, is published under the GPLv3, and that does not combine with version 2 only. Ask its author or
rewrite those parts independently.

## RCM payload injection — status (2026-12-28)

### Rewrite: IOUSBHost → IOKit C plugin API (WORKING on hardware)

`RCM.swift` was rewritten to use the IOKit C plugin API (`IOCreatePlugInInterfaceForService` → `IOUSBDeviceInterface500` → `USBDeviceOpen` → `SetConfiguration` → `IOUSBInterfaceInterface500` → `ReadPipeTO`/`WritePipeTO` → `DeviceRequestTO`), matching the approach of [CrystalRCM](https://github.com/prayerie/CrystalRCM) and [switcheroo](https://github.com/budde25/switcheroo). Verified end-to-end: hekate boots on an unpatched Switch.

The UUIDs (`kIOCFPlugInInterfaceID`, `kIOUSBDeviceUserClientTypeID`, etc.) can't be imported from `IOUSBLib.h` because they expand to `CFUUIDGetConstantUUIDWithBytes`, which Swift rejects. They're built at runtime via `CFUUIDCreateWithBytes` from the byte sequences in the SDK headers.

`deviceService()` matches `IOUSBHostInterface` by VID/PID (via `IORegistryEntrySearchCFProperty` with `kIORegistryIterateParents`, the only reliable way on modern macOS) and walks up with `IORegistryEntryGetParentEntry` until it finds an `IOUSBHostDevice` conformer to open with the C plugin API.

### Bug 1: USB bulk IN read failed — `kIOReturnIOError` (FIXED, unverified)

The 16-byte device-ID read from endpoint 0x81 failed with `IOUSBHostErrorDomain code -536870186`. Root cause: `IOUSBHostInterface(options: [])` didn't call `SetConfiguration` on the parent device, so the Tegra's bulk endpoints were never fully set up. The rewrite opens the device via the C plugin path and calls `SetConfiguration` explicitly (tolerating `kIOReturnBusy`), then opens the interface via its own plugin.

### Bug 2: Payload padding — the earlier "fix" was wrong

An earlier session shortened the padding between intermezzo and `PAYLOAD_START_ADDR` by 680 bytes, on the theory that the 4-byte length header + 676 zero bytes also map into IRAM. They don't: the boot ROM consumes the first 680 bytes as its own in-protocol header and starts writing to IRAM from offset 680 with intermezzo landing at `RCM_PAYLOAD_ADDR` itself. The correct padding is `PAYLOAD_START_ADDR - RCM_PAYLOAD_ADDR - intermezzo.count = 3524`, matching switcheroo (`PADDING_SIZE_1`) and CrystalRCM. Reverted and verified on hardware.

### Bug 3: Payload split around stack spray was wrong (FIXED)

`payload.dropFirst(max(0, payload.count - first))` kept only the **last** `first` bytes instead of everything **after** byte `first`. For a 100 KB payload, the middle ~68 KB was lost. Fixed to `payload.dropFirst(first)`.

### Bug 4: Endpoint selection was wrong (FIXED)

- `outEndpoint` was `2` but Tegra RCM uses endpoint `1`. Fixed to `1`.
- The IN pipe candidate list tried address `1` (OUT) before `0x81` (IN), accidentally grabbing the OUT pipe. Fixed to filter by direction bit (`& 0x80`).

### Bug 5: Console detection used stale API (FIXED)

`Console.ids()` used `IOUSBHostDevice` with `IORegistryEntryCreateCFProperty` — on newer macOS the vendor/product IDs are on a parent node. Fixed to use `IOUSBHostInterface` with `IORegistryEntrySearchCFProperty` + `kIORegistryIterateParents`, matching the approach in `RCM.service()`.

### Notes on the port

- CrystalRCM's `pushPayload` builds the back half of the payload with `payloadBytes.dropFirst(payloadBytes.count - firstChunkSize)`, which keeps the **last** 16 KB only and drops the middle. That's the mirror of this project's Bug 3. The rewrite keeps `payload.dropFirst(first)`, matching Qyriad's fusee-launcher.
- CrystalRCM always forces the high buffer by sending an extra zero chunk when `chunks` is even, then uses `wLength = 0x7000`. The rewrite instead picks the trigger length from the current buffer (parity-based), which is what fusee-launcher does and avoids the extra chunk.
- Both tools use pipeRef **indices** (1 = IN, 2 = OUT), not endpoint addresses, with `ReadPipeTO`/`WritePipeTO`.
- A successful `DeviceRequestTO` return means the device answered normally — the exploit didn't fire. The rewrite throws on `kIOReturnSuccess` and treats every other return as the stack smash landing.

### Test environment

- macOS Tahoe (Darwin 27.2.0), Apple Silicon (M1 MacBook Air)
- Switch in RCM via jig + volume+
- USB-C connection through a USB hub (also tested without)
- Payload: hekate_6.5.3.bin

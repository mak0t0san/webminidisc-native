# Native Desktop App — webminidisc-native

## Goal

Native desktop app based on Web MiniDisc Pro for NetMD/HiMD/Network-Walkman devices; Windows, Linux, macOS; modern OS support. Full parity with the web app.

## Decisions (2026-12-18, user)

- Approach: **native rewrite** — no React/MUI reuse; UI reimplemented natively.
- Framework: **Flutter / Dart** (chosen over Avalonia/C#, Qt 6 C++, Compose/Kotlin). TS→Dart port is closest; stable desktop on all 3 OSes; libusb via dart:ffi; ffmpeg/at3tool bundled as sidecars.
- Scope: **full parity** — NetMD + HiMD + Network Walkman + Remote NetMD + Shazam recognition + local/remote encoders + Win95 (react95) theme.
- Repo: **`mak0t0san/webminidisc-native`**; porting reference as submodule `reference/webminidisc/`.
- Releases: GitHub Actions — Windows NSIS/MSI, macOS universal DMG (notarized), Linux AppImage/deb; auto-update.
- Architectures: Win x64, macOS universal (arm64+x86_64), Linux x64; ARM64 Linux/Win TBD.

## Architecture plan

- `lib/usb/` — libusb-1.0 FFI bindings + device manager (pairing, hotplug events).
- `lib/netmd/` — protocol ports: netmd-js (USB proto 0x04/0x06, P2 upload, SP/SPM/SPJ, groups, full-width titles), himd-js, networkwm-js, netmd-exploits (factory mode, track dump, TOC manipulation), remote-netmd (WebSocket).
- `lib/audio/` — ffmpeg wrapper (bundled native binary; AEA/ATRAC3/3+ decode), ATRAC encode (atracdenc/at3tool), mic/line-in recording, playback.
- `lib/library/` — SQLite (drift) local library; settings persistence.
- `lib/shazam/` — recognize flow port (16 kHz mono s16le).
- `lib/ui/` — screens/dialogs mirroring web components; Win95 theme as theme option.
- State: Riverpod mirroring web Redux slices.

## Porting notes

- **libusb ≥1.0.28 signature change**: `ssize_t libusb_get_device_list(libusb_context*, libusb_device***)` — returns the device count, list via out-param (vendored 1.0.30; `third_party/libusb/include/libusb.h` is authoritative).
- Zadig CLI driver install (elevated): `zadig-2.9.exe --install <vid>:<pid> --driver winusb` (from pbatard/libwdi releases; akeo.ie download URL serves HTML).
- Raw bulk-out on ep 0x02 times out (rc=-7) until the protocol handshake (control transfers) runs — expected; M1 layer starts with control transfers.
- linux-minidisc C++ (reference/webminidisc + upstream) remains a protocol reference.
- v86 only used by `atrac3os` encoder — replace with native binary; win95 theme is react95 skin (UI-only).
- Charsets: jconv replaced by native codecs (ICU etc. handle Shift-JIS/full-width).
- Windows USB: Zadig/libwdi WinUSB driver. Linux: udev rule.
- License: GPL-2.0 inherited.
- Auto-update: no first-party Flutter solution — GitHub Releases + community updater or custom check; decide at M7.

## Milestones

- M0: repo + Flutter scaffold + CI skeleton + libusb FFI spike against a real device
- M1: NetMD core — connect, TOC, device status, metadata, SP/SPM/SPJ upload (ffmpeg→PCM), disc erase, groups/full-width titles
- M2: encoders — bundled ffmpeg + ATRAC3/3+ encode, LP modes, remote encoder, ReplayGain
- M3: download/export — SP PCM download, exploit track dump (ATRAC), convert dialog
- M4: factory mode + exploits (TOC manipulation, firmware dump)
- M5: HiMD + Network Walkman
- M6: Remote NetMD + Shazam + line-in recording
- M7: Win95 theme + polish, installers + notarization + auto-update, full release

## Progress log

- 2026-12-18: decisions locked; repo created + cloned; libusb 1.0.30 MSVC vendored (`third_party/libusb/`); `reference/webminidisc` submodule added; Flutter 3.50.3 installed at C:\src\flutter. Test device present: Sony "Net MD Walkman" VID_054C&PID_00CA (= MZ-NE410/NF520D), problem code 28 (no driver) → Zadig WinUSB needed before spike.
- 2026-12-18/19: **M0 complete** — Zadig 2.9 CLI binds WinUSB (device Class USBDevice/Service WinUSB/OK); `tool/usb_spike.dart` green (enumerate 24 devices, open, config 1, claim if0, product string "Net MD Walkman"; raw bulk-out timeout expected pre-handshake); flutter analyze/test clean; scaffold + CI + README committed `82d412c`, pushed to origin/main.

## Open items

- Target architectures beyond defaults (Win ARM64, Linux ARM64).
- Auto-update mechanism (M7).
- MSIX vs NSIS for Windows (default NSIS).

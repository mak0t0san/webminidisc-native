# Operator Instructions — webminidisc-native

## Project

`mak0t0san/webminidisc-native` — native desktop app for NetMD/HiMD/Network-Walkman MiniDisc devices. Flutter/Dart **rewrite** of Web MiniDisc Pro (full parity scope). Porting reference: `reference/webminidisc/` (submodule of asivery/webminidisc). GPL-2.0.

## Stack decisions (2026-12-18)

- Flutter stable 3.50.x (this box: `C:\src\flutter`, user PATH set), Dart 3.14.
- USB: libusb-1.0 via dart:ffi; vendored MSVC binaries in `third_party/libusb/`. Windows needs WinUSB via Zadig/libwdi; Linux udev rule (webminidisc `extra/70-netmd.rules`).
- Audio: bundled native ffmpeg + at3tool/atracdenc (ATRAC3/3+); remote encoder over HTTP.
- Storage: SQLite (drift). State: Riverpod. Win95 (react95) look as a theme option.
- Releases: GH Actions — Win NSIS/MSI, macOS universal DMG notarized, Linux AppImage/deb; auto-update TBD.
- Scope/milestones: see `.operator/specs/native-desktop-app.md`.

## Environment

- Windows dev box: VS 18 Community + NativeDesktop workload, git, gh (mak0t0san), Flutter `C:\src\flutter`.
- Test device: Sony "Net MD Walkman" `VID_054C&PID_00CA` — needs Zadig WinUSB before libusb/WebUSB can open it.

## Status

- M0 complete (2026-12-19, commit 82d412c): scaffold, libusb spike green, CI. Next: M1 (NetMD core protocol port).

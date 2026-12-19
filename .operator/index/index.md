---
description: webminidisc-native repo map — Flutter scaffold, libusb spike, vendored libusb, reference submodule, CI
read_if: Navigating webminidisc-native, working on milestones, porting protocols or USB/audio layers
---

# Private Project Index

## Architecture

- Flutter desktop app (windows/macos/linux runners) rewriting Web MiniDisc Pro; protocol ports planned under `lib/` (netmd/, audio/, library/, shazam/, ui/) — scaffold only so far.
- USB: vendored libusb-1.0.30 (`third_party/libusb/`, MSVC builds + headers + examples); spike at `tool/usb_spike.dart` (dart:ffi; libusb ≥1.0.28 `get_device_list` signature gotcha — see specs).
- Porting reference: `reference/webminidisc/` submodule (asivery/webminidisc).
- CI: `.github/workflows/ci.yml` (analyze/test + per-OS release builds on main/PR).

## Project Index

- `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`, `.metadata` — Flutter package (org wiki.minidisc, project webminidisc_native; dep: ffi).
- `lib/main.dart`, `test/widget_test.dart` — scaffold counter app + smoke test (replace at M1).
- `windows/`, `macos/`, `linux/` — platform runners (CMake/Xcode); Windows runner will bundle libusb-1.0.dll from M1 on.
- `tool/usb_spike.dart` — libusb FFI spike: enumerate/open/claim/string/bulk probe for `054c:00ca`.
- `.github/workflows/ci.yml` — CI workflow.
- `README.md` — project readme (requirements, run instructions, milestones).

### `third_party/libusb/` — vendored libusb-1.0.30

- `include/libusb.h` — authoritative headers (signature changes vs older libusb live here).
- `VS20xx/*/dll/libusb-1.0.dll` — prebuilt DLLs per compiler/arch; `examples/bin64/` has listdevs etc.
- `examples/`, `MinGW*/` — other builds/examples.

### `reference/webminidisc/` — submodule of asivery/webminidisc

- Porting reference for protocols, encoders, UI behavior; see that repo's own brain/index.
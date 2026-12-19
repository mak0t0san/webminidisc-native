# Web MiniDisc — Native

Native desktop app for NetMD / HiMD / Network-Walkman MiniDisc devices — a Flutter rewrite of [Web MiniDisc Pro](https://github.com/asivery/webminidisc) (full parity scope).

> Status: **M0** — project scaffold + libusb FFI spike. See [milestones](#milestones).

## Requirements

- [Flutter](https://docs.flutter.dev/) stable (3.50+)
- **Windows**: Visual Studio with the "Desktop development with C++" workload; the MiniDisc must be bound to **WinUSB** via [Zadig](https://zadig.akeo.ie/) (same as the web app)
- **macOS**: Xcode (command-line tools included)
- **Linux**: GTK dev libraries; USB permissions via udev rule (see [`extra/70-netmd.rules`](reference/webminidisc/extra/70-netmd.rules) in the reference repo)

## Running

```sh
flutter pub get
flutter run -d windows   # or: macos / linux
```

USB spike (libusb via dart:ffi, no Flutter runtime needed):

```powershell
# Windows: put libusb-1.0.dll on PATH (vendored in third_party/libusb/)
$env:PATH = "$PWD\third_party\libusb\VS2022\MS64\dll;$env:PATH"
dart run tool/usb_spike.dart
```

## Layout

- `lib/` — app sources (growing per milestone)
- `tool/usb_spike.dart` — libusb FFI spike: enumerate / open / claim / bulk-test a NetMD device
- `third_party/libusb/` — vendored libusb-1.0.30 (MSVC builds + headers)
- `reference/webminidisc/` — submodule of [asivery/webminidisc](https://github.com/asivery/webminidisc), the porting reference
- `.github/workflows/` — CI (analyze/test + per-OS release builds)

## Milestones

- **M0** — scaffold, CI, libusb FFI spike against a real device
- **M1** — NetMD core: connect, TOC, status, metadata, SP/SPM/SPJ upload, disc erase, groups/full-width titles
- **M2** — encoders: bundled ffmpeg, ATRAC3/3+ (LP), remote encoder, ReplayGain
- **M3** — download/export: SP PCM, exploit track dump (ATRAC), convert
- **M4** — factory mode + exploits
- **M5** — HiMD + Network Walkman
- **M6** — Remote NetMD + Shazam + line-in recording
- **M7** — Win95 theme, installers, notarization, auto-update, full release

## License

GPL-2.0 (inherited from Web MiniDisc Pro).
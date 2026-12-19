# Vendored native binaries (`third_party/*/win/`)

Reproduce everything with:

```powershell
pwsh -NoProfile -File tool/fetch_binaries.ps1   # idempotent; skips existing outputs
```

Binaries are gitignored (see `.gitignore`); sources, scripts, and this doc are committed.
Shared test input for all verifications (2 s 44.1 kHz stereo s16le):

```powershell
ffmpeg -y -f lavfi -i sine=frequency=440:duration=2 -ar 44100 -ac 2 in.wav
# in.wav = 352,878 bytes (352,800 PCM + 78 header)
```

---

## ffmpeg (static win64)

- **Source**: gyan.dev `ffmpeg-release-essentials.zip` (rolling release; BtbN
  `ffmpeg-master-latest-win64-gpl.zip` as fallback in the fetch script).
- **Archive**: `ffmpeg-9.1-essentials_build`; only `bin/ffmpeg.exe` + root `LICENSE` kept.
- **Version** (`ffmpeg -version` first line):
  `ffmpeg version 9.1-essentials_build-www.gyan.dev Copyright (c) 2000-2026 the FFmpeg developers`
  — built with gcc 16.2.0 (MSYS2), static GPL build (`--enable-gpl --enable-version3 --enable-static`).
- **Output**: `third_party/ffmpeg/win/ffmpeg.exe` — 110,590,976 bytes; `LICENSE.txt` — 35,147 bytes (committed).
- **Verify**: generates the test WAV above (`-f lavfi sine` works — lavfi present in essentials).

## atracdenc (ATRAC1/3/3+ open encoder)

- **Source**: `https://github.com/dcherednik/atracdenc.git` @ `cb17070`
  ("Merge pull request #85 from dcherednik/codex/gain-harmonic-transient", master 2026-09-08),
  submodule `src/lib/libgha` @ `00a9524` (branch `at3pghadev`). Vendored as a git submodule at
  `third_party/atracdenc/src/`. (webminidisc's `extra/BUILD_ATRACDENC.md` pinned `e16e9c6` +
  emscripten + libsndfile; native master uses the Media Foundation PCM backend — no libsndfile.)
- **Build** (exact, from `Launch-VsDevShell.ps1 -Arch amd64`):

  ```powershell
  git -C third_party/atracdenc/src submodule update --init --recursive
  cmake -S third_party/atracdenc/src -B third_party/atracdenc/build `
        -G "Visual Studio 18 2026" -A x64 -DATRACDENC_PCM_IO_BACKEND=mediafoundation
  cmake --build third_party/atracdenc/build --config Release
  # exe: third_party/atracdenc/build/src/Release/atracdenc.exe
  ```

  (`third_party/atracdenc/build/` is CMake output — gitignore it alongside the exe.)

  MSVC 19.52.37025 (VS 18 Community); generator auto-detected (VS 17 2022 also accepted).
- **Output**: `third_party/atracdenc/win/atracdenc.exe` — 533,504 bytes.
- **CLI surface** (`--help`):

  ```text
  atracdenc is a tool to encode in to ATRAC1 or ATRAC3, ATRAC3PLUS, decode from ATRAC1 formats
  Usage: atracdenc {-e <codec> | --encode=<codec> | -d | --decode} -i <in> -o <out>
    -e/--encode {atrac1 | atrac3 | atrac3_lp | atrac3plus}   -d/--decode (ATRAC1 only)
    -i <in>  -o <out>  -h
    --container {aea|oma|riff|rm|raw}
      ATRAC1: aea, raw | ATRAC3: oma, riff, rm, raw | ATRAC3PLUS: oma, riff, raw
    --bitrate N            (ATRAC3 + RealMedia container only)
    --bfuidxconst, --notransient[=mask]
  ```

- **Verify** (test WAV, 352,878 bytes):
  - `-e atrac3 -i in.wav -o out.oma --bitrate 132` → **36,984 bytes** = 96-byte OMA header
    (`EA3\x01`, tag size byte[5] = 96, encryption `ff ff`) + 36,888 ATRAC3 frames
    (measured bitrate 146,081 bps; frame sync `a3 00 00 4f ff ff ff fe` at offset 96).
  - `-e atrac3 -o out.aea --bitrate 132` → succeeds but **container silently falls back to OMA**
    (AEA is ATRAC1-only on master); file = 36,984 bytes, `EA3\x01` magic.
  - `-e atrac1 -o out1.aea` → **76,672 bytes** = 2,048-byte AEA header
    (`AeaMetaSize = 2048`: LE32 meta size @0, title = output filename stem @4, channels @264 = 2)
    + 74,624 ATRAC1 frames.

## atrac3os (original Sony ATRAC3/3+ encoder, native Windows)

### Upstream (webminidisc `extra/atrac3os`)

Caldera system image, **not** a standalone CLI: `program.c` wraps Sony's `libatrac.so.1`
(i386 Linux ELF from the PSP SDK; `atracproject.py` links it + `libm` + `tiny` allocator)
with GCC inline-asm port I/O (0xFF print / 0xFE progress / 0xFC hypervisor transfer) and
runs inside patched v86 in the browser. Entry points: `global_init`, `process` (reads
`0x850000`: 64-bit PCM length, bitrate, is-last flag; PCM from `0x50000000`, ATRAC out to
`0x60000000`). **Output = raw ATRAC frames — 0-byte header.** Bitrate table (`configs.c`,
reverse-engineered by @cillyvms) selects **stereo-only** configs: ATRAC3 66/105/132 kbps,
ATRAC3+ 48/64/96/128/160/192/256/320/352 kbps (matches remote-library's A3+ list).
Sources vendored at `third_party/atrac3os/src/` (`program.c`, `atrac.h`, `configs.c`,
`stdlib-func.c`, `tiny.c/h`, `Makefile`, `atracproject.py`, `README-upstream.md`).

### Native Windows adaptation

No Windows `libatrac` exists (Sony ships it as i386 ELF only; the PSP SDK's Windows host
tool `at3tool.exe` has it statically linked). The native path therefore uses:

1. **Sidecar** — `psp_at3tool.exe` (790,528 bytes) + `msvcr71.dll` (348,160 bytes), from
   `XyLe-GBP/ATRACTool-Reloaded` v1.53.2620.913 portable zip (`res/psp_at3tool.exe`,
   `res/msvcr71.dll`). This is the same exe `MiniDisc-wiki/atrac-api` runs under wine.
   - Identity: `SCEI ATRAC3plus Codec TOOL Version 2.0.0.0`, `SCE CONFIDENTIAL`,
     `built w/ ATRAC3plus library version 1.02`; PE machine 14C (i386), CUI,
     imports `MSVCR71.dll` + `KERNEL32.dll` only (libatrac static).
   - **CLI surface** (no-arg help):

     ```text
     Usage : at3tool [-<option>] file1 file2
       -e : encode file1 (16-bit linear PCM WAV) to file2
       -br N : specify the bitrate N kbps
       -loop S E : loop start/end sample offsets (0 <= S < S+6143 <= E < samples)
       -wholeloop : set the whole loop
       -d : decode file1 to file2 (16-bit linear PCM WAV)
       -repeat N : repeat loop part N times when decoding (default 2)
     ```

2. **Shim** — `third_party/atrac3os/src/atrac3os_win.c` (this repo), built with MSVC:

   ```powershell
   cl /nologo /O2 /W3 /MT /std:c11 /D_CRT_SECURE_NO_WARNINGS "/Fe:<third_party\atrac3os\win\atrac3os.exe>" atrac3os_win.c
   ```

   Passes all at3tool options through to the sibling `psp_at3tool.exe`; adds
   `--list-codecs` (prints the vendored `configs.c` table) and `-h`. For `-e`, strips the
   RIFF ATRAC-WAVE header from the sidecar output (port of webminidisc `src/utils.ts`
   `getATRACWAVEncoding` chunk walk) so the output is **raw ATRAC frames — 0-byte header,
   exactly what `program.c` emits** and what NetMD upload expects. Decode (`-d`) passes
   through (sidecar wants RIFF `.at3` input; re-encode the shim's raw output first if needed).
- **Output**: `third_party/atrac3os/win/atrac3os.exe` — 167,424 bytes (x64, /MT).

### Verify (test WAV, 352,878 bytes)

- Sidecar directly: `psp_at3tool.exe -e -br 132 in.wav out3.at3` →
  `Encoding 132 kbps (ATRAC3)`, `Total Encoded Bytes = 33792 Bytes@88frames(ave=384bytes)`;
  `out3.at3` = **33,868 bytes** = **76-byte RIFF ATRAC-WAVE header**
  (RIFF+WAVE 12, `fmt ` 8+32 with wFormatTag `0x0270`, 2 ch, 44100 Hz, blockAlign 384;
  `fact` 8+8; `data` chunk header 8) + 33,792 ATRAC3 frames (sync `a2 04 46 48 …`).
- Shim: `atrac3os.exe -e -br 132 in.wav out5.at3` → same sidecar run +
  `atrac3os: stripped 76-byte ATRAC-WAVE header, 33792 raw ATRAC bytes written`;
  `out5.at3` = **33,792 bytes**, head `a2 04 46 48 61 63 e6 e5` — identical payload to
  `out3.at3` from offset 76.
- `atrac3os.exe --list-codecs` prints 19 configs (ATRAC3 52–132, ATRAC3+ 32–352;
  stereo A3+ set = 48/64/96/128/160/192/256/320/352).

### Output header sizes (all encoders, for the upload path)

| Producer | Container | Header |
| --- | --- | --- |
| `program.c` (atrac3os via v86/Caldera) | raw ATRAC frames | **0** |
| `atrac3os.exe` shim (native, this repo) | raw ATRAC frames (RIFF stripped) | **0** |
| `psp_at3tool.exe` / atrac-api remote | RIFF "ATRAC-WAVE" | **76** (measured; `remote-library.ts` strips `getATRACWAVEncoding().headerLength`) |
| atracdenc OMA | EA3 | **96** (`EA3\x01`, tag@5) |
| atracdenc AEA | AEA (ATRAC1 only) | **2,048** (`AeaMetaSize`) |

Compression vs test WAV (352,878 B): Sony 132 kbps → 33,792 B frames (10.4×);
atracdenc 132 kbps → 36,888 B frames (9.6×).

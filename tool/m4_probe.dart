// M4b device probe: FirmwareDumper readFirmware (ram/rom sha), SPM upload
// via the web parity chain (MonoSPUpload require + SPUpload envelop(1) +
// prepareTrack rewrap + session upload), ForceTOCEdit round-trip, TOC before
// /after. Web GT: firmware sha via isolated-world eval (tool/gt_m4.mjs has
// the assembly/store vectors; firmware GT is device-side, hash-compared).
// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';
import 'package:webminidisc_native/exploits/exploit_state.dart';
import 'package:webminidisc_native/exploits/exploits.dart';
import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/factory.dart';
import 'package:webminidisc_native/netmd/flows.dart';
import 'package:webminidisc_native/netmd/md_track.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

String sha256Hex(Uint8List b) =>
    SHA256Digest().process(b).map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Future<Uint8List> encodeMonoAt3(int bitrate) async {
  final work = Directory.systemTemp.createTempSync('wmd-m4-probe');
  final wav = '${work.path}${Platform.pathSeparator}mono.wav';
  final raw = '${work.path}${Platform.pathSeparator}out.raw';
  final ffmpeg =
      'third_party${Platform.pathSeparator}ffmpeg${Platform.pathSeparator}win${Platform.pathSeparator}ffmpeg.exe';
  var proc = await Process.run(ffmpeg, [
    '-y', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2',
    '-ar', '44100', '-ac', '1', wav,
  ]);
  if (proc.exitCode != 0) throw StateError('ffmpeg: ${proc.stderr}');
  final shim =
      'third_party${Platform.pathSeparator}atrac3os${Platform.pathSeparator}win${Platform.pathSeparator}atrac3os.exe';
  // NetMD mono ATRAC3: 52/66 only (132 is stereo-only in psp_at3tool).
  // Web SPM AEA files are ATRAC1 mono; the chain (wireformat l105kbps +
  // MonoSPUpload patch + rewrap) is codec-agnostic for probe purposes.
  proc = await Process.run(shim, ['-e', '-br', '$bitrate', wav, raw]);
  if (proc.exitCode != 0) {
    throw StateError('atrac3os(${proc.exitCode}): ${proc.stderr}\n${proc.stdout}');
  }
  final data = File(raw).readAsBytesSync();
  work.deleteSync(recursive: true);
  return data;
}

Future<void> printToc(NetMDInterface iface, String label) async {
  final disc = await listContent(iface);
  print('$label TOC: disc="${disc.title}" tracks=${disc.trackCount} '
      'used=${disc.usedFrames} left=${disc.leftFrames}');
  for (final g in disc.groups) {
    for (final t in g.tracks) {
      print('  [${g.index}] track ${t.index}: "${t.title}" '
          '${t.durationFrames}f ch=${t.channel.value} enc=${t.encoding.value}');
    }
  }
}

Future<void> main(List<String> args) async {
  // Phases: fw (firmware dump), spm (MonoSPUpload+SPUpload chain),
  // toc (ForceTOCEdit). Default: all.
  final phases = args.isEmpty ? const {'fw', 'spm', 'toc'} : args.toSet();
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) {
    print('no netmd device');
    return;
  }
  final transport = NetMdTransport(manager, device);
  await transport.init();
  final iface = NetMDInterface(transport);
  final factory = NetMDFactoryInterface(transport);
  try {
    await iface.stop();
  } catch (_) {
    /* Ignore */
  }
  await factory.auth();
  final esm = await ExploitStateManager.create(iface, factory);
  print('device: ${esm.device.versionCode} hwid=0x${esm.device.hwid.toRadixString(16)}');

  // --- Phase 1: firmware dump (FirmwareDumper) -----------------------------
  if (phases.contains('fw')) {
    final fw = FirmwareDumper(esm);
    final dumped = await fw.readFirmware((type, read, total) {
      if (read == total) print('  $type done: $read/$total');
    });
    final ram = dumped.ram;
    final rom = dumped.rom;
    print('firmware: ram=${ram.length} sha256=${sha256Hex(ram)}');
    print('firmware: rom=${rom?.length} sha256=${sha256Hex(rom!)}');
    print('firmware: dram=${dumped.dram?.length}');
    // 4 KB chunk shas (web GT parity: tool/gt_m4.mjs-style window eval).
    for (var i = 0; i < ram.length; i += 0x1000) {
      final end = i + 0x1000 < ram.length ? i + 0x1000 : ram.length;
      print('fwchunk ram $i ${sha256Hex(Uint8List.sublistView(ram, i, end))}');
    }
    for (var i = 0; i < rom.length; i += 0x1000) {
      final end = i + 0x1000 < rom.length ? i + 0x1000 : rom.length;
      print('fwchunk rom $i ${sha256Hex(Uint8List.sublistView(rom, i, end))}');
    }
  }

  await printToc(iface, 'pre-SPM');

  // --- Phase 2: SPM upload via MonoSPUpload + SPUpload envelop -------------
  if (phases.contains('spm')) {
    final frames = await encodeMonoAt3(66);
    print('SPM ATRAC3 mono 66: ${frames.length} bytes '
        '(frame mult 192: ${frames.length % 192 == 0}, '
        '212: ${frames.length % 212 == 0})');
    final mono = await esm.require('MonoSPUpload', () => MonoSPUpload(esm));
    print('exploits loaded: ${esm.getCurrentlyLoaded()}');
    await esm.envelop<int>('SPUpload', () => SPUpload(esm),
        (sp) async {
      final trk = (sp as SPUpload).prepareTrack(
          MDTrack('m4spm', Wireformat.l105kbps.value, frames, 0x400));
      print('prepareTrack: ${trk.data.length} bytes '
          'frames=${trk.getFrameCount()}');
      final session = MDSession(iface);
      try {
        await session.init();
        final res = await session.downloadTrack(trk,
            progressCallback: ({required totalBytes, required writtenBytes}) {
          // Compact progress: every ~256 KB.
          if (writtenBytes % 262144 < 4096) {
            print('  upload $writtenBytes/$totalBytes');
          }
        });
        final index = res[0] as int;
        print('SPM uploaded: track=$index');
        return index;
      } finally {
        await session.close();
      }
    }, [1]);
    await esm.unload(mono); // web: enableMonoUpload(false)
    print('MonoSPUpload unloaded');
  }

  await printToc(iface, 'post-SPM');

  // --- Phase 3: ForceTOCEdit round-trip ------------------------------------
  if (phases.contains('toc')) {
    final force = await esm.require('ForceTOCEdit', () => ForceTOCEdit(esm));
    await (force as ForceTOCEdit).forceTOCEdit();
    print('forceTOCEdit done');
    await printToc(iface, 'post-ForceTOC');
  }
}
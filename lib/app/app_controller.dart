// App state: device discovery, connection, status/TOC polling, actions.
// Mirrors webminidisc's redux wiring at M1 scale (plain ChangeNotifier;
// Riverpod slices arrive with the full feature set).

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../audio/atrac3os_encoder.dart';
import '../audio/convert.dart';
import '../audio/ffmpeg_encoder.dart';
import '../audio/remote_encoder.dart';
import '../audio/upload_encoder.dart';
import '../exploits/exploit.dart';
import '../exploits/exploit_state.dart';
import '../exploits/exploits.dart';
import '../netmd/enums.dart';
import '../netmd/factory.dart';
import '../netmd/flows.dart';
import '../netmd/md_track.dart';
import '../netmd/models.dart';
import '../netmd/netmd_interface.dart';
import '../netmd/transport.dart';
import '../netmd/utils.dart';
import '../usb/usb_device.dart';

enum ConnState { disconnected, connecting, connected }

/// Downloaded track bytes + container extension ('aea' | 'wav').
class DownloadedFile {
  const DownloadedFile(this.extension, this.data);
  final String extension;
  final Uint8List data;
}

class AppController extends ChangeNotifier {
  UsbManager? _manager;
  NetMdTransport? _transport;
  NetMDInterface? _iface;
  NetMDFactoryInterface? _factory;
  ExploitStateManager? _esm;
  Timer? _pollTimer;
  Future<void> _statusInFlight = Future<void>.value();
  bool _statusRefreshPending = false;
  bool _tocRefreshPending = false;

  /// Cancel polling AND drain any in-flight status refresh: the reply FIFO
  /// has no mutex (web parity: @asyncMutex per service method), so a refresh
  /// already running when an action starts steals the action's reply and
  /// readReply's len==0 loop spins forever (play/pause hang).
  Future<void> _pausePoll() async {
    // ignore: avoid_print
    print('[poll] pause');
    _pollTimer?.cancel();
    _pollTimer = null;
    await _statusInFlight;
    // ignore: avoid_print
    print('[poll] paused');
  }

  void _resumePoll() {
    _statusInFlight = Future<void>.value();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      // Keep _statusInFlight pointing at the actually-running refresh so
      // _pausePoll drains it (the guard in _refreshStatus skips overlaps).
      if (_statusRefreshPending) return;
      _statusInFlight = _refreshStatus();
      // Fallback: a failed/lost initial TOC load leaves disc null with no
      // state transition to retrigger it (position is no longer in the key).
      if (_disc == null && !_tocRefreshPending) _statusInFlight = _refreshToc();
    });
  }

  ConnState _connState = ConnState.disconnected;
  bool _busy = false;
  String? _error;

  NetMdUsbDevice? _device;
  int? _netMdLevel;
  DeviceStatus? _status;
  NetMdDisc? _disc;
  String _lastStateKey = '';

  List<NetMdUsbDevice> get devices => _manager?.devices ?? const [];
  ConnState get connState => _connState;
  bool get busy => _busy;
  String? get error => _error;
  NetMdUsbDevice? get device => _device;
  int? get netMdLevel => _netMdLevel;
  DeviceStatus? get status => _status;
  NetMdDisc? get disc => _disc;
  NetMDInterface? get iface => _iface;
  NetMDFactoryInterface? get factoryIface => _factory;
  ExploitStateManager? get exploitStateManager => _esm;

  void clearError() {
    _error = null;
    notifyListeners();
  }

  /// Re-enumerate devices (USB unplug/replug, driver changes).
  Future<void> refreshDevices() async {
    _manager?.dispose();
    _manager = UsbManager();
    notifyListeners();
  }

  Future<void> connect(NetMdUsbDevice device) async {
    _connState = ConnState.connecting;
    _error = null;
    notifyListeners();
    try {
      final transport = NetMdTransport(_manager!, device);
      await transport.init();
      final iface = NetMDInterface(transport);
      final level = await iface.getNetMDLevel();
      _device = device;
      _transport = transport;
      _iface = iface;
      _netMdLevel = level;
      _connState = ConnState.connected;
      await _refreshStatus();
      _resumePoll();
    } catch (e) {
      _connState = ConnState.disconnected;
      _error = 'Connect failed: $e';
    }
    notifyListeners();
  }

  Future<void> disconnect() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    try {
      await _transport?.finalize();
    } catch (_) {}
    _transport = null;
    _iface = null;
    _factory = null;
    _esm = null;
    _device = null;
    _disc = null;
    _status = null;
    _netMdLevel = null;
    _connState = ConnState.disconnected;
    notifyListeners();
  }

  /// Web parity (`NetMDInterface.factory` + persistent factory service):
  /// stop → auth → ESM create, cached for the session. Deck factory-auth
  /// state is device-side (resets on power cycle); patch slots persist.
  Future<ExploitStateManager> _ensureFactory() async {
    final cached = _esm;
    if (cached != null) return cached;
    // ignore: avoid_print
    print('[factory] auth+create');
    final factory = NetMDFactoryInterface(_transport!);
    try {
      await _iface!.stop();
    } catch (_) {
      /* Ignore */
    }
    await factory.auth();
    final esm = await ExploitStateManager.create(_iface!, factory);
    _factory = factory;
    _esm = esm;
    return esm;
  }

  Future<void> _refreshStatus() async {
    // Re-entrancy guard (web parity: @asyncMutex serializes the service):
    // during playback the position changes every tick, and an overlapping
    // status/listContent pair desyncs the shared reply FIFO — the stuck
    // refresh then blocks every action (readReply len==0 spins forever).
    if (_statusRefreshPending) {
      // ignore: avoid_print
      print('[poll] skip (pending)');
      return;
    }
    _statusRefreshPending = true;
    // ignore: avoid_print
    print('[poll] start');
    try {
      final iface = _iface;
      if (iface == null) return;
      try {
        final st = await getDeviceStatus(iface);
        _status = st;
        // Web parity: TOC refresh on disc/state/track transitions — NOT on
        // position changes (playback would re-list every tick and saturate
        // the UI thread: ~20 sync-FFI commands per listContent).
        final key = '${st.discPresent}|${st.state}|${st.track}';
        if (key != _lastStateKey) {
          _lastStateKey = key;
          // Disc (un)plug / state transition: refresh the TOC.
          // ignore: avoid_print
          print('[poll] toc refresh ($key)');
          await _refreshToc();
        }
      } catch (e) {
        _error = 'Status: $e';
        // ignore: avoid_print
        print('[poll] error $e');
      }
      notifyListeners();
    } finally {
      _statusRefreshPending = false;
      // ignore: avoid_print
      print('[poll] done');
    }
  }

  Future<void> _refreshToc() async {
    if (_tocRefreshPending) return;
    _tocRefreshPending = true;
    final iface = _iface;
    if (iface == null) {
      _tocRefreshPending = false;
      return;
    }
    try {
      _disc = await listContent(iface);
    } catch (e) {
      _error = 'TOC: $e';
    }
    _tocRefreshPending = false;
    notifyListeners();
  }

  Future<void> refreshToc() => _run(() => _refreshToc());

  Future<void> _run(Future<void> Function() action) async {
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await action();
    } catch (e) {
      _error = '$e';
    }
    _busy = false;
    notifyListeners();
  }

  /// Like [_run], but pauses the 500 ms status poll for the action's
  /// duration: the reply FIFO has no mutex (web parity: @asyncMutex on every
  /// service method), and a stolen reply leaves readReply's len==0 loop
  /// spinning forever (play/pause hang).
  Future<void> _runExclusively(Future<void> Function() action) async {
    _busy = true;
    _error = null;
    // ignore: avoid_print
    print('[action] start');
    await _pausePoll();
    notifyListeners();
    try {
      await action();
    } catch (e) {
      _error = '$e';
      // ignore: avoid_print
      print('[action] error $e');
    }
    _busy = false;
    // ignore: avoid_print
    print('[action] done');
    _resumePoll();
    notifyListeners();
  }

  // --- actions (webminidisc parity names) --------------------------------

  Future<void> setDiscTitles(String halfWidth, String fullWidth) =>
      _runExclusively(() async {
        await _iface!.setDiscTitle(halfWidth);
        await _iface!.setDiscTitle(fullWidth, wchar: true);
        await _refreshToc();
      });

  Future<void> setTrackTitles(int track, String halfWidth, String fullWidth) =>
      _runExclusively(() async {
        await _iface!.setTrackTitle(track, halfWidth);
        await _iface!.setTrackTitle(track, fullWidth, wchar: true);
        await _refreshToc();
      });

  Future<void> eraseDisc() => _runExclusively(() async {
        await _iface!.eraseDisc();
        await _refreshToc();
      });

  Future<void> play() => _runExclusively(() => _iface!.play());
  Future<void> pause() => _runExclusively(() => _iface!.pause());
  Future<void> nextTrack() => _runExclusively(() => _iface!.nextTrack());
  Future<void> previousTrack() => _runExclusively(() => _iface!.previousTrack());

  // --- factory/exploit actions (web netmdFactoryService parity) -----------

  Exploit? _discSwap;
  Exploit? _spSpeedup;
  bool get discSwapDetectionLoaded => _discSwap != null;
  bool get spSpeedupActive => _spSpeedup != null;

  /// Web `readFirmware`: RAM + flash ROM slices (dram on RH1 HiMD).
  Future<({Uint8List ram, Uint8List? rom, Uint8List? dram})?>
      readFirmware() async {
    ({Uint8List ram, Uint8List? rom, Uint8List? dram})? out;
    await _run(() async {
      await _pausePoll();
      try {
        final esm = await _ensureFactory();
        final fw = FirmwareDumper(esm);
        // Throttle: the callback fires per 0x10 read (~46k times) — one
        // notifyListeners rebuild each would saturate the UI thread.
        out = await fw.readFirmware((type, read, total) {
          if (read != total && read % 0x40000 != 0) return;
          _progressText = 'Firmware $type $read/$total';
          notifyListeners();
        });
        _progressText = null;
      } finally {
        _resumePoll();
      }
    });
    return out;
  }

  /// Web `flushUTOCCacheToDisc`: ForceTOCEdit writes the UTOC cache into the
  /// disc TOC (raise/lower + trigger code execution).
  Future<void> flushUtcToDisc() => _run(() async {
        await _pausePoll();
        try {
          final esm = await _ensureFactory();
          final f =
              await esm.require('ForceTOCEdit', () => ForceTOCEdit(esm));
          await (f as ForceTOCEdit).forceTOCEdit();
          await _refreshToc();
        } finally {
          _resumePoll();
        }
      });

  /// Web `runTetris`: MiniTris via USBCodeExecution.
  Future<void> runTetris() => _run(() async {
        await _pausePoll();
        try {
          final esm = await _ensureFactory();
          final t = await esm.require('Tetris', () => Tetris(esm));
          await (t as Tetris).playTetris();
        } finally {
          _resumePoll();
        }
      });

  /// Web `setDiscSwapDetection`: loads/unloads DisableDiscDetection.
  Future<void> setDiscSwapDetection(bool enabled) => _run(() async {
        final esm = await _ensureFactory();
        if (enabled) {
          _discSwap ??= await esm.require(
              'DisableDiscDetection', () => DisableDiscDetection(esm));
        } else if (_discSwap != null) {
          await esm.unload(_discSwap!);
          _discSwap = null;
        }
      });

  /// Web `setSPSpeedupActive`: loads/unloads PCMFasterUpload.
  Future<void> setSpSpeedupActive(bool active) => _run(() async {
        if (active == (_spSpeedup != null)) return;
        final esm = await _ensureFactory();
        if (active) {
          _spSpeedup = await esm.require(
              'PCMFasterUpload', () => PCMFasterUpload(esm));
        } else {
          await esm.unload(_spSpeedup!);
          _spSpeedup = null;
        }
      });

  /// Web `enterServiceMode`: EnterServiceMode via USBCodeExecution.
  Future<void> enterServiceMode() => _run(() async {
        final esm = await _ensureFactory();
        await esm.require('EnterServiceMode', () => EnterServiceMode(esm));
      });

  // --- upload (M2: encoders + track upload) ------------------------------

  String? _progressText;
  String? get progressText => _progressText;

  /// Encode [path] and upload it as a new track. [codec] is a recording
  /// codec family ('SPS'/'SPM'/'AT3'), [bitrate] the NetMD bitrate. Mirrors
  /// webminidisc's upload dialog + netmd.ts upload() (MDTrack 0x400 chunks,
  /// spMono for SPM). Status polling is paused for the duration (the netmd
  /// reply FIFO is not mutex-protected here, unlike netmd-js asyncMutex).
  Future<void> uploadAudio({
    required String path,
    required String codec,
    required int bitrate,
    bool replayGain = false,
    bool useRemote = false,
    String? title,
  }) =>
      _run(() async {
        final iface = _iface!;
        _progressText = 'Reading file...';
        notifyListeners();
        final bytes = await File(path).readAsBytes();
        final fileName = p.basename(path);
        final trackTitle =
            sanitizeHalfWidthTitle(title ?? p.withoutExtension(fileName));

        await _pausePoll();
        try {
          _progressText = 'Encoding...';
          notifyListeners();
          final data = await encodeForUpload(
            codec: codec,
            bitrate: bitrate,
            source: bytes,
            fileName: fileName,
            enableReplayGain: replayGain,
            useRemote: useRemote,
            callback: ({required stage, required progress, required total}) {
              _progressText = '${Atrac3osEncoder.userFriendlyStageName(stage) ??
                      RemoteEncoder.userFriendlyStageName(stage) ??
                      FfmpegEncoder.userFriendlyStageName(stage) ??
                      stage} ($progress/$total)';
              notifyListeners();
            },
          );

          final wf = switch (codec) {
            'SPS' || 'SPM' => Wireformat.pcm,
            'AT3' => switch (bitrate) {
                132 => Wireformat.lp2,
                105 => Wireformat.l105kbps,
                66 => Wireformat.lp4,
                _ => throw ArgumentError('Invalid AT3 bitrate $bitrate'),
              },
            _ => throw ArgumentError('Invalid codec $codec'),
          };

          _progressText = 'Uploading...';
          notifyListeners();
          // Web uploadSP: patch memory is too small for SPUpload-family
          // patches and PCMFasterUpload together — drop the speedup for the
          // duration of the upload, reload after.
          final esmCached = _esm;
          final speedupExploit = _spSpeedup;
          if (speedupExploit != null) await esmCached!.unload(speedupExploit);
          // Web parity (actions.ts SPM flow): decks without nativeMonoUpload
          // (e.g. NE410) need the MonoSPUpload firmware patch for mono SP
          // recording; the patched handler accepts the native spMono
          // sendTrack. Web unloads it after the upload.
          final ExploitStateManager? spmEsm =
              codec == 'SPM' &&
                      !(device?.deviceId?.nativeMonoUpload ?? false)
                  ? await _ensureFactory()
                  : null;
          final Exploit? monoUpload = spmEsm == null
              ? null
              : await spmEsm.require('MonoSPUpload', () => MonoSPUpload(spmEsm));
          await prepareDownload(iface);
          final session = MDSession(iface);
          try {
            await session.init();
            final trk = MDTrack(trackTitle, wf.value, data, 0x400);
            await session.downloadTrack(
              trk,
              discFormat:
                  codec == 'SPM' ? DiscFormat.spMono.value : null,
              progressCallback:
                  ({required totalBytes, required writtenBytes}) {
                _progressText =
                    'Uploading... $writtenBytes/$totalBytes';
                notifyListeners();
              },
            );
          } finally {
            await session.close();
            await iface.release();
          }
          if (monoUpload != null) await spmEsm!.unload(monoUpload);
          if (speedupExploit != null) {
            _spSpeedup = await esmCached!
                .require('PCMFasterUpload', () => PCMFasterUpload(esmCached));
          }
          _progressText = null;
          notifyListeners();
          await _refreshToc();
        } finally {
          _resumePoll();
        }
      });

  /// Download [track] from the disc (web downloadTracks parity): SP/SPM →
  /// AEA, LP2/LP4 → ATRAC-WAVE; [convert] rewraps via ffmpeg. Decks without
  /// a native saveTrack (0x30, e.g. MZ-NE410) fall back to the AtracRecovery
  /// exploit (cached-sector DRAM dump + container headers).
  Future<DownloadedFile?> downloadTrack(int track,
      {bool convert = false}) async {
    DownloadedFile? out;
    await _run(() async {
      // Status polling shares the transport reply FIFO (no asyncMutex port);
      // pause it for the duration, like uploadAudio.
      await _pausePoll();
      try {
        Uint8List data;
        String ext;
        try {
          final (format, bytes) = await download(
            _iface!,
            track,
            progress: (total, done) {
              _progressText = 'Downloading... $done/$total';
              notifyListeners();
            },
          );
          data = bytes;
          ext = format == DiscFormat.spMono.value ||
                  format == DiscFormat.spStereo.value
              ? 'aea'
              : 'wav';
        } on NetMDNotImplemented {
          _progressText = 'Exploit download...';
          notifyListeners();
          final esm = await _ensureFactory();
          final best = getBestSuited('AtracRecovery', esm.device);
          if (best == null) {
            throw StateError(
                'No AtracRecovery backend for ${esm.device.versionCode}');
          }
          final rec = switch (best) {
            'CachedSectorBulkDownload' => CachedSectorBulkDownload(esm),
            _ => throw StateError('Unknown AtracRecovery backend: $best'),
          };
          final result = await rec.downloadTrack(track,
              ({required read, required total, required action, sector}) {
            _progressText = '$action $read/$total';
            notifyListeners();
          });
          data = result.data;
          ext = result.extension;
        }
        if (convert) {
          _progressText = 'Converting...';
          notifyListeners();
        }
        final bytes = convert ? await convertToWav(data, ext) : data;
        out = DownloadedFile(ext, bytes);
        _progressText = null;
        notifyListeners();
      } finally {
        _resumePoll();
      }
    });
    return out;
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _manager?.dispose();
    super.dispose();
  }
}
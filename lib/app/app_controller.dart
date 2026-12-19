// App state: device discovery, connection, status/TOC polling, actions.
// Mirrors webminidisc's redux wiring at M1 scale (plain ChangeNotifier;
// Riverpod slices arrive with the full feature set).

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../netmd/flows.dart';
import '../netmd/models.dart';
import '../netmd/netmd_interface.dart';
import '../netmd/transport.dart';
import '../usb/usb_device.dart';

enum ConnState { disconnected, connecting, connected }

class AppController extends ChangeNotifier {
  UsbManager? _manager;
  NetMdTransport? _transport;
  NetMDInterface? _iface;
  Timer? _pollTimer;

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
      await _refreshToc();
      _pollTimer = Timer.periodic(
          const Duration(milliseconds: 500), (_) => _refreshStatus());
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
    _device = null;
    _disc = null;
    _status = null;
    _netMdLevel = null;
    _connState = ConnState.disconnected;
    notifyListeners();
  }

  Future<void> _refreshStatus() async {
    final iface = _iface;
    if (iface == null) return;
    try {
      final st = await getDeviceStatus(iface);
      _status = st;
      final key = '${st.discPresent}|${st.state}|${st.track}|'
          '${st.time?.minute}:${st.time?.second}';
      if (key != _lastStateKey) {
        _lastStateKey = key;
        // Disc (un)plug / state transition: refresh the TOC.
        await _refreshToc();
      }
    } catch (e) {
      _error = 'Status: $e';
    }
    notifyListeners();
  }

  Future<void> _refreshToc() async {
    final iface = _iface;
    if (iface == null) return;
    try {
      _disc = await listContent(iface);
    } catch (e) {
      _error = 'TOC: $e';
    }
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

  // --- actions (webminidisc parity names) --------------------------------

  Future<void> setDiscTitles(String halfWidth, String fullWidth) => _run(() async {
        await _iface!.setDiscTitle(halfWidth);
        await _iface!.setDiscTitle(fullWidth, wchar: true);
        await _refreshToc();
      });

  Future<void> setTrackTitles(int track, String halfWidth, String fullWidth) =>
      _run(() async {
        await _iface!.setTrackTitle(track, halfWidth);
        await _iface!.setTrackTitle(track, fullWidth, wchar: true);
        await _refreshToc();
      });

  Future<void> eraseDisc() => _run(() async {
        await _iface!.eraseDisc();
        await _refreshToc();
      });

  Future<void> play() => _run(() => _iface!.play());
  Future<void> pause() => _run(() => _iface!.pause());
  Future<void> nextTrack() => _run(() => _iface!.nextTrack());
  Future<void> previousTrack() => _run(() => _iface!.previousTrack());

  @override
  void dispose() {
    _pollTimer?.cancel();
    _manager?.dispose();
    super.dispose();
  }
}
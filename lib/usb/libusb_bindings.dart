// libusb-1.0 bindings via dart:ffi.
//
// Mirrors the surface netmd-js needs from WebUSB: device enumeration,
// open, configuration, interface claim, control transfers, bulk transfers
// and ASCII string descriptors.
//
// NOTE: libusb >= 1.0.28 changed libusb_get_device_list to
//   ssize_t libusb_get_device_list(libusb_context*, libusb_device***)
// (count by return value, list via out-param). Vendored build is 1.0.30.

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Parsed `struct libusb_device_descriptor` (18 bytes).
class UsbDeviceDescriptor {
  UsbDeviceDescriptor({
    required this.bcdUsb,
    required this.deviceClass,
    required this.vendorId,
    required this.productId,
    required this.bcdDevice,
    required this.iManufacturer,
    required this.iProduct,
    required this.iSerialNumber,
    required this.numConfigurations,
  });

  final int bcdUsb;
  final int deviceClass;
  final int vendorId;
  final int productId;
  final int bcdDevice;
  final int iManufacturer;
  final int iProduct;
  final int iSerialNumber;
  final int numConfigurations;

  @override
  String toString() =>
      '${vendorId.toRadixString(16).padLeft(4, '0')}:${productId.toRadixString(16).padLeft(4, '0')}';
}

typedef _InitNative = Int32 Function(Pointer<Pointer<Void>>);
typedef _Init = int Function(Pointer<Pointer<Void>>);

typedef _ExitNative = Void Function(Pointer<Void>);
typedef _Exit = void Function(Pointer<Void>);

// ssize_t libusb_get_device_list(libusb_context *ctx, libusb_device ***list);
typedef _GetDeviceListNative = IntPtr Function(
    Pointer<Void>, Pointer<Pointer<Pointer<Void>>>);
typedef _GetDeviceList = int Function(
    Pointer<Void>, Pointer<Pointer<Pointer<Void>>>);

typedef _FreeDeviceListNative = Void Function(Pointer<Pointer<Void>>, Int32);
typedef _FreeDeviceList = void Function(Pointer<Pointer<Void>>, int);

typedef _GetDeviceDescriptorNative = IntPtr Function(
    Pointer<Void>, Pointer<Uint8>);
typedef _GetDeviceDescriptor = int Function(Pointer<Void>, Pointer<Uint8>);

typedef _OpenNative = Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>);
typedef _Open = int Function(Pointer<Void>, Pointer<Pointer<Void>>);

typedef _CloseNative = Void Function(Pointer<Void>);
typedef _Close = void Function(Pointer<Void>);

typedef _ResetNative = Int32 Function(Pointer<Void>);
typedef _Reset = int Function(Pointer<Void>);

typedef _ClearHaltNative = Int32 Function(Pointer<Void>, Uint8);
typedef _ClearHalt = int Function(Pointer<Void>, int);

typedef _GetConfigurationNative = Int32 Function(
    Pointer<Void>, Pointer<Int32>);
typedef _GetConfiguration = int Function(Pointer<Void>, Pointer<Int32>);

typedef _SetConfigurationNative = Int32 Function(Pointer<Void>, Int32);
typedef _SetConfiguration = int Function(Pointer<Void>, int);

typedef _ClaimInterfaceNative = Int32 Function(Pointer<Void>, Int32);
typedef _ClaimInterface = int Function(Pointer<Void>, int);

typedef _ReleaseInterfaceNative = Int32 Function(Pointer<Void>, Int32);
typedef _ReleaseInterface = int Function(Pointer<Void>, int);

typedef _ControlTransferNative = Int32 Function(
    Pointer<Void>, Uint8, Uint8, Uint16, Uint16, Pointer<Uint8>, Uint16,
    Uint32);
typedef _ControlTransfer = int Function(
    Pointer<Void>, int, int, int, int, Pointer<Uint8>, int, int);

typedef _BulkTransferNative = Int32 Function(
    Pointer<Void>, Uint8, Pointer<Uint8>, Int32, Pointer<Int32>, Uint32);
typedef _BulkTransfer = int Function(
    Pointer<Void>, int, Pointer<Uint8>, int, Pointer<Int32>, int);

typedef _GetStringAsciiNative = IntPtr Function(
    Pointer<Void>, Uint8, Pointer<Uint8>, Int32);
typedef _GetStringAscii = int Function(
    Pointer<Void>, int, Pointer<Uint8>, int);

/// An opened libusb device handle.
class UsbDeviceHandle {
  UsbDeviceHandle._(this._lib, this._handle);

  final LibusbBindings _lib;
  final Pointer<Void> _handle;

  int get currentConfiguration {
    final out = calloc<Int32>();
    _lib.getConfiguration(_handle, out);
    final v = out.value;
    calloc.free(out);
    return v;
  }

  int setConfiguration(int config) =>
      _lib.setConfiguration(_handle, config);

  int claimInterface(int iface) => _lib.claimInterface(_handle, iface);

  int releaseInterface(int iface) => _lib.releaseInterface(_handle, iface);

  /// Control transfer IN; returns the received bytes.
  Uint8List controlIn({
    required int requestType,
    required int request,
    required int value,
    required int index,
    required int length,
    int timeoutMs = 5000,
  }) {
    final buf = calloc<Uint8>(length);
    final rc = _lib.controlTransfer(
        _handle, requestType, request, value, index, buf, length, timeoutMs);
    if (rc < 0) {
      calloc.free(buf);
      throw LibusbException('controlTransferIn', rc);
    }
    final result = buf.asTypedList(rc);
    final copy = Uint8List.fromList(result);
    calloc.free(buf);
    return copy;
  }

  /// Control transfer OUT with [data].
  int controlOut({
    required int requestType,
    required int request,
    required int value,
    required int index,
    required Uint8List data,
    int timeoutMs = 5000,
  }) {
    final buf = calloc<Uint8>(data.length);
    buf.asTypedList(data.length).setAll(0, data);
    final rc = _lib.controlTransfer(
        _handle, requestType, request, value, index, buf, data.length,
        timeoutMs);
    calloc.free(buf);
    if (rc < 0) throw LibusbException('controlTransferOut', rc);
    return rc;
  }

  /// Bulk transfer IN on [endpoint] (WebUSB endpoint number); returns
  /// received bytes. libusb wants the direction bit set on IN addresses.
  Uint8List bulkIn(int endpoint, int length, {int timeoutMs = 10000}) {
    final buf = calloc<Uint8>(length);
    final transferred = calloc<Int32>();
    final rc = _lib.bulkTransfer(
        _handle, endpoint | 0x80, buf, length, transferred, timeoutMs);
    if (rc < 0) {
      calloc.free(buf);
      calloc.free(transferred);
      throw LibusbException('bulkTransferIn', rc);
    }
    final n = transferred.value;
    final copy = Uint8List.fromList(buf.asTypedList(n));
    calloc.free(buf);
    calloc.free(transferred);
    return copy;
  }

  /// Bulk transfer OUT on [endpoint]. Generous default: WebUSB has no
  /// timeout and device-side writes (track upload) are slow — -7 means
  /// TIMEOUT here.
  int bulkOut(int endpoint, Uint8List data, {int timeoutMs = 120000}) {
    final buf = calloc<Uint8>(data.length);
    buf.asTypedList(data.length).setAll(0, data);
    final transferred = calloc<Int32>();
    final rc = _lib.bulkTransfer(
        _handle, endpoint, buf, data.length, transferred, timeoutMs);
    calloc.free(buf);
    calloc.free(transferred);
    if (rc < 0) throw LibusbException('bulkTransferOut', rc);
    return transferred.value;
  }

  String stringDescriptorAscii(int index) {
    if (index == 0) return '';
    final buf = calloc<Uint8>(256);
    final len = _lib.getStringDescriptorAscii(_handle, index, buf, 256);
    // Device-reported length can exceed the buffer (seen post -7 runs);
    // clamp to avoid reading past the calloc'd 256 bytes.
    final n = len < 0 ? 0 : (len > 256 ? 256 : len);
    final s = n == 0 ? '' : String.fromCharCodes(buf.asTypedList(n));
    calloc.free(buf);
    return s;
  }

  void close() => _lib.close(_handle);

  /// libusb_reset_device — clears device state (netmd-js finalize parity).
  int reset() => _lib.reset(_handle);

  /// Clear a halted endpoint (libusb keeps stalls sticky; WebUSB recovers
  /// on its own — a crashed run leaves the control endpoint stalled).
  int clearHalt(int endpoint) => _lib.clearHalt(_handle, endpoint);
}

class LibusbException implements Exception {
  LibusbException(this.operation, this.code);
  final String operation;
  final int code;
  @override
  String toString() => 'libusb $operation failed: $code';
}

/// libusb-1.0 function table + context.
class LibusbBindings {
  LibusbBindings._(this._lib) {
    _init = _lib.lookupFunction<_InitNative, _Init>('libusb_init');
    _exit = _lib.lookupFunction<_ExitNative, _Exit>('libusb_exit');
    _getDeviceList =
        _lib.lookupFunction<_GetDeviceListNative, _GetDeviceList>(
            'libusb_get_device_list');
    _freeDeviceList =
        _lib.lookupFunction<_FreeDeviceListNative, _FreeDeviceList>(
            'libusb_free_device_list');
    _getDeviceDescriptor = _lib
        .lookupFunction<_GetDeviceDescriptorNative, _GetDeviceDescriptor>(
            'libusb_get_device_descriptor');
    _open = _lib.lookupFunction<_OpenNative, _Open>('libusb_open');
    _close = _lib.lookupFunction<_CloseNative, _Close>('libusb_close');
    _reset = _lib.lookupFunction<_ResetNative, _Reset>('libusb_reset_device');
    _clearHalt =
        _lib.lookupFunction<_ClearHaltNative, _ClearHalt>('libusb_clear_halt');
    _getConfiguration = _lib
        .lookupFunction<_GetConfigurationNative, _GetConfiguration>(
            'libusb_get_configuration');
    _setConfiguration = _lib
        .lookupFunction<_SetConfigurationNative, _SetConfiguration>(
            'libusb_set_configuration');
    _claimInterface = _lib
        .lookupFunction<_ClaimInterfaceNative, _ClaimInterface>(
            'libusb_claim_interface');
    _releaseInterface = _lib
        .lookupFunction<_ReleaseInterfaceNative, _ReleaseInterface>(
            'libusb_release_interface');
    _controlTransfer = _lib.lookupFunction<_ControlTransferNative,
        _ControlTransfer>('libusb_control_transfer');
    _bulkTransfer =
        _lib.lookupFunction<_BulkTransferNative, _BulkTransfer>(
            'libusb_bulk_transfer');
    _getStringDescriptorAscii = _lib.lookupFunction<_GetStringAsciiNative,
        _GetStringAscii>('libusb_get_string_descriptor_ascii');
  }

  /// Opens libusb-1.0.dll (Windows), libusb-1.0.so (Linux) or dylib (macOS).
  factory LibusbBindings.open({String? explicitPath}) {
    final candidates = <String>[
      ?explicitPath,
      if (Platform.isWindows) ...[
        'libusb-1.0.dll',
        r'third_party\libusb\VS2022\MS64\dll\libusb-1.0.dll',
      ] else if (Platform.isMacOS) ...[
        'libusb-1.0.dylib',
        '/usr/local/lib/libusb-1.0.dylib',
        '/opt/homebrew/lib/libusb-1.0.dylib',
      ] else ...[
        'libusb-1.0.so',
        'libusb-1.0.so.0',
      ],
    ];
    for (final c in candidates) {
      try {
        return LibusbBindings._(DynamicLibrary.open(c));
      } on ArgumentError {
        continue;
      }
    }
    throw StateError('libusb-1.0 not found (tried: ${candidates.join(', ')})');
  }

  final DynamicLibrary _lib;

  /// Escape hatch for extra libusb symbols (diagnostics, future hotplug).
  DynamicLibrary get nativeLibrary => _lib;

  late final _Init _init;
  late final _Exit _exit;
  late final _GetDeviceList _getDeviceList;
  late final _FreeDeviceList _freeDeviceList;
  late final _GetDeviceDescriptor _getDeviceDescriptor;
  late final _Open _open;
  late final _Close _close;
  late final _Reset _reset;
  late final _ClearHalt _clearHalt;
  late final _GetConfiguration _getConfiguration;
  late final _SetConfiguration _setConfiguration;
  late final _ClaimInterface _claimInterface;
  late final _ReleaseInterface _releaseInterface;
  late final _ControlTransfer _controlTransfer;
  late final _BulkTransfer _bulkTransfer;
  late final _GetStringAscii _getStringDescriptorAscii;

  late final Pointer<Void> _ctx = () {
    final p = calloc<Pointer<Void>>();
    final rc = _init(p);
    if (rc != 0) throw LibusbException('init', rc);
    return p.value;
  }();

  void exit() => _exit(_ctx);

  int getConfiguration(Pointer<Void> handle, Pointer<Int32> out) =>
      _getConfiguration(handle, out);

  int setConfiguration(Pointer<Void> handle, int config) =>
      _setConfiguration(handle, config);

  int claimInterface(Pointer<Void> handle, int iface) =>
      _claimInterface(handle, iface);

  int clearHalt(Pointer<Void> handle, int endpoint) =>
      _clearHalt(handle, endpoint);

  int releaseInterface(Pointer<Void> handle, int iface) =>
      _releaseInterface(handle, iface);

  int controlTransfer(Pointer<Void> handle, int bmRequestType, int bRequest,
          int wValue, int wIndex, Pointer<Uint8> data, int wLength,
          int timeoutMs) =>
      _controlTransfer(
          handle, bmRequestType, bRequest, wValue, wIndex, data, wLength,
          timeoutMs);

  int bulkTransfer(Pointer<Void> handle, int endpoint, Pointer<Uint8> data,
          int length, Pointer<Int32> transferred, int timeoutMs) =>
      _bulkTransfer(handle, endpoint, data, length, transferred, timeoutMs);

  int getStringDescriptorAscii(
          Pointer<Void> handle, int index, Pointer<Uint8> buf, int len) =>
      _getStringDescriptorAscii(handle, index, buf, len);

  void close(Pointer<Void> handle) => _close(handle);

  int reset(Pointer<Void> handle) => _reset(handle);

  /// Enumerates all devices on the bus. Keep [DeviceList] alive while using
  /// the device pointers; call [free] when done.
  DeviceList getDeviceList() {
    final out = calloc<Pointer<Pointer<Void>>>();
    final count = _getDeviceList(_ctx, out);
    if (count <= 0) {
      calloc.free(out);
      return DeviceList._(this, const [], out.value);
    }
    final list = out.value;
    final devices = <Pointer<Void>>[
      for (var i = 0; i < count; i++) list[i],
    ];
    return DeviceList._(this, devices, list);
  }

  UsbDeviceDescriptor getDeviceDescriptor(Pointer<Void> device) {
    final desc = calloc<Uint8>(18);
    _getDeviceDescriptor(device, desc);
    int le(int off) => desc[off] | (desc[off + 1] << 8);
    final result = UsbDeviceDescriptor(
      bcdUsb: le(2),
      deviceClass: desc[4],
      vendorId: le(8),
      productId: le(10),
      bcdDevice: le(12),
      iManufacturer: desc[14],
      iProduct: desc[15],
      iSerialNumber: desc[16],
      numConfigurations: desc[17],
    );
    calloc.free(desc);
    return result;
  }

  UsbDeviceHandle open(Pointer<Void> device) {
    final h = calloc<Pointer<Void>>();
    final rc = _open(device, h);
    if (rc != 0) throw LibusbException('open', rc);
    return UsbDeviceHandle._(this, h.value);
  }
}

/// Owns the device-pointer array returned by [LibusbBindings.getDeviceList].
class DeviceList {
  DeviceList._(this._lib, this.devices, this._list);

  final LibusbBindings _lib;
  final List<Pointer<Void>> devices;
  final Pointer<Pointer<Void>> _list;

  void free() => _lib._freeDeviceList(_list, 1);
}
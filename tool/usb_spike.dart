// M0 spike: libusb-1.0 via dart:ffi against a NetMD device.
//
// Run with the libusb DLL reachable on PATH, e.g.:
//   $env:PATH = "$PWD\third_party\libusb\VS2022\MS64\dll;$env:PATH"
//   dart run tool/usb_spike.dart
//
// On Windows the MiniDisc must be bound to WinUSB first (Zadig/libwdi),
// otherwise libusb's winusb backend cannot see it at all.

// CLI spike tool: print() is the intended output mechanism here.
// ignore_for_file: avoid_print

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef LibusbInitNative = Int32 Function(Pointer<Pointer<Void>>);
typedef LibusbInit = int Function(Pointer<Pointer<Void>>);

typedef LibusbExitNative = Void Function(Pointer<Void>);
typedef LibusbExit = void Function(Pointer<Void>);

// libusb >= 1.0.28: returns the device count (ssize_t); the list is
// written to the second out-param (libusb_device ***).
typedef LibusbGetDeviceListNative = IntPtr Function(
    Pointer<Void>, Pointer<Pointer<Pointer<Void>>>);
typedef LibusbGetDeviceList = int Function(
    Pointer<Void>, Pointer<Pointer<Pointer<Void>>>);

typedef LibusbFreeDeviceListNative = Void Function(
    Pointer<Pointer<Void>>, Int32);
typedef LibusbFreeDeviceList = void Function(
    Pointer<Pointer<Void>>, int);

typedef LibusbGetDeviceDescriptorNative = IntPtr Function(
    Pointer<Void>, Pointer<Uint8>);
typedef LibusbGetDeviceDescriptor = int Function(
    Pointer<Void>, Pointer<Uint8>);

typedef LibusbOpenNative = Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>);
typedef LibusbOpen = int Function(Pointer<Void>, Pointer<Pointer<Void>>);

typedef LibusbCloseNative = Void Function(Pointer<Void>);
typedef LibusbClose = void Function(Pointer<Void>);

typedef LibusbGetConfigurationNative = Int32 Function(
    Pointer<Void>, Pointer<Int32>);
typedef LibusbGetConfiguration = int Function(
    Pointer<Void>, Pointer<Int32>);

typedef LibusbSetConfigurationNative = Int32 Function(Pointer<Void>, Int32);
typedef LibusbSetConfiguration = int Function(Pointer<Void>, int);

typedef LibusbClaimInterfaceNative = Int32 Function(Pointer<Void>, Int32);
typedef LibusbClaimInterface = int Function(Pointer<Void>, int);

typedef LibusbGetStringDescriptorAsciiNative = IntPtr Function(
    Pointer<Void>, Uint8, Pointer<Uint8>, Int32);
typedef LibusbGetStringDescriptorAscii = int Function(
    Pointer<Void>, int, Pointer<Uint8>, int);

typedef LibusbBulkTransferNative = Int32 Function(
    Pointer<Void>, Uint8, Pointer<Uint8>, Int32, Pointer<Int32>, Uint32);
typedef LibusbBulkTransfer = int Function(
    Pointer<Void>, int, Pointer<Uint8>, int, Pointer<Int32>, int);

final DynSymbolCache cache = DynSymbolCache._();

class DynSymbolCache {
  DynSymbolCache._() {
    final lib = _openLibusb();
    libusbInit = lib.lookupFunction<LibusbInitNative, LibusbInit>('libusb_init');
    libusbExit = lib.lookupFunction<LibusbExitNative, LibusbExit>('libusb_exit');
    libusbGetDeviceList =
        lib.lookupFunction<LibusbGetDeviceListNative, LibusbGetDeviceList>(
            'libusb_get_device_list');
    libusbFreeDeviceList =
        lib.lookupFunction<LibusbFreeDeviceListNative, LibusbFreeDeviceList>(
            'libusb_free_device_list');
    libusbGetDeviceDescriptor = lib
        .lookupFunction<LibusbGetDeviceDescriptorNative, LibusbGetDeviceDescriptor>(
            'libusb_get_device_descriptor');
    libusbOpen =
        lib.lookupFunction<LibusbOpenNative, LibusbOpen>('libusb_open');
    libusbClose =
        lib.lookupFunction<LibusbCloseNative, LibusbClose>('libusb_close');
    libusbGetConfiguration = lib.lookupFunction<
        LibusbGetConfigurationNative, LibusbGetConfiguration>(
        'libusb_get_configuration');
    libusbSetConfiguration = lib.lookupFunction<
        LibusbSetConfigurationNative, LibusbSetConfiguration>(
        'libusb_set_configuration');
    libusbClaimInterface = lib.lookupFunction<
        LibusbClaimInterfaceNative, LibusbClaimInterface>(
        'libusb_claim_interface');
    libusbGetStringDescriptorAscii = lib.lookupFunction<
        LibusbGetStringDescriptorAsciiNative, LibusbGetStringDescriptorAscii>(
        'libusb_get_string_descriptor_ascii');
    libusbBulkTransfer = lib.lookupFunction<
        LibusbBulkTransferNative, LibusbBulkTransfer>('libusb_bulk_transfer');
  }

  DynamicLibrary _openLibusb() {
    const candidates = [
      'libusb-1.0.dll',
      r'.\third_party\libusb\VS2022\MS64\dll\libusb-1.0.dll',
    ];
    for (final c in candidates) {
      try {
        return DynamicLibrary.open(c);
      } on ArgumentError {
        continue;
      }
    }
    stderr.writeln('libusb-1.0.dll not found (tried: ${candidates.join(', ')})');
    exit(2);
  }

  late final LibusbInit libusbInit;
  late final LibusbExit libusbExit;
  late final LibusbGetDeviceList libusbGetDeviceList;
  late final LibusbFreeDeviceList libusbFreeDeviceList;
  late final LibusbGetDeviceDescriptor libusbGetDeviceDescriptor;
  late final LibusbOpen libusbOpen;
  late final LibusbClose libusbClose;
  late final LibusbGetConfiguration libusbGetConfiguration;
  late final LibusbSetConfiguration libusbSetConfiguration;
  late final LibusbClaimInterface libusbClaimInterface;
  late final LibusbGetStringDescriptorAscii libusbGetStringDescriptorAscii;
  late final LibusbBulkTransfer libusbBulkTransfer;
}

const kNetMdVendorId = 0x054c;
const kNetMdProductId = 0x00ca; // Sony MZ-NE410/NF520D

// libusb_device_descriptor offsets (18 bytes total).
const _kDescVendor = 8;
const _kDescProduct = 10;
const _kDescProductStringIndex = 15;

void main(List<String> args) {
  final c = cache;
  final ctxPtr = calloc<Pointer<Void>>();
  final rc = c.libusbInit(ctxPtr);
  if (rc != 0) {
    stderr.writeln('libusb_init failed: $rc');
    exit(rc);
  }
  final ctx = ctxPtr.value;
  print('libusb_init ok (ctx@${ctx.address})');

  final listOut = calloc<Pointer<Pointer<Void>>>();
  final count = c.libusbGetDeviceList(ctx, listOut);
  if (count <= 0) {
    stderr.writeln('libusb_get_device_list failed: $count');
    c.libusbExit(ctx);
    exit(1);
  }
  final list = listOut.value;
  print('libusb sees $count device(s):');

  Pointer<Void>? targetDev;
  Pointer<Uint8>? targetDesc;

  for (var i = 0; i < count; i++) {
    final dev = list[i];
    final desc = calloc<Uint8>(18);
    c.libusbGetDeviceDescriptor(dev, desc);
    final vid = desc[_kDescVendor] | (desc[_kDescVendor + 1] << 8);
    final pid = desc[_kDescProduct] | (desc[_kDescProduct + 1] << 8);
    final marker = (vid == kNetMdVendorId && pid == kNetMdProductId) ? '  <-- NetMD' : '';
    print('  ${vid.toRadixString(16).padLeft(4, '0')}:${pid.toRadixString(16).padLeft(4, '0')}$marker');
    if (vid == kNetMdVendorId && pid == kNetMdProductId) {
      targetDev = dev;
      targetDesc = desc;
    } else {
      calloc.free(desc);
    }
  }

  if (targetDev == null) {
    print('\nNo Sony MZ-NE410/NF520D visible to libusb.');
    print('On Windows: bind the device to WinUSB with Zadig (libwdi), then re-run.');
    c.libusbFreeDeviceList(list, 1);
    c.libusbExit(ctx);
    exit(1);
  }

  final iProduct = targetDesc![_kDescProductStringIndex];

  final handlePtr = calloc<Pointer<Void>>();
  var rcOpen = c.libusbOpen(targetDev, handlePtr);
  if (rcOpen != 0) {
    stderr.writeln('libusb_open failed: $rcOpen');
    exit(rcOpen);
  }
  final handle = handlePtr.value;

  final cfgPtr = calloc<Int32>();
  var rcGetCfg = c.libusbGetConfiguration(handle, cfgPtr);
  var cfg = cfgPtr.value;
  print('\nOpened target device (libusb_open=$rcOpen).');
  print('  Current configuration: $cfg (libusb_get_configuration=$rcGetCfg)');

  if (cfg == 0) {
    rcGetCfg = c.libusbSetConfiguration(handle, 1);
    print('  libusb_set_configuration(1): $rcGetCfg');
    c.libusbGetConfiguration(handle, cfgPtr);
    cfg = cfgPtr.value;
    print('  Configuration now: $cfg');
  }

  final rcClaim = c.libusbClaimInterface(handle, 0);
  print('  libusb_claim_interface(0): $rcClaim');

  if (iProduct != 0) {
    final buf = calloc<Uint8>(256);
    final len = c.libusbGetStringDescriptorAscii(handle, iProduct, buf, 256);
    final name = len > 0 ? String.fromCharCodes(buf.asTypedList(len)) : '<none>';
    print('  USB product string: "$name"');
    calloc.free(buf);
  }

  // Minimal bulk sanity check: NetMD uses bulk-out 0x02 / bulk-in 0x01.
  final data = calloc<Uint8>(4);
  final transferred = calloc<Int32>();
  final rcBulk = c.libusbBulkTransfer(handle, 0x02, data, 4, transferred, 1000);
  print('  libusb_bulk_transfer(out ep 0x02, 4 bytes): rc=$rcBulk '
      'transferred=${transferred.value}');

  c.libusbClose(handle);
  c.libusbFreeDeviceList(list, 1);
  c.libusbExit(ctx);
  print('\nSpike OK');
}
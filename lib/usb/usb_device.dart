// NetMD device identification + libusb-backed device discovery.
// Device table ported from netmd-js DevicesIds.

import 'dart:ffi';

import 'libusb_bindings.dart';

class NetMdDeviceId {
  const NetMdDeviceId(this.vendorId, this.productId, this.name,
      {this.nativeMonoUpload = false});
  final int vendorId;
  final int productId;
  final String name;
  final bool nativeMonoUpload;
}

// portnetmd-js DevicesIds (netmd.js)
const List<NetMdDeviceId> kNetMdDeviceIds = [
  NetMdDeviceId(0x04dd, 0x7202, 'Sharp IM-MT899H'),
  NetMdDeviceId(0x04dd, 0x9013, 'Sharp IM-DR400'),
  NetMdDeviceId(0x04dd, 0x9014, 'Sharp IM-DR80', nativeMonoUpload: true),
  NetMdDeviceId(0x054c, 0x0034, 'Sony PCLK-XX'),
  NetMdDeviceId(0x054c, 0x0036, 'Sony'),
  NetMdDeviceId(0x054c, 0x0075, 'Sony MZ-N1'),
  NetMdDeviceId(0x054c, 0x007c, 'Sony'),
  NetMdDeviceId(0x054c, 0x0080, 'Sony LAM-1'),
  NetMdDeviceId(0x054c, 0x0081, 'Sony MDS-JB980/MDS-NT1/MDS-JE780',
      nativeMonoUpload: true),
  NetMdDeviceId(0x054c, 0x0084, 'Sony MZ-N505'),
  NetMdDeviceId(0x054c, 0x0085, 'Sony MZ-S1'),
  NetMdDeviceId(0x054c, 0x0086, 'Sony MZ-N707'),
  NetMdDeviceId(0x054c, 0x008e, 'Sony CMT-C7NT'),
  NetMdDeviceId(0x054c, 0x0097, 'Sony PCGA-MDN1'),
  NetMdDeviceId(0x054c, 0x00ad, 'Sony CMT-L7HD'),
  NetMdDeviceId(0x054c, 0x00c6, 'Sony MZ-N10'),
  NetMdDeviceId(0x054c, 0x00c7, 'Sony MZ-N910'),
  NetMdDeviceId(0x054c, 0x00c8, 'Sony MZ-N710/NF810'),
  NetMdDeviceId(0x054c, 0x00c9, 'Sony MZ-N510/N610'),
  NetMdDeviceId(0x054c, 0x00ca, 'Sony MZ-NE410/NF520D'),
  NetMdDeviceId(0x054c, 0x00e7, 'Sony CMT-M333NT/M373NT'),
  NetMdDeviceId(0x054c, 0x00eb, 'Sony MZ-NE810/NE910'),
  NetMdDeviceId(0x054c, 0x0101, 'Sony LAM'),
  NetMdDeviceId(0x054c, 0x0113, 'Aiwa AM-NX1'),
  NetMdDeviceId(0x054c, 0x013f, 'Sony MDS-S500'),
  NetMdDeviceId(0x054c, 0x014c, 'Aiwa AM-NX9'),
  NetMdDeviceId(0x054c, 0x017e, 'Sony MZ-NH1'),
  NetMdDeviceId(0x054c, 0x0180, 'Sony MZ-NH3D'),
  NetMdDeviceId(0x054c, 0x0182, 'Sony MZ-NH900'),
  NetMdDeviceId(0x054c, 0x0184, 'Sony MZ-NH700/NH800'),
  NetMdDeviceId(0x054c, 0x0186, 'Sony MZ-NH600'),
  NetMdDeviceId(0x054c, 0x0187, 'Sony MZ-NH600D'),
  NetMdDeviceId(0x054c, 0x0188, 'Sony MZ-N920'),
  NetMdDeviceId(0x054c, 0x018a, 'Sony LAM-3'),
  NetMdDeviceId(0x054c, 0x01e9, 'Sony MZ-DH10P'),
  NetMdDeviceId(0x054c, 0x0219, 'Sony MZ-RH10'),
  NetMdDeviceId(0x054c, 0x021b, 'Sony MZ-RH710/MZ-RH910'),
  NetMdDeviceId(0x054c, 0x021d, 'Sony CMT-AH10'),
  NetMdDeviceId(0x054c, 0x022c, 'Sony CMT-AH10'),
  NetMdDeviceId(0x054c, 0x023c, 'Sony DS-HMD1'),
  NetMdDeviceId(0x054c, 0x0286, 'Sony MZ-RH1'),
  NetMdDeviceId(0x054c, 0x011a, 'Sony CMT-SE7'),
  NetMdDeviceId(0x054c, 0x0148, 'Sony MDS-A1'),
  NetMdDeviceId(0x0b28, 0x1004, 'Kenwood MDX-J9'),
  NetMdDeviceId(0x04da, 0x23b3, 'Panasonic SJ-MR250', nativeMonoUpload: true),
  NetMdDeviceId(0x04da, 0x23b6, 'Panasonic SJ-MR270', nativeMonoUpload: true),
  NetMdDeviceId(0x0411, 0x0083, 'Buffalo MD-HUSB'),
];

NetMdDeviceId? lookupNetMdDeviceId(int vendorId, int productId) {
  for (final d in kNetMdDeviceIds) {
    if (d.vendorId == vendorId && d.productId == productId) return d;
  }
  return null;
}

/// A discovered NetMD-family device (libusb pointer + descriptors).
class NetMdUsbDevice {
  NetMdUsbDevice._(this.device, this.descriptor);

  final Pointer<Void> device;
  final UsbDeviceDescriptor descriptor;
  String productName = '';
  String manufacturerName = '';

  int get vendorId => descriptor.vendorId;
  int get productId => descriptor.productId;

  NetMdDeviceId? get deviceId => lookupNetMdDeviceId(vendorId, productId);

  @override
  String toString() => '$vendorId:$productId ${deviceId?.name ?? productName}';
}

/// Enumerates NetMD devices via libusb. Mirrors netmd-js openNewDevice:
/// filters by the device table and (in the web app) prompts the user;
/// natively we take the first match.
class UsbManager {
  UsbManager({String? libusbPath})
      : _lib = LibusbBindings.open(explicitPath: libusbPath) {
    _refresh();
  }

  final LibusbBindings _lib;
  DeviceList? _list;
  List<NetMdUsbDevice> _devices = [];

  void _refresh() {
    _list?.free();
    _list = _lib.getDeviceList();
    final found = <NetMdUsbDevice>[];
    for (final dev in _list!.devices) {
      final desc = _lib.getDeviceDescriptor(dev);
      if (lookupNetMdDeviceId(desc.vendorId, desc.productId) == null) {
        continue;
      }
      final d = NetMdUsbDevice._(dev, desc);
      try {
        final h = _lib.open(dev);
        d.manufacturerName = h.stringDescriptorAscii(desc.iManufacturer);
        d.productName = h.stringDescriptorAscii(desc.iProduct);
        h.close();
      } catch (_) {
        // Strings are cosmetic; keep the device.
      }
      found.add(d);
    }
    _devices = found;
  }

  List<NetMdUsbDevice> get devices => List.unmodifiable(_devices);

  /// First NetMD device, or null (web app: requestDevice cancel / none).
  NetMdUsbDevice? get firstNetMdDevice => _devices.isEmpty ? null : _devices.first;

  /// Opens a discovered device handle (caller manages configuration/claim).
  UsbDeviceHandle openDevice(NetMdUsbDevice d) => _lib.open(d.device);

  void dispose() {
    _list?.free();
    _list = null;
    _lib.exit();
  }
}
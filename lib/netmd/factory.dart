// Port of netmd-js factory/netmd-factory-interface.js +
// netmd-factory-commands.js: the factory command set (control 0xFF) for
// RAM/EEPROM/disc-cache access, patch slots, UTOC sectors, device codes.

import 'dart:typed_data';

import 'des.dart';
import 'enums.dart';
import 'query_format.dart';
import 'transport.dart';
import 'utils.dart';

enum MemoryType {
  mapped(0),
  eeprom2(2),
  eeprom3(3);
  const MemoryType(this.value);
  final int value;
}

enum MemoryOpenType {
  close(0),
  read(1),
  write(2),
  readWrite(3);
  const MemoryOpenType(this.value);
  final int value;
}

enum DisplayMode {
  defaultMode(0),
  override(1);
  const DisplayMode(this.value);
  final int value;
}

class PatchPeripheralBase {
  static const netmd = 58728448; // 0x3800000
  static const himd = 58736640; // 0x3802000
}

/// netmd-js calculateChecksum: 16-bit CCITT-ish over bytes (or 16-bit LE
/// words when [as16Bit]), with seed.
int calculateChecksum(Uint8List data, {bool as16Bit = false, int seed = 0}) {
  var crc = seed;
  final temp = <int>[];
  if (as16Bit) {
    for (var i = 0; i + 1 < data.length; i += 2) {
      temp.add((data[2 * i + 1] << 8) | data[2 * i]);
    }
  } else {
    temp.addAll(data);
  }
  var t = temp.length;
  for (final e in temp) {
    t = (t & 0xffff0000) | e;
    crc ^= t;
    for (var i = 0; i < 16; i++) {
      final ts = crc & 0x8000;
      crc = (crc << 1) & 0xffff0000 | ((crc << 1) & 0xffff);
      crc &= 0xffffffff;
      if (ts != 0) crc ^= 0x1021;
    }
  }
  crc &= 0xffff;
  return crc;
}

int calculateEEPROMChecksum(Uint8List data, {bool isHiMD = false}) =>
    calculateChecksum(data, as16Bit: true, seed: isHiMD ? 0xA596 : 0);

/// netmd-js encryptDataForFactoryTransfer: DES-ECB (factory key) PKCS7,
/// then the last 8 bytes are dropped (crypto-js quirk).
Uint8List encryptDataForFactoryTransfer(Uint8List plaintext) {
  const factoryKey = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77];
  final ct = desEcb(Uint8List.fromList(factoryKey), plaintext,
      forEncryption: true);
  return ct.sublist(0, ct.length - 8);
}

/// netmd-js decryptDataFromFactoryTransfer: full-block DES-ECB decrypt
/// (sigBytes override = ciphertext length → padding kept verbatim).
Uint8List decryptDataFromFactoryTransfer(Uint8List ciphertext) {
  const factoryKey = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77];
  return desEcb(Uint8List.fromList(factoryKey), ciphertext,
      forEncryption: false, pkcs7: false);
}

class DeviceCode {
  const DeviceCode({
    required this.chipType,
    required this.hwid,
    required this.subversion,
    required this.version,
  });
  final int chipType;
  final int hwid;
  final int subversion;

  /// BCD-decoded firmware version (e.g. 1600 → "1.6").
  final int version;
}

/// netmd-js getDescriptiveDeviceCode: 'S1.600' / 'R1.400' / 'Hx1.090'…
String getDescriptiveDeviceCode(DeviceCode input) {
  String code;
  switch (input.chipType) {
    case 0x20:
      code = 'R'; // Type-R
    case 0x21:
      code = 'S'; // Type-S
    case 0x23:
      code = 'Hp'; // DH10P
    case 0x22:
      code = 'Hn'; // MZ-NH*
    case 0x24:
      code = 'Hr'; // MZ-RH*
    case 0x25:
      code = 'Hx'; // MZ-RH1
    default:
      code = '${input.chipType}?';
  }
  final versionStr = input.version.toString();
  final maj = versionStr[0];
  final min = versionStr.length > 1 ? versionStr[1] : '';
  code += '$maj.$min'
      '${input.subversion.toRadixString(16).toUpperCase().padLeft(2, '0')}';
  return code;
}

class NetMDFactoryInterface {
  NetMDFactoryInterface(this.netMd);

  final NetMdTransport netMd;

  static const int maxInterimReadAttempts = 4;
  static const int interimResponseRetryIntervalInMs = 100;

  Future<void> sendCommand(Uint8List query, {bool test = false}) async {
    final statusByte =
        test ? Status.specificInquiry.value : Status.control.value;
    await netMd.sendCommand(
        concatUint8Lists([Uint8List.fromList([statusByte]), query]),
        factory: true);
  }

  Future<Uint8List> readReply({bool acceptInterim = false}) async {
    var currentAttempt = 0;
    Uint8List data = Uint8List(0);
    while (currentAttempt < maxInterimReadAttempts) {
      data = await netMd.readReply(factory: true);
      final status = data[0];
      if (status == Status.notImplemented.value) {
        throw NetMDNotImplemented('Not implemented');
      }
      if (status == Status.rejected.value) {
        throw NetMDRejected(
            'Rejected - ${data.map((n) => n.toRadixString(16).padLeft(2, '0')).join()}');
      }
      if (status == Status.interim.value && !acceptInterim) {
        await sleepMs(interimResponseRetryIntervalInMs *
            ((1 << currentAttempt) - 1));
        currentAttempt += 1;
        continue; // Retry
      }
      break; // Success!
    }
    if (currentAttempt >= maxInterimReadAttempts) {
      throw NetMDRejected(
          'Max attempts read attempts for interim status reached');
    }
    return Uint8List.sublistView(data, 1);
  }

  Future<Uint8List> sendQuery(Uint8List query,
      {bool test = false, bool acceptInterim = false}) async {
    await sendCommand(query, test: test);
    return readReply(acceptInterim: acceptInterim);
  }

  /// auth: '1801 ff0e 4e6574204d442057616c6b6d616e' ("Net MD Walkman").
  Future<void> auth() =>
      sendQuery(formatQuery('1801 ff0e 4e6574204d442057616c6b6d616e'));

  Future<void> changeMemoryState(int address, int length, int type, int state,
      [bool encrypted = false]) async {
    await sendQuery(formatQuery('1820 ff %b %<d %b %b %b',
        [type, address, length, state, encrypted ? 0x1 : 0x0]));
  }

  Future<Uint8List> read(int address, int length, int type) async {
    final reply = await sendQuery(
        formatQuery('1821 ff %b %<d %b', [type, address, length]));
    final res = scanQuery(reply, '1821 00 %? %?%?%?%? %? %?%? %*');
    final arr = Uint8List.fromList(res[0] as Uint8List);
    return Uint8List.sublistView(arr, 0, arr.length - 2);
  }

  Future<void> write(int address, Uint8List data, int type) async {
    final query = formatQuery('1822 ff %b %<d %b 0000 %* %<w',
        [type, address, data.length, data, calculateChecksum(data)]);
    await sendQuery(query);
  }

  Future<Uint8List> readMetadataPeripheral(
      int sector, int offset, int length) async {
    final reply =
        await sendQuery(formatQuery('1824 ff %<w %<w %b', [sector, offset, length]));
    final res = scanQuery(reply, '1824 00 %?%?%?%? %b %*');
    return res[1] as Uint8List;
  }

  Future<void> writeMetadataPeripheral(int sector, int offset, Uint8List data) async {
    await sendQuery(
        formatQuery('1825 ff %<w %<w %z', [sector, offset, data]));
  }

  Future<void> setDisplayMode(int mode) =>
      sendQuery(formatQuery('1851 ff %b', [mode]));

  Future<void> setDisplayOverride(Uint8List text, {bool blink = false}) async {
    assert(text.length < 10, 'The Uint8Array provided has to be at most 9 bytes long');
    final fullArray = concatUint8Lists([text, Uint8List(10 - text.length)]);
    final query = formatQuery('1852 ff %b %b 00 %*',
        [0 /* Buffer index. Currently unknown. */, blink ? 0x1 : 0x0, fullArray]);
    await sendQuery(query);
  }

  Future<int> getDeviceVersion() async {
    final reply = await sendQuery(formatQuery('1813 ff'));
    final result = scanQuery(reply, '1813 00 00 %B');
    return result[0] as int;
  }

  Future<DeviceCode> getDeviceCode() async {
    final reply = await sendQuery(formatQuery('1812 ff'));
    final result = scanQuery(reply, '1812 00 %b %b %b %B');
    return DeviceCode(
      chipType: result[0] as int,
      hwid: result[1] as int,
      subversion: result[2] as int,
      version: result[3] as int, // BCD
    );
  }
}

// --- factory commands (netmd-factory-commands.js) -------------------------

Future<Uint8List> cleanRead(
  NetMDFactoryInterface factoryInterface,
  int address,
  int length,
  int type, {
  bool encrypted = false,
  bool autoDecrypt = true,
}) async {
  await factoryInterface.changeMemoryState(
      address, length, type, MemoryOpenType.read.value, encrypted);
  var resp = await factoryInterface.read(address, length, type);
  await factoryInterface.changeMemoryState(
      address, length, type, MemoryOpenType.close.value, encrypted);
  if (encrypted && autoDecrypt) {
    resp = decryptDataFromFactoryTransfer(resp);
  }
  return resp;
}

Future<void> cleanWrite(
  NetMDFactoryInterface factoryInterface,
  int address,
  Uint8List data,
  int type, {
  bool encrypted = false,
  bool autoEncrypt = true,
}) async {
  if (encrypted && autoEncrypt) {
    data = encryptDataForFactoryTransfer(data);
  }
  await factoryInterface.changeMemoryState(
      address, data.length, type, MemoryOpenType.write.value, encrypted);
  await factoryInterface.write(address, data, type);
  await factoryInterface.changeMemoryState(
      address, data.length, type, MemoryOpenType.close.value, encrypted);
}

/// netmd-js writeOfAnyLength: 16-byte chunks.
Future<void> writeOfAnyLength(
  NetMDFactoryInterface factoryInterface,
  int address,
  Uint8List data,
  int type, {
  bool encrypted = false,
}) async {
  const size = 0x10;
  final arr = <int>[...data];
  var i = 0;
  while (arr.isNotEmpty) {
    final end = size < arr.length ? size : arr.length;
    final chunk = Uint8List.fromList(arr.sublist(0, end));
    arr.removeRange(0, chunk.length);
    await cleanWrite(factoryInterface, address + i++ * size, chunk, type,
        encrypted: encrypted);
  }
}

class PatchInfo {
  const PatchInfo({required this.address, required this.data});
  final int address;
  final Uint8List data;
}

Future<PatchInfo> readPatch(
  NetMDFactoryInterface factoryInterface,
  int patchNumber, {
  int peripheralBase = PatchPeripheralBase.netmd,
}) async {
  final base = peripheralBase + patchNumber * 0x10;
  final addrResp =
      await cleanRead(factoryInterface, base + 4, 4, MemoryType.mapped.value);
  final address =
      scanQuery(addrResp, '%<d')[0] as int;
  final data =
      await cleanRead(factoryInterface, base + 8, 4, MemoryType.mapped.value);
  return PatchInfo(address: address, data: data);
}

/// netmd-js patch (Sir68k's method): program a 4-byte value at [address]
/// through patch slot [patchNumber].
Future<void> patch(
  NetMDFactoryInterface factoryInterface,
  int address,
  Uint8List value,
  int patchNumber,
  int totalPatches, {
  int peripheralBase = PatchPeripheralBase.netmd,
}) async {
  assert(value.length == 4);
  final base = peripheralBase + patchNumber * 0x10;
  final control = peripheralBase + totalPatches * 0x10;
  // Write 5, 12 to main control.
  await cleanWrite(
      factoryInterface, control, Uint8List.fromList([5]), MemoryType.mapped.value);
  await cleanWrite(
      factoryInterface, control, Uint8List.fromList([12]), MemoryType.mapped.value);
  var patchControl = await cleanRead(
      factoryInterface, base, 4, MemoryType.mapped.value);
  patchControl[0] = (patchControl[0] & 0xfe) >>> 0;
  await cleanWrite(
      factoryInterface, base, patchControl, MemoryType.mapped.value);
  patchControl =
      await cleanRead(factoryInterface, base, 4, MemoryType.mapped.value);
  // AND 0xFD with patch control.
  patchControl[0] = (patchControl[0] & 0xfd) >>> 0;
  await cleanWrite(
      factoryInterface, base, patchControl, MemoryType.mapped.value);
  // Write patch ADDRESS.
  await cleanWrite(factoryInterface, base + 4,
      Uint8List.fromList(formatQuery('%<d', [address])),
      MemoryType.mapped.value);
  // Write patch VALUE.
  await cleanWrite(
      factoryInterface, base + 8, value, MemoryType.mapped.value);
  patchControl =
      await cleanRead(factoryInterface, base, 4, MemoryType.mapped.value);
  // OR 1 with patch control.
  patchControl[0] = (patchControl[0] | 1) >>> 0;
  await cleanWrite(
      factoryInterface, base, patchControl, MemoryType.mapped.value);
  // write 5, 9 to main control.
  await cleanWrite(
      factoryInterface, control, Uint8List.fromList([5]), MemoryType.mapped.value);
  await cleanWrite(
      factoryInterface, control, Uint8List.fromList([9]), MemoryType.mapped.value);
}

Future<void> unpatch(
  NetMDFactoryInterface factoryInterface,
  int patchNumber,
  int totalPatches, {
  int peripheralBase = PatchPeripheralBase.netmd,
}) async {
  final base = peripheralBase + patchNumber * 0x10;
  final control = peripheralBase + totalPatches * 0x10;
  await cleanWrite(
      factoryInterface, control, Uint8List.fromList([5]), MemoryType.mapped.value);
  await cleanWrite(
      factoryInterface, control, Uint8List.fromList([12]), MemoryType.mapped.value);
  var patchControl = await cleanRead(
      factoryInterface, base, 4, MemoryType.mapped.value);
  patchControl[0] = (patchControl[0] & 0xfe) >>> 0;
  await cleanWrite(
      factoryInterface, base, patchControl, MemoryType.mapped.value);
  await cleanWrite(
      factoryInterface, control, Uint8List.fromList([5]), MemoryType.mapped.value);
  await cleanWrite(
      factoryInterface, control, Uint8List.fromList([9]), MemoryType.mapped.value);
}

/// netmd-js readUTOCSector: 147 × 16-byte metadata-peripheral reads = 2352.
Future<Uint8List> readUTOCSector(NetMDFactoryInterface factoryInterface, int sector) async {
  const size = 0x10;
  final parts = <Uint8List>[];
  for (var i = 0; i < 147; i++) {
    parts.add(await factoryInterface.readMetadataPeripheral(sector, i * size, size));
  }
  return concatUint8Lists(parts);
}

Future<void> writeUTOCSector(
    NetMDFactoryInterface factoryInterface, int sector, Uint8List data) async {
  const size = 0x10;
  assert(data.length == 2352, 'The data provided is not a valid TOC Sector');
  final arr = <int>[...data];
  var i = 0;
  while (arr.isNotEmpty) {
    final chunk = Uint8List.fromList(arr.sublist(0, size));
    arr.removeRange(0, chunk.length);
    await factoryInterface.writeMetadataPeripheral(sector, size * i++, chunk);
  }
}

Future<void> display(NetMDFactoryInterface factoryInterface, String text,
    {bool blink = false}) async {
  await factoryInterface.setDisplayMode(DisplayMode.override.value);
  await factoryInterface.setDisplayOverride(
      Uint8List.fromList(text.codeUnits), blink: blink);
}
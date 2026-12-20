// Port of netmd-tocmanip (toc.js, toc-functions.js, signatures.js): UTOC
// sector parsing, track fragment/title/timestamp maps, track info helpers.

import 'dart:convert';
import 'dart:typed_data';

import 'sjis.dart';
import 'utils.dart';

const ownSignature = 0x8ca2;

const Map<int, String> signatures = {
  // Sony
  0x120: 'Sony MZ-N505/MZ-N707/MZ-N1/MZ-R910',
  0x121: 'Sony MZ-N510/MZ-N520/MZ-NE410/MZ-N910/MZ-N920/MZ-N710/MZ-N10 / Aiwa AM-NX9',
  0x124: 'Sony MZ-R3 / Sony MZ-RH10',
  0x122: 'Sony MZ-NH1/MZ-NH700/MZ-NH900',
  0x125: 'Sony MZ-RH1',
  0x126: 'Sony MZ-R30',
  0x127: 'Sony MZ-R50',
  0x129: 'Sony MZ-R55',
  0x12B: 'Sony MZ-R90',
  0x12C: 'Sony MZ-R900/MZ-R700/MZ-R501',
  0x12F: 'Sony MZ-R410/MZ-R909/MZ-B100',
  0x136: 'Sony PMC-MD55',
  0x13D: 'Sony LAM-Z03',
  0x144: 'Sony MDS-303',
  0x145: 'Sony MDS-503',
  0x146: 'Sony MDS-JE500/MDS-JE510',
  0x147: 'Sony MDS-B5',
  0x14A: 'Sony MDS-JE520',
  0x14C: 'Sony MDS-W1',
  0x14D: 'Sony MDS-JB920/MDS-JB730/MDS-JE530/MDS-JE330/MDS-JE440',
  0x154: 'Sony MDS-JB940/MDS-S50/DMC-MD595/MDS-PC3',
  0x157: 'Sony MDS-NT1',
  0x158: 'Sony MMD-JE480',
  0x159: 'Sony MDS-S500',
  0x17E: 'Sony MDS-E10/MDS-E12',
  // Panasonic
  0x305: 'Panasonic SJ-MR100',
  0x307: 'Panasonic SJ-MR220',
  0x308: 'Panasonic SJ-MR250',
  0x30A: 'Panasonic SJ-MR270',
  // Sharp
  0xA11: 'Sharp MD-MS701',
  0xA23: 'Sharp MD-F250',
  // Teac/Tascam
  0x1209: 'Tascam MD-CD1mkII',
  0xA26: 'Tascam MD-CD1mkIII',
  0xD0A: 'Aiwa AM-F70',
  ownSignature: 'TOCManip',
};

class ModeFlag {
  static const fEmphasis = 1;
  static const fStereo = 2;
  static const fSpMode = 4;
  static const fCodecmodeReserved = 8;
  static const fAudio = 16;
  static const fScmsDigCopy = 32;
  static const fScmsUnrestricted = 64;
  static const fWritable = 128;
}

class DiscAddress {
  const DiscAddress(this.cluster, this.sector, this.group);
  final int cluster;
  final int sector;
  final int group;

  @override
  String toString() =>
      '${cluster.toString().padLeft(4, '0')}.'
      '${sector.toRadixString(16).padLeft(2, '0')}';
}

DiscAddress createDiscAddress(List<int> bytes) => DiscAddress(
      (bytes[0] << 6) | (bytes[1] >> 2),
      ((bytes[1] & 3) << 4) | (bytes[2] >> 4),
      bytes[2] & 15,
    );

int discAddressToLogical(DiscAddress address) =>
    address.sector + (address.cluster * 32);

DiscAddress logicalToDiscAddress(int logical) => DiscAddress(
    logical ~/ 32, logical % 32, 0);

Uint8List discAddressToBytes(DiscAddress addr) => Uint8List.fromList([
      addr.cluster >> 6,
      ((addr.cluster & 0x3f) << 2) | ((addr.sector & 0x30) >> 4),
      ((addr.sector & 0x0f) << 4) | addr.group,
    ]);

class TocFragment {
  TocFragment({
    required this.start,
    required this.mode,
    required this.end,
    required this.link,
  });
  final DiscAddress start;
  int mode;
  final DiscAddress end;
  int link;
}

class TitleCell {
  TitleCell({required this.title, required this.link});
  final Uint8List title;
  int link;
}

class Timestamp {
  Timestamp({
    required this.year,
    required this.month,
    required this.day,
    required this.hour,
    required this.minute,
    required this.second,
    required this.signature,
  });
  final int year;
  final int month;
  final int day;
  final int hour;
  final int minute;
  final int second;
  final int signature;
}

class Toc {
  Toc();
  final List<int> sectorsGiven = [];
  Uint8List sec0padding = Uint8List(0);
  int deviceSignature = 0;
  int discNonEmpty = 0;
  int nTracks = 0;
  Uint8List sec0apadding = Uint8List(0);
  int nextFreeTrackSlot = 0;
  List<int> trackMap = List.filled(256, 0);
  List<TocFragment> trackFragmentList = List.filled(256, TocFragment(
      start: const DiscAddress(0, 0, 0),
      mode: 0,
      end: const DiscAddress(0, 0, 0),
      link: 0));
  Uint8List sec1padding = Uint8List(0);
  int nextFreeTitleSlot = 0;
  List<int> titleMap = List.filled(256, 0);
  List<TitleCell> titleCellList = List.filled(256,
      TitleCell(title: Uint8List(7), link: 0));
  Uint8List sec2padding = Uint8List(0);
  int nextFreeTimestampSlot = 0;
  List<int> timestampMap = List.filled(256, 0);
  List<Timestamp> timestampList = List.filled(256,
      Timestamp(
          year: 0, month: 0, day: 0, hour: 0, minute: 0, second: 0, signature: 0));
  Uint8List sec3padding = Uint8List(0);
  int nextFreeFullWidthTitleSlot = 0;
  List<int> fullWidthTitleMap = List.filled(256, 0);
  List<TitleCell> fullWidthTitleCellList = List.filled(256,
      TitleCell(title: Uint8List(7), link: 0));
}

/// netmd-tocmanip parseTOC: variadic sectors with null holes (given =
/// non-null). Sectors are 2352-byte UTOC images.
Toc parseTOC([
  Uint8List? sector0,
  Uint8List? sector1,
  Uint8List? sector2,
  Uint8List? sector3,
]) {
  final sectors = [sector0, sector1, sector2, sector3];
  final toc = Toc();
  for (var i = 0; i < 4; i++) {
    final raw = sectors[i];
    if (raw == null) continue;
    toc.sectorsGiven.add(i);
    var offset = 0;
    int byte() => raw[offset++];
    int short() => (byte() << 8) | byte();
    Uint8List multiple(int n) {
      final out = raw.sublist(offset, offset + n);
      offset += n;
      return Uint8List.fromList(out);
    }

    DiscAddress discAddress() => createDiscAddress(multiple(3));
    TocFragment fragment() => TocFragment(
          start: discAddress(),
          mode: byte(),
          end: discAddress(),
          link: byte(),
        );
    TitleCell titleCell() =>
        TitleCell(title: multiple(7), link: byte());
    Timestamp timestamp() => Timestamp(
          year: byte(),
          month: byte(),
          day: byte(),
          hour: byte(),
          minute: byte(),
          second: byte(),
          signature: short(),
        );

    switch (i) {
      case 0:
        toc.sec0padding = multiple(0x1c);
        toc.deviceSignature = short();
        toc.discNonEmpty = byte();
        toc.nTracks = byte();
        toc.sec0apadding = multiple(0x0f);
        toc.nextFreeTrackSlot = byte();
        toc.trackMap = List.generate(256, (_) => byte());
        toc.trackFragmentList = List.generate(256, (_) => fragment());
      case 1:
        toc.sec1padding = multiple(0x2f);
        toc.nextFreeTitleSlot = byte();
        toc.titleMap = List.generate(256, (_) => byte());
        toc.titleCellList = List.generate(256, (_) => titleCell());
      case 2:
        toc.sec2padding = multiple(0x2f);
        toc.nextFreeTimestampSlot = byte();
        toc.timestampMap = List.generate(256, (_) => byte());
        toc.timestampList = List.generate(256, (_) => timestamp());
      case 3:
        toc.sec3padding = multiple(0x2f);
        toc.nextFreeFullWidthTitleSlot = byte();
        toc.fullWidthTitleMap = List.generate(256, (_) => byte());
        toc.fullWidthTitleCellList = List.generate(256, (_) => titleCell());
    }
  }
  return toc;
}

/// netmd-tocmanip reconstructTOC (inverse of parseTOC). Returns one sector
/// per given index (null holes preserved).
List<Uint8List?> reconstructTOC(Toc toc, {bool updateSignature = true}) {
  final output = <Uint8List?>[];
  Uint8List sector = Uint8List(0);
  var sectorIndex = 0;
  bool hasSectorPresent() => toc.sectorsGiven.contains(sectorIndex);
  void nextSector() {
    output.add(hasSectorPresent() ? sector : null);
    sector = Uint8List(0);
    sectorIndex++;
  }

  void byte(int n) => sector =
      concatUint8Lists([sector, Uint8List.fromList([n])]);
  void short(int n) => sector =
      concatUint8Lists([sector, Uint8List.fromList([n >> 8, n & 0xff])]);
  void multiple(List<int> n) =>
      sector = concatUint8Lists([sector, Uint8List.fromList(n)]);
  void discAddress(DiscAddress n) => multiple(discAddressToBytes(n));
  void fragment(TocFragment n) {
    discAddress(n.start);
    byte(n.mode);
    discAddress(n.end);
    byte(n.link);
  }

  void titleCell(TitleCell n) {
    assert(n.title.length == 7,
        'Title cells must be exactly 7 characters long.');
    multiple(n.title);
    byte(n.link);
  }

  if (hasSectorPresent()) {
    final sig = updateSignature ? ownSignature : toc.deviceSignature;
    multiple(toc.sec0padding);
    short(sig);
    byte(toc.discNonEmpty);
    byte(toc.nTracks);
    multiple(toc.sec0apadding);
    byte(toc.nextFreeTrackSlot);
    multiple(toc.trackMap);
    for (final f in toc.trackFragmentList) {
      fragment(f);
    }
  }
  nextSector();
  if (hasSectorPresent()) {
    multiple(toc.sec1padding);
    byte(toc.nextFreeTitleSlot);
    multiple(toc.titleMap);
    for (final c in toc.titleCellList) {
      titleCell(c);
    }
  }
  nextSector();
  if (hasSectorPresent()) {
    multiple(toc.sec2padding);
    byte(toc.nextFreeTimestampSlot);
    multiple(toc.timestampMap);
    for (final t in toc.timestampList) {
      multiple([t.year, t.month, t.day, t.hour, t.minute, t.second]);
      short(t.signature);
    }
  }
  nextSector();
  if (hasSectorPresent()) {
    multiple(toc.sec3padding);
    byte(toc.nextFreeFullWidthTitleSlot);
    multiple(toc.fullWidthTitleMap);
    for (final c in toc.fullWidthTitleCellList) {
      titleCell(c);
    }
  }
  nextSector();
  return output;
}

String getTitleByCellIndex(Toc toc, int index,
    {bool fullWidth = false, bool forceZeroFirst = false}) {
  var depth = 0;
  var cell = index;
  final cells = <Uint8List>[];
  assert(index >= 0 && index < 256);
  while (cell != 0 || forceZeroFirst) {
    if (depth > 10) {
      cells.add(Uint8List.fromList('...'.codeUnits));
      break;
    }
    final cellContents =
        (fullWidth ? toc.fullWidthTitleCellList : toc.titleCellList)[cell];
    cells.add(Uint8List.fromList(cellContents.title));
    cell = cellContents.link;
    depth += 1;
    forceZeroFirst = false;
  }
  var flat = concatUint8Lists(cells);
  final zeroIndex = flat.indexOf(0);
  if (zeroIndex != -1) {
    flat = flat.sublist(0, zeroIndex);
  }
  if (fullWidth) {
    return decodeFromSJIS(flat);
  }
  return utf8.decode(flat, allowMalformed: true);
}

String getTitleByTrackNumber(Toc toc, int index,
        {bool fullWidth = false, bool forceZeroFirst = false}) =>
    getTitleByCellIndex(
      toc,
      fullWidth ? toc.fullWidthTitleMap[index] : toc.titleMap[index],
      fullWidth: fullWidth,
      forceZeroFirst: forceZeroFirst,
    );

bool isValidFragment(TocFragment fragment) =>
    fragment.start.cluster != 0 ||
    fragment.start.sector != 0 ||
    fragment.start.group != 0 ||
    fragment.end.cluster != 0 ||
    fragment.end.sector != 0 ||
    fragment.end.group != 0;

class TrackInfo {
  const TrackInfo({
    required this.title,
    required this.timestamp,
    required this.ranges,
    required this.writtenBy,
  });
  final String? title;
  final Timestamp? timestamp;
  final List<TocFragment> ranges;
  final String? writtenBy;
}

TrackInfo getTrackInfo(Toc toc, int index) {
  final title = toc.sectorsGiven.contains(1)
      ? getTitleByTrackNumber(toc, index)
      : null;
  final timestamp = toc.sectorsGiven.contains(2)
      ? toc.timestampList[toc.timestampMap[index]]
      : null;
  final ranges = <TocFragment>[];
  var fragment = toc.trackFragmentList[toc.trackMap[index]];
  while (true) {
    ranges.add(fragment);
    if (fragment.link == 0) break;
    fragment = toc.trackFragmentList[fragment.link];
  }
  return TrackInfo(
    title: title,
    timestamp: timestamp,
    ranges: ranges,
    writtenBy: timestamp == null
        ? null
        : (signatures[timestamp.signature] ?? 'UNKNOWN'),
  );
}

void updateFlagAllFragmentsOfTrack(Toc toc, int index, int flag, bool set) {
  var fragment = toc.trackFragmentList[toc.trackMap[index]];
  while (true) {
    if (set) {
      fragment.mode |= flag;
    } else {
      fragment.mode &= ~flag;
    }
    if (fragment.link == 0) break;
    fragment = toc.trackFragmentList[fragment.link];
  }
}

void swapTrack(Toc toc, int trackA, int trackB) {
  assert(trackA >= 0 && trackA < 256);
  assert(trackB >= 0 && trackB < 256);
  var temp = toc.trackMap[trackA];
  toc.trackMap[trackA] = toc.trackMap[trackB];
  toc.trackMap[trackB] = temp;
  temp = toc.titleMap[trackA];
  toc.titleMap[trackA] = toc.titleMap[trackB];
  toc.titleMap[trackB] = temp;
  temp = toc.timestampMap[trackA];
  toc.timestampMap[trackA] = toc.timestampMap[trackB];
  toc.timestampMap[trackB] = temp;
}

String getUserReadableTrackMode(TocFragment fragment) {
  final out = <String>[];
  for (var i = 0; i < 31; i++) {
    final q = 1 << i;
    if ((fragment.mode & q) != 0) {
      const names = {
        1: 'F_EMPHASIS',
        2: 'F_STEREO',
        4: 'F_SP_MODE',
        8: 'F_CODECMODE_RESERVED',
        16: 'F_AUDIO',
        32: 'F_SCMS_DIG_COPY',
        64: 'F_SCMS_UNRESTRICTED',
        128: 'F_WRITABLE',
      };
      out.add(names[q] ?? '?_$q');
    }
  }
  return out.join(', ');
}
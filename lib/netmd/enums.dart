// Port of netmd-js enums + shared objects (netmd-commands.js /
// netmd-interface.js / netmd-shared-objects.js).

/// NetMD protocol return status (first byte of request / response).
enum Status {
  // Requests:
  control(0),
  status(1),
  specificInquiry(2),
  notify(3),
  generalInquiry(4),
  // Responses:
  notImplemented(8),
  accepted(9),
  rejected(10),
  inTransition(11),
  implemented(12),
  changed(13),
  interim(15);

  const Status(this.value);
  final int value;

  static Status? fromValue(int v) {
    for (final s in Status.values) {
      if (s.value == v) return s;
    }
    return null;
  }
}

class NetMDError implements Exception {
  NetMDError(this.message);
  final String message;
  @override
  String toString() => 'NetMDError: $message';
}

class NetMDNotImplemented extends NetMDError {
  NetMDNotImplemented(super.message);
}

class NetMDRejected extends NetMDError {
  NetMDRejected(super.message);
}

enum DiscFormat {
  lp4(0),
  lp2(2),
  spMono(4),
  spStereo(6);
  const DiscFormat(this.value);
  final int value;
}

enum Wireformat {
  pcm(0),
  l105kbps(144),
  lp2(148),
  lp4(168);
  const Wireformat(this.value);
  final int value;
}

enum Encoding {
  sp(144),
  lp2(146),
  lp4(147);
  const Encoding(this.value);
  final int value;

  static Encoding? fromValue(int v) {
    for (final e in Encoding.values) {
      if (e.value == v) return e;
    }
    return null;
  }
}

enum Channels {
  mono(1),
  stereo(0);
  const Channels(this.value);
  final int value;
}

enum ChannelCount {
  mono(1),
  stereo(2);
  const ChannelCount(this.value);
  final int value;
}

enum TrackFlag {
  protected(3),
  unprotected(0);
  const TrackFlag(this.value);
  final int value;
}

enum DiscFlag {
  writable(16),
  writeProtected(64);
  const DiscFlag(this.value);
  final int value;
}

enum NetMDLevel {
  level1(32),
  level2(80),
  level3(112);
  const NetMDLevel(this.value);
  final int value;
}

/// Descriptor identifiers (two hex bytes as in netmd-js).
class Descriptor {
  static const discTitleTD = '10 1801';
  static const audioUTOC1TD = '10 1802';
  static const audioUTOC4TD = '10 1803';
  // ignore: constant_identifier_names
  static const DSITD = '10 1804';
  static const audioContentsTD = '10 1001';
  static const rootTD = '10 1000';
  static const discSubunitIndentifier = '00';
  static const operatingStatusBlock = '80 00';
}

class DescriptorAction {
  static const openRead = '01';
  static const openWrite = '03';
  static const close = '00';
}

/// Frame size in bytes per wireformat (netmd-js FrameSize).
final Map<int, int> kFrameSize = {
  Wireformat.pcm.value: 2048,
  Wireformat.lp2.value: 192,
  Wireformat.l105kbps.value: 152,
  Wireformat.lp4.value: 96,
};

/// Playback actions (netmd-js Action enum).
class Action {
  static const play = 117;
  static const pause = 125;
  static const fastForward = 57;
  static const rewind = 73;
}

/// Track-change directions (netmd-js Track enum).
class TrackJump {
  static const previous = 2;
  static const next = 32769;
  static const restart = 1;
}

/// Operating status codes -> state names (netmd-js OperatingStatus).
const Map<int, String> kOperatingStatus = {
  50687: 'ready',
  50037: 'playing',
  50045: 'paused',
  49983: 'fastForward',
  49999: 'rewind',
  65315: 'readingTOC',
  65296: 'noDisc',
  65535: 'discBlank',
  65319: 'readyForTransfer',
};
// Disc/track/status models mirroring webminidisc's WMD Disc shape and
// netmd-js return shapes.

import 'enums.dart';

class NetMdTrack {
  NetMdTrack({
    required this.index,
    required this.title,
    this.fullWidthTitle,
    required this.durationFrames,
    required this.channel,
    required this.encoding,
    required this.protectedFlag,
  });

  final int index;
  final String title;
  final String? fullWidthTitle;
  final int durationFrames;
  final Channels channel;
  final Encoding encoding;
  final int protectedFlag;

  bool get isProtected => protectedFlag != TrackFlag.unprotected.value;
}

class NetMdGroup {
  NetMdGroup({
    required this.index,
    required this.title,
    this.fullWidthTitle,
    required this.tracks,
  });

  final int index;
  final String? title;
  final String? fullWidthTitle;
  final List<NetMdTrack> tracks;
}

class NetMdDisc {
  NetMdDisc({
    required this.title,
    this.fullWidthTitle,
    required this.writable,
    required this.writeProtected,
    required this.usedFrames,
    required this.leftFrames,
    required this.totalFrames,
    required this.trackCount,
    required this.groups,
  });

  final String title;
  final String? fullWidthTitle;
  final bool writable;
  final bool writeProtected;
  final int usedFrames;
  final int leftFrames;
  final int totalFrames;
  final int trackCount;
  final List<NetMdGroup> groups;
}

class PlaybackTime {
  PlaybackTime({required this.minute, required this.second, required this.frame});
  final int minute;
  final int second;
  final int frame;
}

class DeviceStatus {
  DeviceStatus({
    required this.discPresent,
    required this.state,
    this.track,
    this.time,
  });

  final bool discPresent;
  final String state;
  final int? track;
  final PlaybackTime? time;
}
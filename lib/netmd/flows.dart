// Port of netmd-js netmd-commands.js flows: device status, TOC listing,
// title compilation/rewriting/renaming, track download.

import 'dart:typed_data';

import 'enums.dart';
import 'models.dart';
import 'netmd_interface.dart';
import 'utils.dart';

int charsToCells(int len) => (len / 7).ceil();

/// Port of netmd-js getDeviceStatus.
Future<DeviceStatus> getDeviceStatus(NetMDInterface mdIface) async {
  final status = await mdIface.getStatus();
  final playbackStatus2 = await mdIface.getPlaybackStatus2();
  final operatingStatus = (playbackStatus2[4] << 8) | playbackStatus2[5];
  final position = await mdIface.getPosition();
  final track = position != null ? position[0] as int : null;
  final discPresentRaw = status[4] != 0x80;
  var state = kOperatingStatus[operatingStatus] ?? 'unknown';
  if (state == 'playing' && !discPresentRaw) state = 'ready';
  final time = position != null
      ? PlaybackTime(
          minute: (position[2] as int) + (position[1] as int) * 60,
          second: position[3] as int,
          frame: position[4] as int,
        )
      : null;
  return DeviceStatus(
    discPresent: discPresentRaw &&
        state != 'readingTOC' &&
        state != 'noDisc',
    state: state,
    track: track,
    time: time,
  );
}

int countTracksInDisc(NetMdDisc disc) =>
    disc.groups.fold<int>(0, (acc, g) => acc + g.tracks.length);

/// netmd-js `upload()` flow (device→host track download): saveTrackToArray +
/// container header — SP/SPM → AEA (ATRAC1, 2048-byte header), LP2/LP4 →
/// RIFF ATRAC-WAVE (60-byte header). Returns (discFormat, bytes).
Future<(int, Uint8List)> download(
  NetMDInterface mdIface,
  int track, {
  void Function(int total, int done)? progress,
}) async {
  final (format, frames, result) =
      await mdIface.saveTrackToArray(track, progress: progress);
  final Uint8List header;
  if (format == DiscFormat.spStereo.value ||
      format == DiscFormat.spMono.value) {
    final title = await mdIface.getTrackTitle(track);
    header = createAeaHeader(
      name: title,
      channels: format == DiscFormat.spStereo.value ? 2 : 1,
      soundgroups: result.length ~/ 212,
    );
  } else {
    header = createWavHeader(format, result.length);
  }
  return (format, concatUint8Lists([header, result]));
}

/// webminidisc createDownloadTrackName: "NN. title (fullWidth).ext".
String createDownloadTrackName(NetMdTrack track, String extension) {
  final index = (track.index + 1).toString().padLeft(2, '0');
  final fw = track.fullWidthTitle;
  String title;
  if (track.title.isNotEmpty) {
    title = '$index. ${track.title}';
    if (fw != null && fw.isNotEmpty) title += ' ($fw)';
  } else if (fw != null && fw.isNotEmpty) {
    title = '$index. $fw';
  } else {
    title = '$index. No title';
  }
  return '$title.$extension';
}

/// Port of netmd-js prepareDownload: wait for a usable disc state, clear
/// any stale session, acquire, and disable new-track protection.
Future<void> prepareDownload(NetMDInterface mdIface) async {
  while (!const ['ready', 'discBlank']
      .contains((await getDeviceStatus(mdIface)).state)) {
    await sleepMs(200);
  }
  try {
    await mdIface.sessionKeyForget();
    await mdIface.leaveSecureSession();
  } catch (_) {
    // netmd-js logs and continues.
  }
  await mdIface.acquire();
  try {
    await mdIface.disableNewTrackProtection(1);
  } catch (_) {
    // netmd-js logs and continues.
  }
}

List<NetMdTrack> getTracks(NetMdDisc disc) =>
    [for (final g in disc.groups) ...g.tracks];

/// Port of netmd-js listContent.
Future<NetMdDisc> listContent(NetMDInterface mdIface) async {
  final flags = await mdIface.getDiscFlags();
  final title = await mdIface.getDiscTitle();
  final fullWidthTitle = await mdIface.getDiscTitle(wchar: true);
  final capacity = await mdIface.getDiscCapacity();
  final trackCount = await mdIface.getTrackCount();

  var framesUsed = timeToFrames(capacity[0].cast<int>());
  var framesTotal = timeToFrames(capacity[1].cast<int>());
  var framesLeft = timeToFrames(capacity[2].cast<int>());
  // Some devices report the time remaining of the currently selected
  // recording mode. (Sharps)
  while (framesTotal > 512 * 60 * 82) {
    framesUsed ~/= 2;
    framesTotal ~/= 2;
    framesLeft ~/= 2;
  }

  final disc = NetMdDisc(
    title: title,
    fullWidthTitle: fullWidthTitle,
    writable: (flags & DiscFlag.writable.value) != 0,
    writeProtected: (flags & DiscFlag.writeProtected.value) != 0,
    usedFrames: framesUsed,
    leftFrames: framesLeft,
    totalFrames: framesTotal,
    trackCount: trackCount,
    groups: [],
  );

  final trackGroupList = await mdIface.getTrackGroupList();
  for (var groupIndex = 0; groupIndex < trackGroupList.length; groupIndex++) {
    final entry = trackGroupList[groupIndex];
    final groupName = entry[0] as String?;
    final fullWidthName = entry[1] as String?;
    final trackLists = (entry[2] as List).cast<int>();
    final g = NetMdGroup(
      index: groupIndex,
      title: groupName,
      fullWidthTitle: fullWidthName,
      tracks: [],
    );
    disc.groups.add(g);

    final tracks = <NetMdTrack>[];
    for (final track in trackLists) {
      final enc = await mdIface.getTrackEncoding(track);
      final duration = timeToFrames(await mdIface.getTrackLength(track));
      final trackFlags = await mdIface.getTrackFlags(track);
      final trackTitle = await mdIface.getTrackTitle(track);
      final fullWidthTrackTitle =
          await mdIface.getTrackTitle(track, wchar: true);
      tracks.add(NetMdTrack(
        index: track,
        title: trackTitle,
        fullWidthTitle: fullWidthTrackTitle,
        durationFrames: duration,
        channel: Channels.values
            .firstWhere((c) => c.value == enc[1]),
        encoding:
            Encoding.values.firstWhere((e) => e.value == enc[0]),
        protectedFlag: trackFlags,
      ));
    }
    g.tracks.addAll(tracks);
  }
  return disc;
}

/// Port of netmd-js getCellsForTitle.
({int halfWidth, int fullWidth}) getCellsForTitle(NetMdTrack trk) {
  // Sometimes 'LP: ' is added to track names even if the title is ''
  // (+1 cell for non-sp tracks).
  final encodingNameCorrection =
      trk.encoding == Encoding.sp ? 0 : 1;
  final fullWidthLength =
      charsToCells((trk.fullWidthTitle?.length ?? 0) * 2);
  final halfWidthLength =
      charsToCells(getHalfWidthTitleLength(trk.title));
  return (
    halfWidth:
        encodingNameCorrection > halfWidthLength ? encodingNameCorrection : halfWidthLength,
    fullWidth:
        encodingNameCorrection > fullWidthLength ? encodingNameCorrection : fullWidthLength,
  );
}

/// Port of netmd-js getRemainingCharactersForTitles.
({int halfWidth, int fullWidth}) getRemainingCharactersForTitles(
  NetMdDisc disc, {
  bool includeGroups = true,
}) {
  const cellLimit = 255;
  final groups = disc.groups.where((n) => n.title != null);
  // Assume worst-case scenario.
  // (netmd-js concatenates `undefined` when the title is missing — quirk kept.)
  var fwTitle = '${disc.fullWidthTitle ?? 'undefined'}0;//';
  var hwTitle = '${disc.title}0;//';
  if (includeGroups) {
    for (final group in groups) {
      final indices = group.tracks.map((e) => e.index).toList();
      final minGroupIndex = indices.reduce((a, b) => a < b ? a : b);
      final maxGroupIndex = indices.reduce((a, b) => a > b ? a : b);
      final range = '${minGroupIndex + 1}'
          '${group.tracks.length - 1 != 0 ? '-${maxGroupIndex + 1}' : ''}//';
      // The order of these characters doesn't matter. It's for length only.
      fwTitle += '${group.fullWidthTitle ?? ''}$range';
      hwTitle += '${group.title!}$range';
    }
  }
  var usedHalfWidthCells = 0, usedFullWidthCells = 0;
  usedFullWidthCells += charsToCells(fwTitle.length * 2);
  usedHalfWidthCells += charsToCells(getHalfWidthTitleLength(hwTitle));
  for (final trk in getTracks(disc)) {
    final c = getCellsForTitle(trk);
    usedHalfWidthCells += c.halfWidth;
    usedFullWidthCells += c.fullWidth;
  }
  return (
    halfWidth:
        (cellLimit - usedHalfWidthCells) > 0 ? (cellLimit - usedHalfWidthCells) * 7 : 0,
    fullWidth:
        (cellLimit - usedFullWidthCells) > 0 ? (cellLimit - usedFullWidthCells) * 7 : 0,
  );
}

/// Port of netmd-js compileDiscTitles.
({String newRawTitle, String newRawFullWidthTitle}) compileDiscTitles(
    NetMdDisc disc) {
  final avail = getRemainingCharactersForTitles(
    NetMdDisc(
      title: '',
      fullWidthTitle: '',
      writable: disc.writable,
      writeProtected: disc.writeProtected,
      usedFrames: disc.usedFrames,
      leftFrames: disc.leftFrames,
      totalFrames: disc.totalFrames,
      trackCount: disc.trackCount,
      groups: disc.groups,
    ),
    includeGroups: false,
  );
  final availableFullWidth = avail.fullWidth;
  final availableHalfWidth = avail.halfWidth;

  bool hasFw(String? s) => s != null && s.isNotEmpty;
  // If the disc or any of the groups, or any track has a full-width title,
  // provide support for them.
  final useFullWidth = hasFw(disc.fullWidthTitle) ||
      disc.groups.any((n) => hasFw(n.fullWidthTitle)) ||
      getTracks(disc).any((n) => hasFw(n.fullWidthTitle));

  var newRawTitle = '';
  var newRawFullWidthTitle = '';
  if (disc.title.isNotEmpty) newRawTitle = '0;${disc.title}//';
  if (useFullWidth) {
    newRawFullWidthTitle = '０；${disc.fullWidthTitle ?? ''}／／';
  }

  var groupHits = 0;
  for (final n in disc.groups) {
    if (n.title == null || n.tracks.isEmpty) continue;
    groupHits++;
    final indices = n.tracks.map((e) => e.index).toList();
    final minGroupIndex = indices.reduce((a, b) => a < b ? a : b);
    var range = '${minGroupIndex + 1}';
    if (n.tracks.length != 1) {
      range += '-${minGroupIndex + n.tracks.length}';
    }
    final newRawTitleAfterGroup = '$newRawTitle$range;${n.title}//';
    final newRawFullWidthTitleAfterGroup =
        '$newRawFullWidthTitle${halfWidthToFullWidthRange(range)}；'
        '${n.fullWidthTitle ?? ''}／／';
    final halfWidthTitlesLengthInTOC =
        charsToCells(getHalfWidthTitleLength(newRawTitleAfterGroup)) * 7;
    if (useFullWidth) {
      final fullWidthTitlesLengthInTOC =
          charsToCells(newRawFullWidthTitleAfterGroup.length * 2) * 7;
      if (availableFullWidth - fullWidthTitlesLengthInTOC >= 0) {
        newRawFullWidthTitle = newRawFullWidthTitleAfterGroup;
      }
    }
    if (availableHalfWidth - halfWidthTitlesLengthInTOC >= 0) {
      newRawTitle = newRawTitleAfterGroup;
    }
  }

  if (groupHits == 0) {
    // If there's no real groups, switch to original titles.
    newRawTitle = disc.title;
    newRawFullWidthTitle = disc.fullWidthTitle ?? '';
  }

  final halfWidthTitlesLengthInTOC =
      charsToCells(getHalfWidthTitleLength(newRawTitle)) * 7;
  // NOTE: netmd-js omits the *7 here (check fails => titles already too long).
  final fullWidthTitlesLengthInTOC =
      charsToCells(newRawFullWidthTitle.length * 2);
  if (availableHalfWidth - halfWidthTitlesLengthInTOC < 0) {
    newRawTitle = '';
  }
  if (availableFullWidth - fullWidthTitlesLengthInTOC < 0) {
    newRawFullWidthTitle = '';
  }
  return (
    newRawTitle: newRawTitle,
    newRawFullWidthTitle: useFullWidth ? newRawFullWidthTitle : '',
  );
}

/// Port of netmd-js rewriteDiscGroups.
Future<void> rewriteDiscGroups(
    NetMDInterface mdIface, NetMdDisc disc) async {
  final compiled = compileDiscTitles(disc);
  await mdIface.setDiscTitle(compiled.newRawTitle);
  await mdIface.setDiscTitle(compiled.newRawFullWidthTitle, wchar: true);
}

/// Port of netmd-js renameDisc.
Future<void> renameDisc(NetMDInterface mdIface, String newName,
    {String? newFullWidthName}) async {
  newName = sanitizeHalfWidthTitle(newName);
  final sanitizedFullWidth =
      newFullWidthName != null ? sanitizeFullWidthTitle(newFullWidthName) : null;

  final oldName = await mdIface.getDiscTitle();
  final oldFullWidthName = await mdIface.getDiscTitle(wchar: true);
  final oldRawName = await mdIface.getDiscTitleRaw();
  final oldRawFullWidthName = await mdIface.getDiscTitleRaw(wchar: true);

  // netmd-js quirk: the full-width group checks run against the
  // half-width raw title.
  final hasGroups = oldRawName.contains('//');
  final hasFullWidthGroups = oldRawName.contains('／／');
  final hasGroupsAndTitle = oldRawName.startsWith('0;');
  final hasFullWidthGroupsAndTitle = oldRawName.startsWith('０；');

  if (sanitizedFullWidth != oldFullWidthName &&
      sanitizedFullWidth != null) {
    String? newFullWidthNameWithGroups;
    if (hasFullWidthGroups) {
      if (hasFullWidthGroupsAndTitle) {
        newFullWidthNameWithGroups = oldRawFullWidthName
            .replaceFirst(
                RegExp('^０；.*?／／'),
                sanitizedFullWidth.isNotEmpty
                    ? '０；$sanitizedFullWidth／／'
                    : '');
      } else {
        newFullWidthNameWithGroups = '０；$sanitizedFullWidth／／$oldRawFullWidthName';
      }
    } else {
      newFullWidthNameWithGroups = sanitizedFullWidth;
    }
    await mdIface.setDiscTitle(newFullWidthNameWithGroups, wchar: true);
  }

  if (newName == oldName) return;

  String newNameWithGroups;
  if (hasGroups) {
    if (hasGroupsAndTitle) {
      newNameWithGroups = oldRawName
          .replaceFirst(
              RegExp('^0;.*?//'), newName.isNotEmpty ? '0;$newName//' : '');
    } else {
      newNameWithGroups = '0;$newName//$oldRawName';
    }
  } else {
    newNameWithGroups = newName;
  }
  await mdIface.setDiscTitle(newNameWithGroups);
}
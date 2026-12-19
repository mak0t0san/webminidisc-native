// Port of netmd-js NetMDInterface (netmd-interface.js): the NetMD command
// interface over NetMdTransport. Phase 1 covers the read/control path plus
// DES-based secure-session helpers; factory interface arrives with M4.

import 'dart:convert';
import 'dart:typed_data';

import 'des.dart';
import 'enums.dart';
import 'query_format.dart';
import 'sjis.dart';
import 'transport.dart';
import 'utils.dart';

/// One encrypted P2 upload packet (see netmd-js sendTrack).
class TrackPacket {
  TrackPacket(this.key, this.iv, this.data);
  final Uint8List key;
  final Uint8List iv;
  final Uint8List data;
}

class NetMDInterface {
  NetMDInterface(this.netMd);

  final NetMdTransport netMd;

  static const int maxInterimReadAttempts = 4;
  static const int interimResponseRetryIntervalInMs = 100;

  // --- command plumbing -------------------------------------------------

  Future<void> sendCommand(Uint8List query, {bool test = false}) async {
    final statusByte =
        test ? Status.specificInquiry.value : Status.control.value;
    await netMd.sendCommand(
        concatUint8Lists([Uint8List.fromList([statusByte]), query]));
  }

  Future<Uint8List> readReply({bool acceptInterim = false}) async {
    var currentAttempt = 0;
    Uint8List data = Uint8List(0);
    while (currentAttempt < maxInterimReadAttempts) {
      data = await netMd.readReply();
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

  Future<void> changeDescriptorState(String descriptor, String action) async {
    try {
      // netmd-js uses sendQuery here: the reply must be drained, else it
      // pollutes the FIFO for the next readReply.
      await sendQuery(formatQuery('1808 $descriptor $action 00'));
    } catch (_) {
      // netmd-js logs and continues.
    }
  }

  // --- device subunit / level -------------------------------------------

  Future<int> getNetMDLevel() async {
    await changeDescriptorState(
        Descriptor.discSubunitIndentifier, DescriptorAction.openRead);
    final query = formatQuery('1809 00 ff00 0000 0000');
    final reply = await sendQuery(query);
    final res = scanQuery(
        reply, '1809 00 1000 %?%? %?%? %w %b %b %b %b %w %*');
    final amtOfRootObjectLists = res[5] as int;
    var bufferOffset = 0;
    final buffer = res[6] as Uint8List;
    int constructMultibyte(int n) {
      var output = 0;
      for (var i = 0; i < n; i++) {
        output = (output << 8) | buffer[bufferOffset++];
      }
      return output;
    }

    // Skip root object lists.
    for (var i = 0; i < amtOfRootObjectLists; i++) {
      constructMultibyte(res[2] as int); // sizeOfListID
    }
    final subunitDependentLength = constructMultibyte(2);
    final subunitFieldsLength = constructMultibyte(2);
    final attributes = buffer[bufferOffset++];
    final discSubunitVersion = buffer[bufferOffset++];
    final amtSupportedMediaTypes = buffer[bufferOffset++];
    final supported = <int, int>{};
    for (var i = 0; i < amtSupportedMediaTypes; i++) {
      final supportedMediaType = constructMultibyte(2);
      final implementationProfileID = buffer[bufferOffset++];
      final mediaTypeAttributes = buffer[bufferOffset++];
      constructMultibyte(2); // typeDepLength
      final mdAudioVersion = buffer[bufferOffset++];
      final supportsMDClip = buffer[bufferOffset++];
      supported[supportedMediaType] = implementationProfileID;
      // mdAudioVersion/supportsMDClip kept for parity/debug only.
      assert(mdAudioVersion >= 0);
      assert(supportsMDClip >= 0);
      assert(attributes >= 0);
      assert(discSubunitVersion >= 0);
      assert(subunitDependentLength >= 0);
      assert(subunitFieldsLength >= 0);
      assert(mediaTypeAttributes >= 0);
    }
    if (!supported.containsKey(0x301)) {
      throw NetMDError("This Minidisc recorder doesn't support Minidiscs");
    }
    await changeDescriptorState(
        Descriptor.discSubunitIndentifier, DescriptorAction.close);
    return supported[0x301]!;
  }

  // --- operating status / playback ---------------------------------------

  Future<Uint8List> getStatus() async {
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.openRead);
    final query =
        formatQuery('1809 8001 0230 8800 0030 8804 00 ff00 00000000');
    final reply = await sendQuery(query);
    final res = scanQuery(reply,
        '1809 8001 0230 8800 0030 8804 00 1000 00090000 %x');
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.close);
    return res[0] as Uint8List;
  }

  Future<bool> isDiscPresent() async => (await getStatus())[4] == 0x40;

  Future<List<int>> getFullOperatingStatus() async {
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.openRead);
    final query = formatQuery(
        '1809 8001 0330 8802 0030 8805 0030 8806 00 ff00 00000000');
    final reply = await sendQuery(query);
    final result = scanQuery(reply,
        '1809 8001 0330 8802 0030 8805 0030 8806 00 1000 00%?0000 00%b 8806 %x');
    final operatingStatus = result[1] as Uint8List;
    final statusMode = result[0] as int;
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.close);
    if (operatingStatus.length < 2) throw NetMDError('Unparsable operating status');
    return [statusMode, (operatingStatus[0] << 8) | operatingStatus[1]];
  }

  Future<int> getOperatingStatus() async =>
      (await getFullOperatingStatus())[1];

  Future<Uint8List> _getPlaybackStatus(int p1, int p2) async {
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.openRead);
    final query = formatQuery(
        '1809 8001 0330 %w 0030 8805 0030 %w 00 ff00 00000000', [p1, p2]);
    final reply = await sendQuery(query);
    final res = scanQuery(reply,
        '1809 8001 0330 %?%? %?%? %?%? %?%? %?%? %? 1000 00%?0000 %x %?');
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.close);
    return res[0] as Uint8List;
  }

  Future<Uint8List> getPlaybackStatus1() => _getPlaybackStatus(0x8801, 0x8807);
  Future<Uint8List> getPlaybackStatus2() => _getPlaybackStatus(0x8802, 0x8806);

  /// [0]=track, [1]=hour multiplier, [2]=minute, [3]=second, [4]=frame.
  /// Null when rejected (no disc).
  Future<List<Object>?> getPosition() async {
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.openRead);
    final query = formatQuery(
        '1809 8001 0430 8802 0030 8805 0030 0003 0030 0002 00 ff00 00000000');
    Uint8List reply;
    try {
      reply = await sendQuery(query);
    } on NetMDRejected {
      await changeDescriptorState(
          Descriptor.operatingStatusBlock, DescriptorAction.close);
      return null;
    }
    final result = scanQuery(reply,
        '1809 8001 0430 %?%? %?%? %?%? '
        '%?%? %?%? %?%? %?%? %? %?00 00%?0000 '
        '000b 0002 0007 00 %w %B %B %B %B');
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.close);
    return result;
  }

  Future<void> ejectDisc() async {
    final query = formatQuery('18c1 ff 6000');
    await sendQuery(query);
  }

  Future<bool> canEjectDisc() async {
    try {
      await sendQuery(formatQuery('18c1 ff 6000'), test: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _play(int action) async {
    final query = formatQuery('18c3 ff %b 000000', [action]);
    final reply = await sendQuery(query);
    scanQuery(reply, '18c3 00 %b 000000');
  }

  Future<void> play() => _play(Action.play);
  Future<void> fastForward() => _play(Action.fastForward);
  Future<void> rewind() => _play(Action.rewind);
  Future<void> pause() => _play(Action.pause);

  Future<void> stop() async {
    try {
      final query = formatQuery('18c5 ff 00000000');
      final reply = await sendQuery(query);
      scanQuery(reply, '18c5 00 00000000');
    } catch (_) {
      // netmd-js swallows here.
    }
  }

  Future<int> gotoTrack(int track) async {
    final query = formatQuery('1850 ff010000 0000 %w', [track]);
    final reply = await sendQuery(query);
    final res = scanQuery(reply, '1850 00010000 0000 %w');
    return res[0] as int;
  }

  Future<List<Object>> gotoTime(int track,
      {int hour = 0, int minute = 0, int second = 0, int frame = 0}) async {
    final query = formatQuery(
        '1850 ff000000 0000 %w %B%B%B%B', [track, hour, minute, second, frame]);
    final reply = await sendQuery(query);
    final res = scanQuery(reply, '1850 00000000 %?%? %w %B%B%B%B');
    return res;
  }

  Future<void> _trackChange(int direction) async {
    final query = formatQuery('1850 ff10 00000000 %w', [direction]);
    final reply = await sendQuery(query);
    scanQuery(reply, '1850 0010 00000000 %?%?');
  }

  Future<void> nextTrack() => _trackChange(TrackJump.next);
  Future<void> previousTrack() => _trackChange(TrackJump.previous);
  Future<void> restartTrack() => _trackChange(TrackJump.restart);

  Future<void> eraseDisc() async {
    final query = formatQuery('1840 ff 0000');
    final reply = await sendQuery(query);
    scanQuery(reply, '1840 00 0000');
  }

  // --- disc metadata ------------------------------------------------------

  Future<int> getDiscFlags() async {
    await changeDescriptorState(Descriptor.rootTD, DescriptorAction.openRead);
    final query = formatQuery('1806 01101000 ff00 0001000b');
    final reply = await sendQuery(query);
    final res = scanQuery(reply, '1806 01101000 1000 0001000b %b');
    await changeDescriptorState(Descriptor.rootTD, DescriptorAction.close);
    return res[0] as int;
  }

  Future<int> getTrackCount() async {
    await changeDescriptorState(
        Descriptor.audioContentsTD, DescriptorAction.openRead);
    final query = formatQuery('1806 02101001 3000 1000 ff00 00000000');
    final reply = await sendQuery(query);
    final res = scanQuery(reply,
        '1806 02101001 %?%? %?%? 1000 00%?0000 0006 0010000200%b');
    await changeDescriptorState(
        Descriptor.audioContentsTD, DescriptorAction.close);
    return res[0] as int;
  }

  Future<String> getDiscTitleRaw({bool wchar = false}) async {
    await changeDescriptorState(
        Descriptor.audioContentsTD, DescriptorAction.openRead);
    await changeDescriptorState(
        Descriptor.discTitleTD, DescriptorAction.openRead);
    final wcharValue = wchar ? 1 : 0;
    var done = 0;
    var remaining = 0;
    var total = 1;
    final result = <String>[];
    while (done < total) {
      final query = formatQuery(
          '1806 02201801 00%b 3000 0a00 ff00 %w%w', [wcharValue, remaining, done]);
      final reply = await sendQuery(query);
      if (remaining == 0) {
        final res = scanQuery(reply,
            '1806 02201801 00%? 3000 0a00 1000 %w0000 %?%?000a %w %*');
        var chunkSize = res[0] as int;
        total = res[1] as int;
        result.add(decodeFromSJIS(res[2] as Uint8List));
        chunkSize -= 6;
        done += chunkSize;
      } else {
        final res = scanQuery(
            reply, '1806 02201801 00%? 3000 0a00 1000 %w%?%? %*');
        done += res[0] as int;
        result.add(decodeFromSJIS(res[1] as Uint8List));
      }
      remaining = total - done;
    }
    final res = result.join();
    await changeDescriptorState(
        Descriptor.discTitleTD, DescriptorAction.close);
    await changeDescriptorState(
        Descriptor.audioContentsTD, DescriptorAction.close);
    return res;
  }

  Future<String> getDiscTitle({bool wchar = false}) async {
    var title = await getDiscTitleRaw(wchar: wchar);
    final delim = wchar ? '／／' : '//';
    final titleMarker = wchar ? '０；' : '0;';
    if (title.endsWith(delim)) {
      final firstEntry = title.split(delim)[0];
      title = firstEntry.startsWith(titleMarker)
          ? firstEntry.substring(2)
          : '';
    }
    return title;
  }

  /// Group specs: [title, fullWidthTitle, trackIndices].
  Future<List<List<Object?>>> getTrackGroupList() async {
    final rawTitle = await getDiscTitleRaw();
    final groupList = rawTitle.split('//');
    final trackDict = <int, List<Object?>>{};
    final trackCount = await getTrackCount();
    final result = <List<Object?>>[];
    final rawFullTitle = await getDiscTitleRaw(wchar: true);
    final fullWidthGroupList = rawFullTitle.split('／／');

    for (var groupIndex = 0; groupIndex < groupList.length; groupIndex++) {
      final group = groupList[groupIndex];
      if (group == '') continue;
      if (group.startsWith('0;') ||
          !group.contains(';') ||
          !rawTitle.contains('//')) {
        continue;
      }
      final trackRange = group.split(';')[0];
      if (trackRange == '') continue;
      final groupName = group.substring(trackRange.length + 1);
      final fullWidthRange = halfWidthToFullWidthRange(trackRange);
      final fwMatch = fullWidthGroupList
          .firstWhere((n) => n.startsWith(fullWidthRange),
              orElse: () => '')
          .let((m) => m.startsWith(fullWidthRange)
              ? m.substring(fullWidthRange.length + 1)
              : null);
      int trackMin, trackMax;
      if (trackRange.contains('-')) {
        final parts = trackRange.split('-');
        trackMin = int.parse(parts[0]);
        trackMax = int.parse(parts[1]);
      } else {
        trackMin = trackMax = int.parse(trackRange);
      }
      trackMax = trackMax < trackCount ? trackMax : trackCount;
      if (trackMin < 0) throw NetMDError('trackMin < 0');
      if (trackMin > trackMax) throw NetMDError('trackMin > trackMax');
      final trackList = <int>[];
      for (var track = trackMin - 1; track < trackMax; track++) {
        if (trackDict.containsKey(track)) {
          throw NetMDError(
              'Track $track is in 2 groups: ${trackDict[track]}');
        }
        trackDict[track] = [groupName, groupIndex];
        trackList.add(track);
      }
      result.add([groupName, fwMatch, trackList]);
    }

    final trackList = List.generate(trackCount, (i) => i)
        .where((x) => !trackDict.containsKey(x))
        .toList();
    if (trackList.isNotEmpty) {
      result.insert(0, [null, null, trackList]);
    }
    return result;
  }

  Future<String> getTrackTitle(int track, {bool wchar = false}) async {
    final wcharValue = wchar ? 3 : 2;
    await changeDescriptorState(
        wchar ? Descriptor.audioUTOC4TD : Descriptor.audioUTOC1TD,
        DescriptorAction.openRead);
    final query = formatQuery(
        '1806 022018%b %w 3000 0a00 ff00 00000000', [wcharValue, track]);
    final reply = await sendQuery(query);
    final res = scanQuery(reply,
        '1806 022018%? %?%? %?%? %?%? 1000 00%?0000 00%?000a %x');
    await changeDescriptorState(
        wchar ? Descriptor.audioUTOC4TD : Descriptor.audioUTOC1TD,
        DescriptorAction.close);
    return decodeFromSJIS(res[0] as Uint8List);
  }

  Future<void> setDiscTitle(String title, {bool wchar = false}) async {
    var currentTitle = await getDiscTitleRaw(wchar: wchar);
    if (currentTitle == title) return; // LAM workaround.
    final oldLen = getLengthAfterEncodingToSJIS(currentTitle);
    var newLength = getLengthAfterEncodingToSJIS(title);
    final wcharValue = wchar ? 1 : 0;
    title = wchar ? sanitizeFullWidthTitle(title) : sanitizeHalfWidthTitle(title);
    newLength = getLengthAfterEncodingToSJIS(title);
    if (netMd.vendor == 0x04dd) {
      // Sharp disc rename (webminidisc issue #67).
      await changeDescriptorState(
          Descriptor.audioUTOC1TD, DescriptorAction.openWrite);
    } else {
      await changeDescriptorState(
          Descriptor.discTitleTD, DescriptorAction.close);
      await changeDescriptorState(
          Descriptor.discTitleTD, DescriptorAction.openWrite);
    }
    final query = formatQuery(
        '1807 02201801 00%b 3000 0a00 5000 %w 0000 %w %*',
        [wcharValue, newLength, oldLen, encodeToSJIS(title)]);
    final reply = await sendQuery(query);
    scanQuery(reply,
        '1807 02201801 00%? 3000 0a00 5000 %?%? 0000 %?%?');
    if (netMd.vendor == 0x04dd) {
      await changeDescriptorState(
          Descriptor.audioUTOC1TD, DescriptorAction.close);
    } else {
      await changeDescriptorState(
          Descriptor.discTitleTD, DescriptorAction.close);
      await changeDescriptorState(
          Descriptor.discTitleTD, DescriptorAction.openRead);
      await changeDescriptorState(
          Descriptor.discTitleTD, DescriptorAction.close);
    }
  }

  Future<void> setTrackTitle(int track, String title,
      {bool wchar = false}) async {
    final wcharValue = wchar ? 3 : 2;
    title = wchar ? sanitizeFullWidthTitle(title) : sanitizeHalfWidthTitle(title);
    final newLen = getLengthAfterEncodingToSJIS(title);
    int oldLen;
    try {
      final currentTitle = await getTrackTitle(track, wchar: wchar);
      if (title == currentTitle) return;
      oldLen = getLengthAfterEncodingToSJIS(currentTitle);
    } on NetMDRejected {
      oldLen = 0;
    }
    await changeDescriptorState(
        wchar ? Descriptor.audioUTOC4TD : Descriptor.audioUTOC1TD,
        DescriptorAction.openWrite);
    final query = formatQuery(
        '1807 022018%b %w 3000 0a00 5000 %w 0000 %w %*',
        [wcharValue, track, newLen, oldLen, encodeToSJIS(title)]);
    final reply = await sendQuery(query);
    scanQuery(reply,
        '1807 022018%? %?%? 3000 0a00 5000 %?%? 0000 %?%?');
    await changeDescriptorState(
        wchar ? Descriptor.audioUTOC4TD : Descriptor.audioUTOC1TD,
        DescriptorAction.close);
  }

  Future<void> eraseTrack(int track) async {
    final query = formatQuery('1840 ff01 00 201001 %w', [track]);
    await sendQuery(query);
  }

  Future<void> moveTrack(int source, int dest) async {
    final query =
        formatQuery('1843 ff00 00 201001 %w 201001 %w', [source, dest]);
    await sendQuery(query);
  }

  Future<List<int>> _getTrackInfo(int track, int p1, int p2) async {
    await changeDescriptorState(
        Descriptor.audioContentsTD, DescriptorAction.openRead);
    final query =
        formatQuery('1806 02201001 %w %w %w ff00 00000000', [track, p1, p2]);
    final reply = await sendQuery(query);
    final res =
        scanQuery(reply, '1806 02201001 %?%? %?%? %?%? 1000 00%?0000 %x');
    await changeDescriptorState(
        Descriptor.audioContentsTD, DescriptorAction.close);
    return (res[0] as Uint8List).toList();
  }

  /// [hour, minute, second, frame] BCD-decoded.
  Future<List<int>> getTrackLength(int track) async {
    final rawValue = await _getTrackInfo(track, 0x3000, 0x0100);
    final result =
        scanQuery(rawValue, '0001 0006 0000 %B %B %B %B');
    return result.cast<int>().toList();
  }

  /// [codec, channel].
  Future<List<int>> getTrackEncoding(int track) async {
    final rawValue = await _getTrackInfo(track, 0x3080, 0x0700);
    final result = scanQuery(rawValue, '8007 0004 0110 %b %b');
    return result.cast<int>().toList();
  }

  Future<int> getTrackFlags(int track) async {
    await changeDescriptorState(
        Descriptor.audioContentsTD, DescriptorAction.openRead);
    final query = formatQuery('1806 01201001 %w ff00 00010008', [track]);
    final reply = await sendQuery(query);
    final res =
        scanQuery(reply, '1806 01201001 %?%? 10 00 00010008 %b');
    await changeDescriptorState(
        Descriptor.audioContentsTD, DescriptorAction.close);
    return res[0] as int;
  }

  /// Three entries of [bcdW, b, b, b] (used/total/left).
  Future<List<List<Object>>> getDiscCapacity() async {
    await changeDescriptorState(Descriptor.rootTD, DescriptorAction.openRead);
    final query = formatQuery('1806 02101000 3080 0300 ff00 00000000');
    final reply = await sendQuery(query);
    final res = scanQuery(reply,
        '1806 02101000 3080 0300 1000 001d0000 001b %?03 0017 8000 0005 '
        '%W %B %B %B 0005 %W %B %B %B 0005 %W %B %B %B');
    final result = <List<Object>>[];
    for (var i = 0; i < 3; i++) {
      result.add(res.sublist(i * 4, i * 4 + 4));
    }
    await changeDescriptorState(Descriptor.rootTD, DescriptorAction.close);
    return result;
  }

  Future<List<int>> getRecordingParameters() async {
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.openRead);
    final query = formatQuery(
        '1809 8001 0330 8801 0030 8805 0030 8807 00 ff00 00000000');
    final reply = await sendQuery(query);
    final res = scanQuery(reply,
        '1809 8001 0330 8801 0030 8805 0030 8807 00 1000 000e0000 000c '
        '8805 0008 80e0 0110 %b %b 4000');
    await changeDescriptorState(
        Descriptor.operatingStatusBlock, DescriptorAction.close);
    return res.cast<int>().toList();
  }

  // --- track download (NetMD mode) ----------------------------------------

  /// Returns (wireformat, frames, data).
  Future<(int, int, Uint8List)> saveTrackToArray(int track,
      {void Function(int total, int done)? progress}) async {
    final query = formatQuery(
        '1800 080046 f003010330 ff00 1001 %w', [track + 1]);
    final reply = await sendQuery(query, acceptInterim: true);
    final res = scanQuery(
        reply, '1800 080046 f0030103 300000 1001 %w %b %d');
    final frames = res[0] as int;
    final codec = res[1] as int;
    final length = res[2] as int;
    final result = await netMd.readBulk(length, progress: progress);
    final reply2 = await readReply();
    scanQuery(reply2, '1800 080046 f003010330 0000 1001 %?%? %?%?');
    await sleepMs(500);
    return (codec & 0x06, frames, result);
  }

  // --- secure session / P2 upload -----------------------------------------

  Future<void> disableNewTrackProtection(int val) async {
    final query = formatQuery('1800 080046 f0030103 2b ff %w', [val]);
    final reply = await sendQuery(query);
    scanQuery(reply, '1800 080046 f0030103 2b 00 %?%?');
  }

  Future<void> enterSecureSession() async {
    final query = formatQuery('1800 080046 f0030103 80 ff');
    final reply = await sendQuery(query);
    scanQuery(reply, '1800 080046 f0030103 80 00');
  }

  Future<void> leaveSecureSession() async {
    final query = formatQuery('1800 080046 f0030103 81 ff');
    final reply = await sendQuery(query);
    scanQuery(reply, '1800 080046 f0030103 81 00');
  }

  Future<void> enterHiMDMode() async {
    final query = formatQuery('1800 080046 f0030104 82 ff');
    final reply = await sendQuery(query);
    scanQuery(reply, '1800 080046 f0030104 82 00');
  }

  Future<Uint8List> getLeafID() async {
    final query = formatQuery('1800 080046 f0030103 11 ff');
    final reply = await sendQuery(query);
    final res = scanQuery(reply, '1800 080046 f0030103 11 00 %*');
    return res[0] as Uint8List;
  }

  Future<void> sendKeyData(int ekbid, List<Uint8List> keychain, int depth,
      Uint8List ekbsignature) async {
    final chainlen = keychain.length;
    final databytes = 16 + 16 * chainlen + 24;
    for (final key in keychain) {
      if (key.length != 16) {
        throw NetMDError(
            'Each key in the chain needs to have 16 bytes; this one has ${key.length}');
      }
    }
    if (depth < 1 || depth > 63) throw NetMDError('Supplied depth is invalid');
    if (ekbsignature.length != 24) {
      throw NetMDError('Supplied EKB signature length wrong');
    }
    final keychains = concatUint8Lists(keychain);
    final query = formatQuery(
        '1800 080046 f0030103 12 ff %w 0000 %w %d %d %d 00000000 %* %*',
        [databytes, databytes, chainlen, depth, ekbid, keychains, ekbsignature]);
    final reply = await sendQuery(query);
    scanQuery(reply, '1800 080046 f0030103 12 01 %?%? %?%?%?%?');
  }

  Future<Uint8List> sessionKeyExchange(Uint8List hostnonce) async {
    if (hostnonce.length != 8) {
      throw NetMDError('Supplied host nonce length wrong');
    }
    final query = formatQuery('1800 080046 f0030103 20 ff 000000 %*',
        [hostnonce]);
    final reply = await sendQuery(query);
    final res = scanQuery(reply, '1800 080046 f0030103 20 %? 000000 %#');
    return res[0] as Uint8List;
  }

  Future<void> sessionKeyForget() async {
    final query = formatQuery('1800 080046 f0030103 21 ff 000000');
    final reply = await sendQuery(query);
    scanQuery(reply, '1800 080046 f0030103 21 00 000000');
  }

  Future<void> setupDownload(Uint8List contentid, Uint8List keyenckey,
      String hexSessionKey) async {
    if (contentid.length != 20) {
      throw NetMDError('Supplied Content ID length wrong');
    }
    if (keyenckey.length != 8) {
      throw NetMDError('Supplied Key Encryption Key length wrong');
    }
    if (hexSessionKey.length != 16) {
      throw NetMDError('Supplied Session Key length wrong');
    }
    final message = concatUint8Lists(
        [Uint8List.fromList([1, 1, 1, 1]), contentid, keyenckey]);
    final encrypted = desCbc(hexToBytes(hexSessionKey),
        Uint8List(8), message, forEncryption: true);
    final query = formatQuery('1800 080046 f0030103 22 ff 0000 %*',
        [encrypted]);
    final reply = await sendQuery(query);
    scanQuery(reply, '1800 080046 f0030103 22 00 0000');
  }

  Future<List<Object>> commitTrack(int tracknum, String hexSessionKey) async {
    if (hexSessionKey.length != 16) {
      throw NetMDError('Supplied Session Key length wrong');
    }
    final authentication =
        desEcb(hexToBytes(hexSessionKey), Uint8List(8), forEncryption: true);
    final query = formatQuery('1800 080046 f0030103 48 ff 00 1001 %w %*',
        [tracknum, authentication]);
    final reply = await sendQuery(query);
    return scanQuery(reply, '1800 080046 f0030103 48 00 00 1001 %?%?');
  }

  /// Streams [packets] over bulk-out; returns (frames, contentId, uuid-ish).
  Future<List<Object>> sendTrack(
    int wireformat,
    int discformat,
    int frames,
    int pktSize,
    Stream<TrackPacket> packets,
    String hexSessionKey, {
    void Function({required int totalBytes, required int writtenBytes})?
        progressCallback,
  }) async {
    if (hexSessionKey.length != 16) {
      throw NetMDError('Supplied Session Key length wrong');
    }
    await sleepMs(200); // The sharps are slow...
    final totalBytes = pktSize + 24;
    final query = formatQuery(
        '1800 080046 f0030103 28 ff 000100 1001 ffff 00 %b %b %d %d',
        [wireformat, discformat, frames, totalBytes]);
    final reply = await sendQuery(query, acceptInterim: true);
    scanQuery(reply,
        '1800 080046 f0030103 28 00 000100 1001 %?%? 00 %*');
    await sleepMs(200);

    var packetCount = 0;
    var writtenBytes = 0;
    await for (final p in packets) {
      progressCallback
          ?.call(totalBytes: totalBytes, writtenBytes: writtenBytes);
      Uint8List binpack;
      if (packetCount == 0) {
        // Big-endian length prefix on all hosts (netmd-js isBigEndian dance).
        binpack = concatUint8Lists([
          Uint8List.fromList([0, 0, 0, 0]),
          Uint8List.fromList(
              [(pktSize >> 24) & 0xff, (pktSize >> 16) & 0xff,
               (pktSize >> 8) & 0xff, pktSize & 0xff]),
          p.key,
          p.iv,
          p.data,
        ]);
      } else {
        binpack = p.data;
      }
      await netMd.writeBulk(binpack);
      packetCount += 1;
      writtenBytes += p.data.length;
    }
    progressCallback?.call(totalBytes: totalBytes, writtenBytes: writtenBytes);
    final replyData = await readReply();
    await netMd.getReplyLength();
    final res = scanQuery(replyData,
        '1800 080046 f0030103 28 00 000100 1001 %w 00 %?%? %?%?%?%? '
        '%?%?%?%? %*');
    final decrypted = desCbc(hexToBytes(hexSessionKey), Uint8List(8),
        res[1] as Uint8List, forEncryption: false);
    final replydata = utf8.decode(decrypted);
    return [
      res[0] as int,
      tsSubstring(replydata, 0, 8),
      tsSubstring(replydata, 12, 32),
    ];
  }

  Future<String> getTrackUUID(int track) async {
    final query = formatQuery('1800 080046 f0030103 23 ff 1001 %w', [track]);
    final reply = await sendQuery(query);
    final res =
        scanQuery(reply, '1800 080046 f0030103 23 00 1001 %?%? %*');
    return String.fromCharCodes((res[0] as Uint8List).toList());
  }

  Future<void> terminate() async {
    final query = formatQuery('1800 080046 f0030103 2a ff00');
    await sendQuery(query);
  }

  Future<void> acquire() async {
    final query = formatQuery('ff 010c ffff ffff ffff ffff ffff ffff');
    final reply = await sendQuery(query);
    scanQuery(reply, 'ff 010c ffff ffff ffff ffff ffff ffff');
  }

  Future<void> release() async {
    final query = formatQuery('ff 0100 ffff ffff ffff ffff ffff ffff');
    final reply = await sendQuery(query);
    scanQuery(reply, 'ff 0100 ffff ffff ffff ffff ffff ffff');
  }
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
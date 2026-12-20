// Port of the remote encoder (encoders/remote-encoder): POST multipart to
// {address}/transcode?type=...&applyReplaygain=...; response is ATRAC-WAVE,
// header stripped via getATRACWAVEncoding. PCM/MP3 fall back to ffmpeg.

import 'dart:io';
import 'dart:typed_data';

import 'encoder_api.dart';
import 'ffmpeg_encoder.dart';

const _kMaxTries = 3;

class RemoteEncoder {
  RemoteEncoder({this.address = 'https://atrac.minidisc.wiki/'});

  final String address;
  final FfmpegEncoder ffmpeg = FfmpegEncoder();

  static const customParamAddress = 'address';
  static const defaultAddress = 'https://atrac.minidisc.wiki/';

  Future<Uint8List> transcode(
    Uint8List source,
    String fileName,
    AudioEncoderV1ExportParams parameters, {
    TranscodeCallback? callback,
  }) async {
    if ([ExportCodec.pcm, ExportCodec.mp3].contains(parameters.format.codec)) {
      return ffmpeg.transcode(source, fileName, parameters,
          callback: callback);
    }

    final base = Uri.parse(address);
    var path = base.path;
    if (!path.endsWith('/')) path += '/';
    final uri = base.replace(
      path: '${path}transcode',
      queryParameters: {
        'type': _encoderFormat(parameters),
        if (parameters.enableReplayGain != null)
          'applyReplaygain': parameters.enableReplayGain.toString(),
      },
    );

    final boundary = '----wmdBoundary${DateTime.now().microsecondsSinceEpoch}';
    final body = BytesBuilder();
    body.add('--$boundary\r\n'.codeUnits);
    body.add(
        'Content-Disposition: form-data; name="file"; '
        'filename="$fileName"\r\n'.codeUnits);
    body.add('Content-Type: application/octet-stream\r\n\r\n'.codeUnits);
    body.add(source);
    body.add('\r\n--$boundary--\r\n'.codeUnits);

    Object? lastError;
    for (var i = 0; i < _kMaxTries; i++) {
      try {
        callback?.call(stage: 'sending', progress: 0, total: 2);
        final client = HttpClient();
        final req = await client.openUrl('POST', uri);
        req.headers.contentType = ContentType('multipart', 'form-data',
            parameters: {'boundary': boundary});
        req.add(body.toBytes());
        final resp = await req.close();
        final content =
            await resp.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c));
        client.close(force: true);
        callback?.call(stage: 'receiving', progress: 1, total: 2);
        final bytes = content.toBytes();
        final encoding = getATRACWAVEncoding(bytes);
        if (encoding == null) {
          throw StateError('Server response is not ATRAC-WAVE');
        }
        callback?.call(stage: 'receiving', progress: 2, total: 2);
        return Uint8List.sublistView(bytes, encoding.headerLength);
      } catch (e) {
        lastError = e;
      }
    }
    throw StateError('Encoding error! ($lastError)');
  }

  static String _encoderFormat(AudioEncoderV1ExportParams parameters) {
    switch (parameters.format.codec) {
      case ExportCodec.a3plus:
        const valid = [48, 64, 96, 128, 160, 192, 256, 320, 352];
        if (!valid.contains(parameters.format.bitrate)) {
          throw ArgumentError('Invalid bitrate given to encoder');
        }
        return 'PLUS${parameters.format.bitrate}';
      case ExportCodec.at3:
        switch (parameters.format.bitrate) {
          case 105:
            return 'LP105';
          case 132:
            return 'LP2';
          case 66:
            return 'LP4';
          default:
            throw ArgumentError('Invalid format given to encoder');
        }
      default:
        throw ArgumentError('Invalid format given to encoder');
    }
  }

  static String? userFriendlyStageName(String stage) => switch (stage) {
        'sending' => 'Sending...',
        'receiving' => 'Receiving...',
        _ => null,
      };

  static const support =
      EncoderSupport(state: 'perfect', gapless: false);
}
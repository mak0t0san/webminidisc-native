// Port of netmd-js utils.js helpers used by the NetMD layer:
// time/frames, title sanitize/remap (jconv-based), half/full-width helpers,
// AEA/WAV container header builders (download path).

import 'dart:convert';
import 'dart:typed_data';

import 'enums.dart';
import 'sjis.dart';

Future<void> sleepMs(int msec) =>
    Future<void>.delayed(Duration(milliseconds: msec));

/// netmd-exploits utils.findBytes: index of [needle] in [haystack] at or
/// after [offset], or -1. (The JS char-loop is indexOf-equivalent.)
int findBytes(Uint8List haystack, List<int> needle, [int offset = 0]) {
  for (var i = offset; i + needle.length <= haystack.length; i++) {
    var ok = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

Uint8List concatUint8Lists(List<Uint8List> parts) {
  final total = parts.fold<int>(0, (a, b) => a + b.length);
  final out = Uint8List(total);
  var offset = 0;
  for (final p in parts) {
    out.setRange(offset, offset + p.length, p);
    offset += p.length;
  }
  return out;
}

/// netmd-js wordToByteArray (little-endian). Non-integral values truncate,
/// exactly like JS `value & 0xff` chains.
Uint8List wordToByteArrayLe(int value, int width) {
  final b = Uint8List(width);
  for (var i = 0; i < width; i++) {
    b[i] = (value >> (8 * i)) & 0xff;
  }
  return b;
}

/// netmd-js createAeaHeader: 2048-byte AEA container header (ATRAC1/SP
/// downloads). Layout: LE32 meta size (2048) | UTF-8 name + zero pad to 256
/// | LE32 soundgroups | [channels, 0] | 8×LE32 flags | LE32 0 | LE32
/// encrypted | LE32 groupstart | zero pad to 2048.
Uint8List createAeaHeader({
  String name = '',
  int channels = 2,
  int soundgroups = 1,
  int groupstart = 0,
  int encrypted = 0,
  List<int>? flags,
}) {
  flags ??= List.filled(8, 0);
  final encodedName = utf8.encode(name);
  final header = concatUint8Lists([
    wordToByteArrayLe(2048, 4),
    Uint8List.fromList(encodedName),
    Uint8List(256 - encodedName.length),
    wordToByteArrayLe(soundgroups, 4),
    Uint8List.fromList([channels, 0]),
    for (var i = 0; i < 8; i++) wordToByteArrayLe(flags[i], 4),
    wordToByteArrayLe(0, 4),
    wordToByteArrayLe(encrypted, 4),
    wordToByteArrayLe(groupstart, 4),
  ]);
  return concatUint8Lists([header, Uint8List(2048 - header.length)]);
}

/// netmd-js createWavHeader: 60-byte RIFF "ATRAC-WAVE" header wrapping raw
/// ATRAC3 frames (LP downloads). lp2 → 192-byte frames (AT3@132), lp4 →
/// 96-byte joint-stereo frames (AT3@66). Round-trips through
/// getATRACWAVEncoding.
Uint8List createWavHeader(int format, int bytes) {
  final int bytesPerFrame;
  final int jointStereo;
  if (format == DiscFormat.lp2.value) {
    bytesPerFrame = 192;
    jointStereo = 0;
  } else if (format == DiscFormat.lp4.value) {
    bytesPerFrame = 96;
    jointStereo = 1;
  } else {
    throw ArgumentError('Cannot create WAV header for disc type $format');
  }
  final bytesPerSecond = (bytesPerFrame * 44100) / 512;
  return concatUint8Lists([
    Uint8List.fromList('RIFF'.codeUnits),
    wordToByteArrayLe(bytes + 60, 4),
    Uint8List.fromList('WAVEfmt '.codeUnits),
    wordToByteArrayLe(32, 4),
    wordToByteArrayLe(0x270, 2), // ATRAC3
    wordToByteArrayLe(2, 2), // Stereo
    wordToByteArrayLe(44100, 4),
    wordToByteArrayLe(bytesPerSecond.toInt(), 4),
    wordToByteArrayLe(bytesPerFrame * 2, 2),
    Uint8List.fromList([0, 0]),
    wordToByteArrayLe(14, 2),
    wordToByteArrayLe(1, 2),
    wordToByteArrayLe(bytesPerFrame, 4),
    wordToByteArrayLe(jointStereo, 2),
    wordToByteArrayLe(jointStereo, 2),
    wordToByteArrayLe(1, 2),
    wordToByteArrayLe(0, 2),
    Uint8List.fromList('data'.codeUnits),
    wordToByteArrayLe(bytes, 4),
  ]);
}

/// [time] is [hour, minute, second, frame]; 512 frames per second.
int timeToFrames(List<int> time) {
  if (time.length != 4) throw ArgumentError('time must have 4 entries');
  return ((time[0] * 60 + time[1]) * 60 + time[2]) * 512 + time[3];
}

String formatTimeFromFrames(int value, {bool frames = true}) {
  final f = value % 512;
  value = (value - f) ~/ 512; // sec
  final s = value % 60;
  value = (value - s) ~/ 60; // min
  final m = value % 60;
  value = (value - m) ~/ 60; // hour
  final h = value;
  String pad(int v, int len) => v.toString().padLeft(len, '0');
  return '${pad(h, 2)}:${pad(m, 2)}:${pad(s, 2)}'
      '${frames ? '+${pad(f, 3)}' : ''}';
}

const Map<String, String> kHalfToFullWidthRangeMappings = {
  '0': '０', '1': '１', '2': '２', '3': '３', '4': '４', '5': '５',
  '6': '６', '7': '７', '8': '８', '9': '９', '-': '－', '/': '／',
  ';': '；',
};

String halfWidthToFullWidthRange(String range) =>
    range.split('').map((n) => kHalfToFullWidthRangeMappings[n] ?? '').join();

/// Some characters are written as 2 bytes in the TOC (netmd-js
/// getHalfWidthTitleLength).
const Set<String> kMultiByteTitleChars = {
  'ガ', 'ギ', 'グ', 'ゲ', 'ゴ', 'ザ', 'ジ', 'ズ', 'ゼ', 'ゾ', 'ダ', 'ヂ',
  'ヅ', 'デ', 'ド', 'バ', 'パ', 'ビ', 'ピ', 'ブ', 'プ', 'ベ', 'ペ', 'ボ',
  'ポ', 'ヮ', 'ヰ', 'ヱ', 'ヵ', 'ヶ', 'ヴ', 'ヽ', 'ヾ', 'が', 'ぎ', 'ぐ',
  'げ', 'ご', 'ざ', 'じ', 'ず', 'ぜ', 'ぞ', 'だ', 'ぢ', 'づ', 'で', 'ど',
  'ば', 'ぱ', 'び', 'ぴ', 'ぶ', 'ぷ', 'べ', 'ぺ', 'ぼ', 'ぽ', 'ゎ', 'ゐ',
  'ゑ', 'ゕ', 'ゖ', 'ゔ', 'ゝ', 'ゞ',
};

int getHalfWidthTitleLength(String title) =>
    title.length +
    title
        .split('')
        .map((n) => kMultiByteTitleChars.contains(n) ? 1 : 0)
        .fold(0, (a, b) => a + b);

const Map<String, String> kFullWidthRemap = {
  '!': '！', '"': '＂', '#': '＃', '\$': '＄', '%': '％', '&': '＆',
  "'": '＇', '(': '（', ')': '）', '*': '＊', '+': '＋', ',': '，',
  '-': '－', '.': '．', '/': '／', ':': '：', ';': '；', '<': '＜',
  '=': '＝', '>': '＞', '?': '？', '@': '＠', 'A': 'Ａ', 'B': 'Ｂ',
  'C': 'Ｃ', 'D': 'Ｄ', 'E': 'Ｅ', 'F': 'Ｆ', 'G': 'Ｇ', 'H': 'Ｈ',
  'I': 'Ｉ', 'J': 'Ｊ', 'K': 'Ｋ', 'L': 'Ｌ', 'M': 'Ｍ', 'N': 'Ｎ',
  'O': 'Ｏ', 'P': 'Ｐ', 'Q': 'Ｑ', 'R': 'Ｒ', 'S': 'Ｓ', 'T': 'Ｔ',
  'U': 'Ｕ', 'V': 'Ｖ', 'W': 'Ｗ', 'X': 'Ｘ', 'Y': 'Ｙ', 'Z': 'Ｚ',
  '[': '［', '\\': '＼', ']': '］', '^': '＾', '_': '＿', '`': '｀',
  'a': 'ａ', 'b': 'ｂ', 'c': 'ｃ', 'd': 'ｄ', 'e': 'ｅ', 'f': 'ｆ',
  'g': 'ｇ', 'h': 'ｈ', 'i': 'ｉ', 'j': 'ｊ', 'k': 'ｋ', 'l': 'ｌ',
  'm': 'ｍ', 'n': 'ｎ', 'o': 'ｏ', 'p': 'ｐ', 'q': 'ｑ', 'r': 'ｒ',
  's': 'ｓ', 't': 'ｔ', 'u': 'ｕ', 'v': 'ｖ', 'w': 'ｗ', 'x': 'ｘ',
  'y': 'ｙ', 'z': 'ｚ', '{': '｛', '|': '｜', '}': '｝', '~': '～',
  ' ': '　', '0': '０', '1': '１', '2': '２', '3': '３', '4': '４',
  '5': '５', '6': '６', '7': '７', '8': '８', '9': '９', 'ｧ': 'ァ',
  'ｱ': 'ア', 'ｨ': 'ィ', 'ｲ': 'イ', 'ｩ': 'ゥ', 'ｳ': 'ウ', 'ｪ': 'ェ',
  'ｴ': 'エ', 'ｫ': 'ォ', 'ｵ': 'オ', 'ｶ': 'カ', 'ｶﾞ': 'ガ', 'ｷ': 'キ',
  'ｷﾞ': 'ギ', 'ｸ': 'ク', 'ｸﾞ': 'グ', 'ｹ': 'ケ', 'ｹﾞ': 'ゲ', 'ｺ': 'コ',
  'ｺﾞ': 'ゴ', 'ｻ': 'サ', 'ｻﾞ': 'ザ', 'ｼ': 'シ', 'ｼﾞ': 'ジ', 'ｽ': 'ス',
  'ｽﾞ': 'ズ', 'ｾ': 'セ', 'ｾﾞ': 'ゼ', 'ｿ': 'ソ', 'ｿﾞ': 'ゾ', 'ﾀ': 'タ',
  'ﾀﾞ': 'ダ', 'ﾁ': 'チ', 'ﾁﾞ': 'ヂ', 'ｯ': 'ッ', 'ﾂ': 'ツ', 'ﾂﾞ': 'ヅ',
  'ﾃ': 'テ', 'ﾃﾞ': 'デ', 'ﾄ': 'ト', 'ﾄﾞ': 'ド', 'ﾅ': 'ナ', 'ﾆ': 'ニ',
  'ﾇ': 'ヌ', 'ﾈ': 'ネ', 'ﾉ': 'ノ', 'ﾊ': 'ハ', 'ﾊﾞ': 'バ', 'ﾊﾟ': 'パ',
  'ﾋ': 'ヒ', 'ﾋﾞ': 'ビ', 'ﾋﾟ': 'ピ', 'ﾌ': 'フ', 'ﾌﾞ': 'ブ', 'ﾌﾟ': 'プ',
  'ﾍ': 'ヘ', 'ﾍﾞ': 'ベ', 'ﾍﾟ': 'ペ', 'ﾎ': 'ホ', 'ﾎﾞ': 'ボ', 'ﾎﾟ': 'ポ',
  'ﾏ': 'マ', 'ﾐ': 'ミ', 'ﾑ': 'ム', 'ﾒ': 'メ', 'ﾓ': 'モ', 'ｬ': 'ャ',
  'ﾔ': 'ヤ', 'ｭ': 'ュ', 'ﾕ': 'ユ', 'ｮ': 'ョ', 'ﾖ': 'ヨ', 'ﾗ': 'ラ',
  'ﾘ': 'リ', 'ﾙ': 'ル', 'ﾚ': 'レ', 'ﾛ': 'ロ', 'ﾜ': 'ワ', 'ｦ': 'ヲ',
  'ﾝ': 'ン', 'ｰ': 'ー', 'ヮ': 'ヮ', 'ヰ': 'ヰ', 'ヱ': 'ヱ', 'ヵ': 'ヵ',
  'ヶ': 'ヶ', 'ｳﾞ': 'ヴ', 'ヽ': 'ヽ', 'ヾ': 'ヾ', '･': '・', '｢': '「',
  '｣': '」', '｡': '。', '､': '、',
};

const Map<String, String> kFullWidthRemapRu = {
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ё': 'e',
  'ж': 'zh', 'з': 'z', 'и': 'i', 'й': 'i', 'к': 'k', 'л': 'l', 'м': 'm',
  'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u',
  'ф': 'f', 'х': 'kh', 'ц': 'tc', 'ч': 'ch', 'ш': 'sh', 'щ': 'shch',
  'ъ': '', 'ы': 'y', 'ь': "'", 'э': 'e', 'ю': 'iu', 'я': 'ia',
  'А': 'A', 'Б': 'B', 'В': 'V', 'Г': 'G', 'Д': 'D', 'Е': 'E', 'Ё': 'E',
  'Ж': 'Zh', 'З': 'Z', 'И': 'I', 'Й': 'I', 'К': 'K', 'Л': 'L', 'М': 'M',
  'Н': 'N', 'О': 'O', 'П': 'P', 'Р': 'R', 'С': 'S', 'Т': 'T', 'У': 'U',
  'Ф': 'F', 'Х': 'Kh', 'Ц': 'Tc', 'Ч': 'Ch', 'Ш': 'Sh', 'Щ': 'Shch',
  'Ъ': '', 'Ы': 'Y', 'Ь': "'", 'Э': 'E', 'Ю': 'Iu', 'Я': 'Ia',
};

const Map<String, String> kFullWidthRemapDe = {
  'Ä': 'Ae', 'ä': 'ae', 'Ö': 'Oe', 'ö': 'oe', 'Ü': 'Ue', 'ü': 'ue',
  'ß': 'ss',
};

// Half-width mapping table (sanitizeHalfWidthTitle).
const Map<String, String> kHalfWidthMappings = {
  '－': '-', 'ｰ': '-', 'ァ': 'ｧ', 'ア': 'ｱ', 'ィ': 'ｨ', 'イ': 'ｲ',
  'ゥ': 'ｩ', 'ウ': 'ｳ', 'ェ': 'ｪ', 'エ': 'ｴ', 'ォ': 'ｫ', 'オ': 'ｵ',
  'カ': 'ｶ', 'ガ': 'ｶﾞ', 'キ': 'ｷ', 'ギ': 'ｷﾞ', 'ク': 'ｸ', 'グ': 'ｸﾞ',
  'ケ': 'ｹ', 'ゲ': 'ｹﾞ', 'コ': 'ｺ', 'ゴ': 'ｺﾞ', 'サ': 'ｻ', 'ザ': 'ｻﾞ',
  'シ': 'ｼ', 'ジ': 'ｼﾞ', 'ス': 'ｽ', 'ズ': 'ｽﾞ', 'セ': 'ｾ', 'ゼ': 'ｾﾞ',
  'ソ': 'ｿ', 'ゾ': 'ｿﾞ', 'タ': 'ﾀ', 'ダ': 'ﾀﾞ', 'チ': 'ﾁ', 'ヂ': 'ﾁﾞ',
  'ッ': 'ｯ', 'ツ': 'ﾂ', 'ヅ': 'ﾂﾞ', 'テ': 'ﾃ', 'デ': 'ﾃﾞ', 'ト': 'ﾄ',
  'ド': 'ﾄﾞ', 'ナ': 'ﾅ', 'ニ': 'ﾆ', 'ヌ': 'ﾇ', 'ネ': 'ﾈ', 'ノ': 'ﾉ',
  'ハ': 'ﾊ', 'バ': 'ﾊﾞ', 'パ': 'ﾊﾟ', 'ヒ': 'ﾋ', 'ビ': 'ﾋﾞ', 'ピ': 'ﾋﾟ',
  'フ': 'ﾌ', 'ブ': 'ﾌﾞ', 'プ': 'ﾌﾟ', 'ヘ': 'ﾍ', 'ベ': 'ﾍﾞ', 'ペ': 'ﾍﾟ',
  'ホ': 'ﾎ', 'ボ': 'ﾎﾞ', 'ポ': 'ﾎﾟ', 'マ': 'ﾏ', 'ミ': 'ﾐ', 'ム': 'ﾑ',
  'メ': 'ﾒ', 'モ': 'ﾓ', 'ャ': 'ｬ', 'ヤ': 'ﾔ', 'ュ': 'ｭ', 'ユ': 'ﾕ',
  'ョ': 'ｮ', 'ヨ': 'ﾖ', 'ラ': 'ﾗ', 'リ': 'ﾘ', 'ル': 'ﾙ', 'レ': 'ﾚ',
  'ロ': 'ﾛ', 'ワ': 'ﾜ', 'ヲ': 'ｦ', 'ン': 'ﾝ', 'ー': '-', 'ヮ': 'ヮ',
  'ヰ': 'ヰ', 'ヱ': 'ヱ', 'ヵ': 'ヵ', 'ヶ': 'ヶ', 'ヴ': 'ｳﾞ', 'ヽ': 'ヽ',
  'ヾ': 'ヾ', '・': '･', '「': '｢', '」': '｣', '。': '｡', '、': '､',
  '！': '!', '＂': '"', '＃': '#', '＄': '\$', '％': '%', '＆': '&',
  '＇': "'", '（': '(', '）': ')', '＊': '*', '＋': '+', '，': ',',
  '．': '.', '／': '/', '：': ':', '；': ';', '＜': '<', '＝': '=',
  '＞': '>', '？': '?', '＠': '@', 'Ａ': 'A', 'Ｂ': 'B', 'Ｃ': 'C',
  'Ｄ': 'D', 'Ｅ': 'E', 'Ｆ': 'F', 'Ｇ': 'G', 'Ｈ': 'H', 'Ｉ': 'I',
  'Ｊ': 'J', 'Ｋ': 'K', 'Ｌ': 'L', 'Ｍ': 'M', 'Ｎ': 'N', 'Ｏ': 'O',
  'Ｐ': 'P', 'Ｑ': 'Q', 'Ｒ': 'R', 'Ｓ': 'S', 'Ｔ': 'T', 'Ｕ': 'U',
  'Ｖ': 'V', 'Ｗ': 'W', 'Ｘ': 'X', 'Ｙ': 'Y', 'Ｚ': 'Z', '［': '[',
  '＼': '\\', '］': ']', '＾': '^', '＿': '_', '｀': '`', 'ａ': 'a',
  'ｂ': 'b', 'ｃ': 'c', 'ｄ': 'd', 'ｅ': 'e', 'ｆ': 'f', 'ｇ': 'g',
  'ｈ': 'h', 'ｉ': 'i', 'ｊ': 'j', 'ｋ': 'k', 'ｌ': 'l', 'ｍ': 'm',
  'ｎ': 'n', 'ｏ': 'o', 'ｐ': 'p', 'ｑ': 'q', 'ｒ': 'r', 'ｓ': 's',
  'ｔ': 't', 'ｕ': 'u', 'ｖ': 'v', 'ｗ': 'w', 'ｘ': 'x', 'ｙ': 'y',
  'ｚ': 'z', '｛': '{', '｜': '|', '｝': '}', '～': '~', '　': ' ',
  '０': '0', '１': '1', '２': '2', '３': '3', '４': '4', '５': '5',
  '６': '6', '７': '7', '８': '8', '９': '9', 'ぁ': 'ｧ', 'あ': 'ｱ',
  'ぃ': 'ｨ', 'い': 'ｲ', 'ぅ': 'ｩ', 'う': 'ｳ', 'ぇ': 'ｪ', 'え': 'ｴ',
  'ぉ': 'ｫ', 'お': 'ｵ', 'か': 'ｶ', 'が': 'ｶﾞ', 'き': 'ｷ', 'ぎ': 'ｷﾞ',
  'く': 'ｸ', 'ぐ': 'ｸﾞ', 'け': 'ｹ', 'げ': 'ｹﾞ', 'こ': 'ｺ', 'ご': 'ｺﾞ',
  'さ': 'ｻ', 'ざ': 'ｻﾞ', 'し': 'ｼ', 'じ': 'ｼﾞ', 'す': 'ｽ', 'ず': 'ｽﾞ',
  'せ': 'ｾ', 'ぜ': 'ｾﾞ', 'そ': 'ｿ', 'ぞ': 'ｿﾞ', 'た': 'ﾀ', 'だ': 'ﾀﾞ',
  'ち': 'ﾁ', 'ぢ': 'ﾁﾞ', 'っ': 'ｯ', 'つ': 'ﾂ', 'づ': 'ﾂﾞ', 'て': 'ﾃ',
  'で': 'ﾃﾞ', 'と': 'ﾄ', 'ど': 'ﾄﾞ', 'な': 'ﾅ', 'に': 'ﾆ', 'ぬ': 'ﾇ',
  'ね': 'ﾈ', 'の': 'ﾉ', 'は': 'ﾊ', 'ば': 'ﾊﾞ', 'ぱ': 'ﾊﾟ', 'ひ': 'ﾋ',
  'び': 'ﾋﾞ', 'ぴ': 'ﾋﾟ', 'ふ': 'ﾌ', 'ぶ': 'ﾌﾞ', 'ぷ': 'ﾌﾟ', 'へ': 'ﾍ',
  'べ': 'ﾍﾞ', 'ぺ': 'ﾍﾟ', 'ほ': 'ﾎ', 'ぼ': 'ﾎﾞ', 'ぽ': 'ﾎﾟ', 'ま': 'ﾏ',
  'み': 'ﾐ', 'む': 'ﾑ', 'め': 'ﾒ', 'も': 'ﾓ', 'ゃ': 'ｬ', 'や': 'ﾔ',
  'ゅ': 'ｭ', 'ゆ': 'ﾕ', 'ょ': 'ｮ', 'よ': 'ﾖ', 'ら': 'ﾗ', 'り': 'ﾘ',
  'る': 'ﾙ', 'れ': 'ﾚ', 'ろ': 'ﾛ', 'わ': 'ﾜ', 'を': 'ｦ', 'ん': 'ﾝ',
  'ゎ': 'ヮ', 'ゐ': 'ヰ', 'ゑ': 'ヱ', 'ゕ': 'ヵ', 'ゖ': 'ヶ', 'ゔ': 'ｳﾞ',
  'ゝ': 'ヽ', 'ゞ': 'ヾ',
};

/// Approximation of package:diacritics `remove` (NFD + strip combining marks
/// + Latin base substitution). Fallback-path fidelity only.
String removeDiacritics(String input) {
  final sb = StringBuffer();
  for (final r in input.runes) {
    if (_isCombiningMark(r)) continue;
    final base = _latinBaseMap[r];
    sb.writeCharCode(base ?? r);
  }
  return sb.toString();
}

bool _isCombiningMark(int r) =>
    (0x0300 <= r && r <= 0x036F) ||
    (0x1AB0 <= r && r <= 0x1AFF) ||
    (0x1DC0 <= r && r <= 0x1DFF) ||
    (0x20D0 <= r && r <= 0x20FF) ||
    (0xFE20 <= r && r <= 0xFE2F);

final Map<int, int> _latinBaseMap = () {
  final m = <int, int>{};
  const ranges = <List<int>>[
    [0xC0, 0xC5, 0x41], [0xC7, 0xCB, 0x43], [0xCC, 0xCF, 0x49],
    [0xD1, 0xD6, 0x4E], [0xD9, 0xDD, 0x55], [0xE0, 0xE5, 0x61],
    [0xE7, 0xEB, 0x63], [0xEC, 0xEF, 0x69], [0xF1, 0xF6, 0x6E],
    [0xF9, 0xFD, 0x75],
  ];
  for (final range in ranges) {
    final lo = range[0], hi = range[1], base = range[2];
    for (var r = lo; r <= hi; r++) {
      m[r] = base + (r - lo);
    }
  }
  m[0xC6] = 0x41; m[0xE6] = 0x61; // AE/ae
  m[0xD0] = 0x44; m[0xF0] = 0x64; // D/d (eth)
  m[0xD8] = 0x4F; m[0xF8] = 0x6F; // O/O
  m[0xDE] = 0x54; m[0xFE] = 0x74; // TH/th
  m[0xC3] = 0x41; m[0xE3] = 0x61; // Ã/ã etc. covered by ranges
  m[0x40] = 0x40;
  return m;
}();

String aggressiveSanitizeTitle(String title) => removeDiacritics(title)
    .split('')
    .where((c) => c.codeUnitAt(0) <= 0x7F)
    .join();

/// Port of netmd-js sanitizeHalfWidthTitle (dakuten flattening + half-width
/// mapping + SJIS length guard).
String sanitizeHalfWidthTitle(String title) {
  const dakutenPossibleBase =
      'かきくけこさしすせそたちつてとカキクケコサシスセソタチツテト';
  const handakutenPossible = 'はひふへほハヒフヘホ';
  final dakutenPossible =
      dakutenPossibleBase.split('') + handakutenPossible.split('');

  // Flatten (han)dakuten-qualified chars into precomposed ones.
  final dakutenFix = <String>[];
  var type = 0; // 0 normal, 1 dakuten, 2 handakuten
  for (final char
      in sanitizeFullWidthTitle(title, justRemap: true).split('').reversed) {
    // netmd-js switch fallthrough semantics: dakuten check, then
    // handakuten check, then the char-type switch.
    if (type == 1 && dakutenPossible.contains(char)) {
      dakutenFix.add(String.fromCharCode(char.codeUnitAt(0) + 1));
      type = 0;
    } else if ((type == 1 || type == 2) && handakutenPossible.contains(char)) {
      dakutenFix.add(String.fromCharCode(char.codeUnitAt(0) + 2));
      type = 0;
    } else {
      switch (char) {
        case '゛':
        case '゙':
        case '￞':
          type = 1;
          break;
        case '゜':
        case 'ﾟ':
        case '￟':
          type = 2;
          break;
        default:
          type = 0;
          dakutenFix.add(char);
          break;
      }
    }
  }
  title = dakutenFix.reversed.join();

  final allowedHalfWidthKana = kHalfWidthMappings.values.toSet();
  String? check(String n) {
    final mapped = kHalfWidthMappings[n];
    if (mapped != null) return mapped;
    if (n.codeUnitAt(0) < 0x7F || allowedHalfWidthKana.contains(n)) return n;
    return null;
  }

  final newTitle = title.split('').map((c) {
    return check(c) ?? check(removeDiacritics(c)) ?? ' ';
  }).join();

  // Disc can corrupt if encoded byte count != expected half-width length.
  final sjisEncoded = encodeToSJIS(newTitle);
  if (sjisEncoded.length != getHalfWidthTitleLength(title)) {
    return aggressiveSanitizeTitle(title); // Fallback
  }
  return newTitle;
}

/// Port of netmd-js sanitizeFullWidthTitle.
String sanitizeFullWidthTitle(String title, {bool justRemap = false}) {
  final newTitle = title
      .split('')
      .map((n) => kFullWidthRemap[n] ?? n)
      .map((n) => kFullWidthRemapRu[n] ?? n)
      .map((n) => kFullWidthRemapDe[n] ?? n)
      .join();
  if (justRemap) return newTitle;
  final sjisEncoded = encodeToSJIS(newTitle);
  // Every character in the full-width title is 2 bytes.
  if (sjisEncoded.length != title.length * 2) {
    return aggressiveSanitizeTitle(title); // Fallback
  }
  return decodeFromSJIS(sjisEncoded);
}

/// JS String.prototype.substring semantics (clamp to bounds, swap if
/// start > end) — Dart's substring does neither.
String tsSubstring(String s, int start, [int? end]) {
  var a = start.clamp(0, s.length);
  var b = (end ?? s.length).clamp(0, s.length);
  if (a > b) {
    final t = a;
    a = b;
    b = t;
  }
  return s.substring(a, b);
}
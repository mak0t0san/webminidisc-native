// Port of netmd-js query-utils.js: printf-style NetMD command serialization.
//
// Format syntax (from netmd-js):
//   <hex bytes>          literal bytes, two hex digits each (spaces ignored)
//   %>b %w %d %q         integer, big-endian by default; %> < / > override endianness
//   %s %x %z             byte array; s/z/x prefix a length (s: 2-byte len + NUL,
//                        x: 2-byte len, z: 1-byte len)
//   %*                   raw byte array, no length prefix
//   %B %W                BCD-encoded 1/2-byte number
//   scan: %? skips a byte, %# consumes the rest
//
// formatQuery encodes args into bytes; scanQuery decodes/verifies a reply.

import 'dart:typed_data';

const _typeLens = {'b': 1, 'w': 2, 'd': 4, 'q': 8};

int bcd2int(int bcd) {
  var value = 0;
  var nibble = 0;
  var v = bcd;
  while (v != 0) {
    final nibbleValue = v & 0xf;
    v = v >>> 4;
    value += nibbleValue * _pow10(nibble);
    nibble += 1;
  }
  return value;
}

int _pow10(int n) {
  var r = 1;
  for (var i = 0; i < n; i++) {
    r *= 10;
  }
  return r;
}

int int2bcd(int value, [int length = 1]) {
  if (length > 4) throw ArgumentError('Unsupported length. Max allowed is 4');
  if (value > _pow10(length * 2) - 1) {
    throw ArgumentError('Value $value cannot fit in $length bytes in BCD');
  }
  var bcd = 0;
  var nibble = 0;
  var v = value;
  while (v != 0) {
    final q = v ~/ 10;
    final r = v % 10;
    v = q;
    bcd |= r << (4 * nibble);
    nibble += 1;
  }
  return bcd;
}

/// Encodes [args] per [format] into a command buffer.
Uint8List formatQuery(String format, [List<Object?> args = const []]) {
  final result = <int>[];
  String? half; // pending high hex digit
  var endiannessOverride = 0; // 0 none, 1 '<', 2 '>'
  final argStack = List.of(args);
  var escaped = false;

  for (final rune in format.codeUnits) {
    final char = String.fromCharCode(rune);
    if (escaped) {
      if (endiannessOverride == 0 && (char == '<' || char == '>')) {
        endiannessOverride = char == '<' ? 1 : 2;
        continue;
      }
      escaped = false;
      if (argStack.isEmpty) {
        throw FormatException('formatQuery: too few args for format: $format');
      }
      final value = argStack.removeAt(0);
      if (_typeLens.containsKey(char)) {
        final len = _typeLens[char]!;
        final numValue = (value as num).toInt();
        for (var byte = len - 1; byte >= 0; byte--) {
          final b = endiannessOverride == 1 ? len - 1 - byte : byte;
          result.add((numValue >> (b * 8)) & 0xff);
        }
        endiannessOverride = 0;
      } else if (char == 'x' || char == 's' || char == 'z') {
        final bytes = value as Uint8List;
        var bufferLength = bytes.length;
        if (char == 's') bufferLength += 1;
        if (char != 'z') result.add((bufferLength >> 8) & 0xff);
        result.add(bufferLength & 0xff);
        result.addAll(bytes);
        if (char == 's') result.add(0);
      } else if (char == '*') {
        result.addAll(value as Uint8List);
      } else if (char == 'B' || char == 'W') {
        final converted = int2bcd((value as num).toInt());
        if (char == 'W') result.add((converted >> 8) & 0xff);
        result.add(converted & 0xff);
      } else {
        throw FormatException('Unrecognized format char $char');
      }
      continue;
    }
    if (char == '%') {
      if (half != null) throw FormatException('Expected "half" to be null');
      escaped = true;
      continue;
    }
    if (char == ' ') continue;
    if (half == null) {
      half = char;
    } else {
      result.add(int.parse('$half$char', radix: 16));
      half = null;
    }
  }
  return Uint8List.fromList(result);
}

/// Decodes [query] bytes per [format], verifying literal bytes.
/// Returns a list of `int` (numbers/BCD) and `Uint8List` (byte specs).
List<Object> scanQuery(List<int> query, String format) {
  final result = <Object>[];
  var inputStack = List.of(query);
  String? half;
  var endiannessOverride = 0;
  var escaped = false;
  final initialLength = inputStack.length;

  // JS Array.shift() on empty returns undefined; mirror that with null so
  // trailing %? after a length-prefixed %x consumes nothing, like netmd-js.
  int? shift() {
    if (inputStack.isEmpty) return null;
    return inputStack.removeAt(0);
  }

  for (final rune in format.codeUnits) {
    final char = String.fromCharCode(rune);
    if (escaped) {
      if (endiannessOverride == 0 && (char == '<' || char == '>')) {
        endiannessOverride = char == '<' ? 1 : 2;
        continue;
      }
      escaped = false;
      if (char == '?') {
        shift();
        continue;
      }
      if (_typeLens.containsKey(char)) {
        final len = _typeLens[char]!;
        var value = 0;
        for (var byte = len - 1; byte >= 0; byte--) {
          final b = endiannessOverride == 1 ? len - 1 - byte : byte;
          value |= (shift() ?? 0) << (b * 8);
        }
        endiannessOverride = 0;
        result.add(value);
      } else if (char == 's' || char == 'x' || char == 'z') {
        final length = char == 'z'
            ? (shift() ?? 0)
            : ((shift() ?? 0) << 8) | (shift() ?? 0);
        final chunk =
            inputStack.sublist(0, length.clamp(0, inputStack.length));
        inputStack = inputStack.sublist(length.clamp(0, inputStack.length));
        result.add(Uint8List.fromList(chunk));
      } else if (char == '*') {
        final rest = inputStack;
        inputStack = <int>[];
        result.add(Uint8List.fromList(rest));
      } else if (char == '#') {
        final rest = inputStack;
        inputStack = <int>[];
        result.add(Uint8List.fromList(rest));
      } else if (char == 'B') {
        result.add(bcd2int(shift() ?? 0));
      } else if (char == 'W') {
        result.add(bcd2int(((shift() ?? 0) << 8) | (shift() ?? 0)));
      } else {
        throw FormatException('Unrecognized format char $char');
      }
      continue;
    }
    if (char == '%') {
      if (half != null) throw FormatException('Expected "half" to be null');
      escaped = true;
      continue;
    }
    if (char == ' ') continue;
    if (half == null) {
      half = char;
    } else {
      final inputValue = shift();
      final formatValue = int.parse('$half$char', radix: 16);
      if (formatValue != inputValue) {
        final i = initialLength - inputStack.length - 1;
        final got = inputValue == null ? 'undefined' : '$inputValue';
        throw FormatException(
            'Format and input mismatch at $i: expected $formatValue, '
            'got $got (format $format)');
      }
      half = null;
    }
  }
  if (inputStack.isNotEmpty) {
    throw FormatException('${inputStack.length} Bytes remaining to parse');
  }
  return result;
}
// Native sidecar binary resolution (ffmpeg, atracdenc).
// Dev: third_party/<dir>/win/<exe> under the package root (or WMD_NATIVE_BIN).
// Bundled (M7): next to the executable.

import 'dart:io';

String? resolveSidecar(String dir, String exe) {
  final name = Platform.isWindows ? '$exe.exe' : exe;
  final candidates = <String>[
    if (Platform.environment.containsKey('WMD_NATIVE_BIN'))
      '${Platform.environment['WMD_NATIVE_BIN']}${Platform.pathSeparator}$name',
    'third_party${Platform.pathSeparator}$dir${Platform.pathSeparator}win'
        '${Platform.pathSeparator}$name',
    '${Platform.resolvedExecutable.substring(0, Platform.resolvedExecutable.lastIndexOf(Platform.pathSeparator))}'
        '${Platform.pathSeparator}$dir${Platform.pathSeparator}$name',
  ];
  for (final c in candidates) {
    if (File(c).existsSync()) return c;
  }
  return null;
}
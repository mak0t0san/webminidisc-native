// Offline debug: expand + assemble CachedSectorBulkDownload prep_code /
// bulk_transfer_code without touching the device.
// ignore_for_file: avoid_print

import 'package:webminidisc_native/exploits/assembler.dart';
import 'package:webminidisc_native/exploits/exploit_state.dart';
import 'package:webminidisc_native/exploits/exploits.dart';
import 'package:webminidisc_native/netmd/factory.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';

Future<void> main() async {
  final esm = ExploitStateManager(
    // ignore: unused_local_variable
    _DummyIface(),
    _DummyIface2(),
    const ExploitDevice(hwid: 9, versionCode: 'S1.600', isHimd: false),
    Assembler(coreMacros),
    Assembler(coreMacros, thumb: true),
  );
  final rec = CachedSectorBulkDownload(esm);
  final store = rec.getPropertyStore(rec.allocationContext);
  for (final name in ['prep_code', 'bulk_transfer_code', 'init_code']) {
    final code = rec.getProperty(name) as String;
    final processed = esm.armAssembler.processCode(
      code,
      Map<String, Object?>.of(store),
      'S1.600',
      {},
      ((store['_macros'] as Map<String, Object?>)['*']
              as Map<String, MacroDef>),
    );
    final bytes =
        esm.armAssembler.assemble(Assembler.removeComments(processed));
    print('=== $name: ${bytes.length} bytes ===');
    print(processed);
    print('--- hex: ${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}');
  }
}

class _DummyIface implements NetMDInterface {
  @override
  noSuchMethod(Invocation i) => null;
}

class _DummyIface2 implements NetMDFactoryInterface {
  @override
  noSuchMethod(Invocation i) => null;
}

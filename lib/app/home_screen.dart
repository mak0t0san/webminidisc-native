// Home screen: device picker → device panel (status, TOC, titles,
// transport). Mirrors webminidisc's welcome + device views at M1 scope.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../netmd/enums.dart';
import '../netmd/flows.dart';
import '../netmd/models.dart';
import '../netmd/utils.dart';
import 'app_controller.dart';

String _encodingLabel(Encoding e) => switch (e) {
      Encoding.sp => 'SP',
      Encoding.lp2 => 'LP2',
      Encoding.lp4 => 'LP4',
    };

String _fmtTime(int frames) => formatTimeFromFrames(frames, frames: false);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final AppController _ctl = AppController();

  @override
  void initState() {
    super.initState();
    _ctl.refreshDevices();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctl,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('Web MiniDisc Pro (Native)'),
            actions: [
              if (_ctl.connState == ConnState.disconnected)
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Rescan devices',
                  onPressed: _ctl.refreshDevices,
                ),
              if (_ctl.connState == ConnState.connected)
                IconButton(
                  icon: const Icon(Icons.eject),
                  tooltip: 'Disconnect',
                  onPressed: _ctl.disconnect,
                ),
            ],
          ),
          body: Column(
            children: [
              if (_ctl.error != null)
                MaterialBanner(
                  backgroundColor: Colors.red.shade900,
                  content: Text(_ctl.error!),
                  actions: [
                    TextButton(
                      onPressed: _ctl.clearError,
                      child: const Text('DISMISS'),
                    ),
                  ],
                ),
              Expanded(
                child: _ctl.connState == ConnState.connected
                    ? _DevicePanel(ctl: _ctl)
                    : _WelcomeView(ctl: _ctl),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _WelcomeView extends StatelessWidget {
  const _WelcomeView({required this.ctl});

  final AppController ctl;

  @override
  Widget build(BuildContext context) {
    final devices = ctl.devices;
    if (ctl.connState == ConnState.connecting) {
      return const Center(child: CircularProgressIndicator());
    }
    if (devices.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('No NetMD device found.'),
            const SizedBox(height: 8),
            const Text('Connect a device and rescan.'),
          ],
        ),
      );
    }
    return ListView(
      children: [
        for (final d in devices)
          ListTile(
            leading: const Icon(Icons.album),
            title: Text(d.deviceId?.name ?? d.productName),
            subtitle: Text(
                '${d.vendorId.toRadixString(16).padLeft(4, '0')}:'
                '${d.productId.toRadixString(16).padLeft(4, '0')}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => ctl.connect(d),
          ),
      ],
    );
  }
}

class _DevicePanel extends StatelessWidget {
  const _DevicePanel({required this.ctl});

  final AppController ctl;

  @override
  Widget build(BuildContext context) {
    final device = ctl.device;
    final status = ctl.status;
    final disc = ctl.disc;
    final busy = ctl.busy;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // --- device + status header ------------------------------------
        Text(
          device?.deviceId?.name ?? device?.productName ?? '',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (ctl.netMdLevel != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('NetMD Level ${ctl.netMdLevel}',
                style: Theme.of(context).textTheme.bodySmall),
          ),
        const SizedBox(height: 12),
        if (status != null) _StatusCard(status: status, disc: disc),
        const SizedBox(height: 12),

        // --- disc title --------------------------------------------------
        Row(
          children: [
            Expanded(
              child: Text(
                disc == null
                    ? '—'
                    : (disc.fullWidthTitle?.isNotEmpty == true
                        ? disc.fullWidthTitle!
                        : disc.title),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.edit),
              tooltip: 'Edit disc title',
              onPressed: busy || disc == null
                  ? null
                  : () => _editDiscTitle(context, ctl, disc),
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh TOC',
              onPressed: busy ? null : ctl.refreshToc,
            ),
          ],
        ),
        if (disc != null)
          Text(
            '${_fmtTime(disc.leftFrames)} left of ${_fmtTime(disc.totalFrames)}'
            '${disc.writeProtected ? '  (write protected)' : ''}'
            '${disc.writable ? '' : '  (not writable)'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (disc != null) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
              value: disc.totalFrames == 0
                  ? 0
                  : disc.usedFrames / disc.totalFrames),
        ],
        const SizedBox(height: 8),

        // --- upload audio --------------------------------------------------
        Row(
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.note_add),
              label: const Text('Add tracks'),
              // Web parity: the upload FAB is gated by the trackUpload
              // capability, not by the disc writable flag.
              onPressed: busy || disc == null
                  ? null
                  : () => _uploadDialog(context, ctl),
            ),
            if (ctl.progressText != null) ...[
              const SizedBox(width: 12),
              Expanded(
                child: Text(ctl.progressText!,
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),

        // --- transport controls -----------------------------------------
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              icon: const Icon(Icons.skip_previous),
              tooltip: 'Previous track',
              onPressed: busy ? null : ctl.previousTrack,
            ),
            IconButton(
              icon: const Icon(Icons.play_arrow),
              tooltip: 'Play',
              onPressed: busy ? null : ctl.play,
            ),
            IconButton(
              icon: const Icon(Icons.pause),
              tooltip: 'Pause',
              onPressed: busy ? null : ctl.pause,
            ),
            IconButton(
              icon: const Icon(Icons.skip_next),
              tooltip: 'Next track',
              onPressed: busy ? null : ctl.nextTrack,
            ),
            const SizedBox(width: 24),
            OutlinedButton.icon(
              icon: const Icon(Icons.delete_sweep),
              label: const Text('Erase disc'),
              onPressed: busy ? null : ctl.eraseDisc,
            ),
          ],
        ),
        const SizedBox(height: 12),

        // --- factory / exploit actions (web factory-topmenu parity) --------
        _FactorySection(ctl: ctl, busy: busy),
        const SizedBox(height: 12),

        // --- track table -------------------------------------------------
        if (disc == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else
          for (final group in disc.groups) ...[
            if (group.title != null && group.title!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text('Group: ${group.title}',
                    style: Theme.of(context).textTheme.titleSmall),
              ),
            for (final t in group.tracks)
              _TrackRow(track: t, busy: busy, ctl: ctl),
          ],
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.status, this.disc});

  final DeviceStatus status;
  final NetMdDisc? disc;

  @override
  Widget build(BuildContext context) {
    final time = status.time;
    final timeStr = time == null
        ? ''
        : '${time.minute.toString().padLeft(2, '0')}:'
            '${time.second.toString().padLeft(2, '0')}:'
            '${time.frame.toString().padLeft(3, '0')}';
    return Card(
      child: ListTile(
        leading: Icon(status.discPresent ? Icons.album : Icons.album_outlined),
        title: Text('Disc: ${status.discPresent ? 'present' : 'none'}'),
        subtitle: Text(
          'State: ${status.state}'
          '${status.track != null ? '  Track: ${status.track}' : ''}'
          '${timeStr.isNotEmpty ? '  Pos: $timeStr' : ''}',
        ),
      ),
    );
  }
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({required this.track, required this.busy, required this.ctl});

  final NetMdTrack track;
  final bool busy;
  final AppController ctl;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: Text('${track.index + 1}',
          style: Theme.of(context).textTheme.bodyMedium),
      title: Text(track.title),
      subtitle: track.fullWidthTitle == null || track.fullWidthTitle!.isEmpty
          ? null
          : Text(track.fullWidthTitle!,
              style: Theme.of(context).textTheme.bodySmall),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${_encodingLabel(track.encoding)} '
            '${track.channel == Channels.stereo ? 'ST' : 'MONO'}  '
            '${_fmtTime(track.durationFrames)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (track.isProtected)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(Icons.lock, size: 14),
            ),
          IconButton(
            icon: const Icon(Icons.edit, size: 16),
            tooltip: 'Edit track title',
            onPressed: busy
                ? null
                : () => _editTrackTitle(context, ctl, track),
          ),
          IconButton(
            icon: const Icon(Icons.file_download, size: 16),
            tooltip: 'Download track',
            onPressed: busy
                ? null
                : () => _dumpTrackDialog(context, ctl, track),
          ),
        ],
      ),
    );
  }
}

Future<void> _editDiscTitle(
    BuildContext context, AppController ctl, NetMdDisc disc) async {
  final hw = TextEditingController(text: disc.title);
  final fw = TextEditingController(text: disc.fullWidthTitle ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Disc title'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
              controller: hw,
              decoration: const InputDecoration(labelText: 'Half-width')),
          const SizedBox(height: 8),
          TextField(
              controller: fw,
              decoration: const InputDecoration(labelText: 'Full-width')),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCEL')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('OK')),
      ],
    ),
  );
  if (ok == true) await ctl.setDiscTitles(hw.text, fw.text);
}

Future<void> _editTrackTitle(
    BuildContext context, AppController ctl, NetMdTrack track) async {
  final hw = TextEditingController(text: track.title);
  final fw = TextEditingController(text: track.fullWidthTitle ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Track ${track.index + 1} title'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
              controller: hw,
              decoration: const InputDecoration(labelText: 'Half-width')),
          const SizedBox(height: 8),
          TextField(
              controller: fw,
              decoration: const InputDecoration(labelText: 'Full-width')),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCEL')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('OK')),
      ],
    ),
  );
  if (ok == true) await ctl.setTrackTitles(track.index, hw.text, fw.text);
}

/// M3 dump dialog (webminidisc dump-dialog.tsx): Download / Download and
/// convert → save dialog → file write. SP/SPM land as AEA, LP as ATRAC-WAVE.
Future<void> _dumpTrackDialog(
    BuildContext context, AppController ctl, NetMdTrack track) async {
  final action = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Download track ${track.index + 1}'),
      content: const Text(
          'As your device natively supports USB audio transfer, it is '
          'possible to transfer tracks via NetMD.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL')),
        TextButton(
            onPressed: () => Navigator.pop(context, 'convert'),
            child: const Text('DOWNLOAD AND CONVERT')),
        FilledButton(
            onPressed: () => Navigator.pop(context, 'raw'),
            child: const Text('DOWNLOAD')),
      ],
    ),
  );
  if (action == null) return;

  final downloaded = await ctl.downloadTrack(track.index,
      convert: action == 'convert');
  if (downloaded == null) return;

  final fileName = createDownloadTrackName(track, downloaded.extension);
  final save = await getSaveLocation(
    suggestedName: fileName,
    acceptedTypeGroups: [
      XTypeGroup(
        label: downloaded.extension.toUpperCase(),
        extensions: [downloaded.extension],
      ),
    ],
    confirmButtonText: 'Save',
  );
  if (save == null) return;
  await File(save.path).writeAsBytes(downloaded.data);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Saved ${save.path}')),
    );
  }
}

/// M4 factory dump (web factory-topmenu parity): FirmwareDumper readFirmware
/// → save ROM (flash) bytes; sha/sizes in the snackbar.
Future<void> _dumpFirmware(BuildContext context, AppController ctl) async {
  final fw = await ctl.readFirmware();
  if (fw == null) return;
  if (!context.mounted) return;
  final save = await getSaveLocation(
    suggestedName: 'firmware.bin',
    acceptedTypeGroups: [
      const XTypeGroup(label: 'BIN', extensions: ['bin']),
    ],
    confirmButtonText: 'Save',
  );
  if (save == null) return;
  await File(save.path).writeAsBytes(fw.rom ?? fw.ram);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            'Firmware saved ${save.path} '
            '(rom ${fw.rom?.length ?? 0} B, ram ${fw.ram.length} B)'),
      ),
    );
  }
}

/// M4 factory section (web factory-topmenu.tsx parity): firmware dump,
/// UTOC flush, Tetris, service mode, disc-swap-detection and SP-speedup
/// toggles. All actions go through the shared factory session (ESM).
class _FactorySection extends StatelessWidget {
  const _FactorySection({required this.ctl, required this.busy});

  final AppController ctl;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      leading: const Icon(Icons.construction),
      title: const Text('Factory'),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.memory),
              label: const Text('Dump firmware'),
              onPressed: busy ? null : () => _dumpFirmware(context, ctl),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.save),
              label: const Text('Flush UTOC'),
              onPressed: busy ? null : ctl.flushUtcToDisc,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.videogame_asset),
              label: const Text('Tetris'),
              onPressed: busy ? null : ctl.runTetris,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.settings_suggest),
              label: const Text('Service mode'),
              onPressed: busy ? null : ctl.enterServiceMode,
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Disc-swap detection',
                    style: TextStyle(fontSize: 12)),
                Switch(
                  value: !ctl.discSwapDetectionLoaded,
                  onChanged: busy ? null : ctl.setDiscSwapDetection,
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('SP speedup', style: TextStyle(fontSize: 12)),
                Switch(
                  value: ctl.spSpeedupActive,
                  onChanged: busy ? null : ctl.setSpSpeedupActive,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

/// M2 upload dialog: webminidisc convert-dialog scope — audio file +
/// recording codec (SP/MONO/LP2/LP4) + ReplayGain + encoder selection.
Future<void> _uploadDialog(BuildContext context, AppController ctl) async {
  const codecOptions = [
    ('SP', 'SPS', 292),
    ('MONO', 'SPM', 146),
    ('LP2', 'AT3', 132),
    ('LP4', 'AT3', 66),
  ];
  const audioExts = [
    'wav', 'mp3', 'flac', 'm4a', 'aac', 'ogg', 'oga', 'wma', 'aiff', 'aif',
    'mka', 'ape', 'opus', 'wv', 'mp2', 'm4b', '3gp', 'aa3',
  ];

  final picked = await openFile(
    acceptedTypeGroups: [
      XTypeGroup(label: 'Audio', extensions: audioExts),
    ],
    confirmButtonText: 'Select',
  );
  if (picked == null) return;

  if (!context.mounted) return;
  final result = await showDialog<_UploadResult>(
    context: context,
    builder: (context) => _UploadDialog(
      defaultTitle: p.withoutExtension(p.basename(picked.path)),
      codecOptions: codecOptions,
    ),
  );
  if (result == null) return;
  await ctl.uploadAudio(
    path: picked.path,
    codec: result.codec,
    bitrate: result.bitrate,
    replayGain: result.replayGain,
    useRemote: result.useRemote,
    title: result.title,
  );
}

class _UploadResult {
  const _UploadResult({
    required this.codec,
    required this.bitrate,
    required this.replayGain,
    required this.useRemote,
    required this.title,
  });
  final String codec;
  final int bitrate;
  final bool replayGain;
  final bool useRemote;
  final String title;
}

class _UploadDialog extends StatefulWidget {
  const _UploadDialog({
    required this.defaultTitle,
    required this.codecOptions,
  });

  final String defaultTitle;
  final List<(String, String, int)> codecOptions;

  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<_UploadDialog> {
  late final TextEditingController _title =
      TextEditingController(text: widget.defaultTitle);
  int _codecIndex = 0;
  bool _replayGain = false;
  bool _useRemote = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isAt3 = widget.codecOptions[_codecIndex].$2 == 'AT3';
    return AlertDialog(
      title: const Text('Add tracks'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'Track title'),
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: [
              for (var i = 0; i < widget.codecOptions.length; i++)
                ButtonSegment(
                  value: i,
                  label: Text(widget.codecOptions[i].$1),
                ),
            ],
            selected: {_codecIndex},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _codecIndex = s.first),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            dense: true,
            value: _replayGain,
            onChanged: (v) => setState(() => _replayGain = v ?? false),
            title: const Text('ReplayGain'),
          ),
          CheckboxListTile(
            dense: true,
            value: _useRemote && isAt3,
            onChanged: isAt3
                ? (v) => setState(() => _useRemote = v ?? false)
                : null,
            title: const Text('Remote ATRAC encoder'),
            subtitle: isAt3
                ? null
                : const Text('AT3/A3+ exports only (SP/MONO use ffmpeg)'),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL')),
        FilledButton(
          onPressed: () {
            final opt = widget.codecOptions[_codecIndex];
            Navigator.pop(
              context,
              _UploadResult(
                codec: opt.$2,
                bitrate: opt.$3,
                replayGain: _replayGain,
                useRemote: _useRemote && isAt3,
                title: _title.text,
              ),
            );
          },
          child: const Text('ADD'),
        ),
      ],
    );
  }
}
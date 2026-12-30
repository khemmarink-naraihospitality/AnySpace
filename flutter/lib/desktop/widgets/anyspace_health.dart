import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'anyspace_release.dart';
import 'mac_anyspace_monitor.dart';

class AnySpaceHealth extends StatefulWidget {
  final bool allowUpdate;
  const AnySpaceHealth({super.key, required this.allowUpdate});

  @override
  State<AnySpaceHealth> createState() => _AnySpaceHealthState();
}

class _AnySpaceHealthState extends State<AnySpaceHealth> {
  AnySpaceRelease? _latest;
  String _message = 'Check NHGspace for the latest approved AnySpace release.';
  File? _downloaded;
  bool _busy = false;
  bool _monitorBusy = false;
  MacMonitorState? _monitorState;
  String _monitorText = 'Checking…';
  double? _progress;

  @override
  void initState() {
    super.initState();
    if (Platform.isMacOS) _readMonitor();
  }

  Future<void> _readMonitor() async {
    final (state, text) = await MacAnySpaceMonitor.state();
    if (!mounted) return;
    setState(() {
      _monitorState = state;
      _monitorText = text;
    });
  }

  Future<void> _enroll() async {
    setState(() => _monitorBusy = true);
    await MacAnySpaceMonitor.enroll();
    await _readMonitor();
    if (mounted) setState(() => _monitorBusy = false);
  }

  bool get _canUpdate =>
      widget.allowUpdate &&
      (Platform.isWindows || Platform.isMacOS) &&
      _latest != null &&
      compareAnySpaceVersions(_latest!.version, anySpaceProductVersion) > 0;

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _latest = null;
      _downloaded = null;
      _progress = null;
      _message = 'Checking for approved releases…';
    });
    try {
      final release = await fetchAnySpaceRelease();
      if (!mounted) return;
      setState(() {
        _latest = release;
        final comparison =
            compareAnySpaceVersions(release.version, anySpaceProductVersion);
        if (comparison > 0) {
          _message = 'A newer approved release is available.';
        } else if (comparison == 0) {
          _message = 'This is the latest approved release.';
        } else {
          _message = 'This client is newer than the published release. '
              'Downgrades are not offered.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _message = 'The approved release could not be verified. '
            'No update was offered. Try again or contact IT.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _update() async {
    final release = _latest;
    if (!_canUpdate || release == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Download AnySpace V.${release.version}?'),
        content: const Text(
          'Choose a destination folder. AnySpace checks the installer size '
          'and SHA-256 checksum before saving it. Open the installer manually '
          'only after reviewing its publisher and following your IT policy. '
          'Use the setup upgrade flow to retain your installation path.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Download')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _busy = true;
      _downloaded = null;
      _progress = null;
    });
    try {
      final folder = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Choose a folder for the AnySpace installer',
      );
      if (folder == null || !mounted) return;
      setState(() => _message = 'Downloading the approved installer…');
      final downloaded = await downloadAnySpaceInstaller(
        release,
        Directory(folder),
        onProgress: (received, total) {
          if (mounted) setState(() => _progress = received / total);
        },
      );
      if (!mounted) return;
      setState(() {
        _downloaded = downloaded;
        _message = 'Download completed. Size and SHA-256 match the NHGspace '
            'release manifest. The installer has not been run.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _message = 'The update could not be downloaded and verified. '
            'Nothing was installed. Contact IT if this persists.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openFolder() async {
    final installer = _downloaded;
    if (installer == null) return;
    try {
      final opened = await launchUrl(
        installer.parent.uri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        setState(() => _message = 'Open the saved installer folder manually.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Open the saved installer folder manually.');
      }
    }
  }

  Future<void> _openOfficialPage() async {
    try {
      final opened = await launchUrl(
        anySpaceOfficialPage,
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        setState(() => _message = 'Could not open NHGspace in your browser.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Could not open NHGspace in your browser.');
      }
    }
  }

  Widget _monitoring(BuildContext context) {
    final button = switch (_monitorState) {
      MacMonitorState.notEnrolled => 'Enroll this Mac',
      MacMonitorState.older => 'Update monitoring',
      _ => null,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Monitoring', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Text(_monitorText),
            const SizedBox(height: 12),
            const Text('Once IT has enrolled it, this Mac reports hardware, software, macOS updates, '
                'security settings and IP addresses to NHG OneSpace. From there IT can update macOS '
                'and Google Chrome, restart or shut down this Mac. Nothing else can be run on it.'),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (button != null)
                  FilledButton(
                    onPressed: _monitorBusy ? null : _enroll,
                    child: Text(button),
                  ),
                OutlinedButton.icon(
                  onPressed: _monitorBusy ? null : _readMonitor,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Health', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          if (Platform.isMacOS) _monitoring(context),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('AnySpace version',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  const Text('Current client release: V.$anySpaceProductVersion'),
                  Text(
                    'Latest approved release: '
                    '${_latest == null ? 'Not checked' : 'V.${_latest!.version}'}',
                  ),
                  const SizedBox(height: 12),
                  Text(_message),
                  if (_busy) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(value: _progress),
                  ],
                  if (_latest != null) ...[
                    const SizedBox(height: 12),
                    SelectableText('Release SHA-256: ${_latest!.sha256Hex}',
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                  if (_downloaded != null) ...[
                    const SizedBox(height: 12),
                    SelectableText(_downloaded!.path),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _openFolder,
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Open installer folder'),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _check,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Check for updates'),
                      ),
                      FilledButton.icon(
                        onPressed: !_busy && _canUpdate ? _update : null,
                        icon: const Icon(Icons.download),
                        label: const Text('Update'),
                      ),
                      if (widget.allowUpdate) TextButton(
                        onPressed: _busy ? null : _openOfficialPage,
                        child: const Text('NHGspace download page'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                      'No automatic installation. SHA-256 integrity checks '
                      'do not replace publisher signature verification.'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

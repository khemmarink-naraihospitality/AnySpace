import 'dart:io';

import 'package:path/path.dart' as p;

enum MacMonitorState { upToDate, notEnrolled, older, unavailable }

/// Monitoring on a Mac (endpoint/macos). The app only opens its windows: reporting, and taking the four
/// commands of NHG OneSpace, is done by a program of its own in the background, also while AnySpace is closed.
class MacAnySpaceMonitor {
  static const _status = '/Library/Application Support/AnySpace Endpoint/status.json';

  static bool get isEnrolled => File(_status).existsSync();

  static Future<ProcessResult?> _run(String mode) async {
    if (!Platform.isMacOS) return null;
    try {
      return await Process.run(
          p.join(p.dirname(Platform.resolvedExecutable), 'AnySpaceMonitor'), [mode]);
    } catch (_) {
      return null;
    }
  }

  /// How it stands, and a sentence that says so.
  static Future<(MacMonitorState, String)> state() async {
    final result = await _run('--status');
    final text = result == null ? '' : '${result.stdout}'.trim();
    switch (result?.exitCode) {
      case 0:
        return (MacMonitorState.upToDate, text);
      case 3:
        return (MacMonitorState.notEnrolled, text);
      case 4:
        return (MacMonitorState.older, text);
      default:
        return (MacMonitorState.unavailable, 'Monitoring is not available here. Contact IT.');
    }
  }

  /// Asks for the enrollment code, the property and an administrator's password, in windows of its own.
  /// A Mac that is enrolled already keeps its enrollment and only gets this version's background program.
  static Future<void> enroll() => _run('--enroll');
}

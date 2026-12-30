import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;

/// Native helper in the signed app bundle. No shell, remote command input or
/// elevated service. Enrollment and pausing are deliberate local IT actions.
class MacAnySpaceMonitor {
  static final MacAnySpaceMonitor instance = MacAnySpaceMonitor._();
  MacAnySpaceMonitor._();
  Timer? _timer;
  bool _busy = false;
  String get _helper =>
      p.join(p.dirname(Platform.resolvedExecutable), 'AnySpaceMonitor');

  Future<int> _run(String mode) async {
    if (!Platform.isMacOS) return 100;
    try {
      final result = await Process.run(_helper, [mode], runInShell: false);
      return result.exitCode;
    } catch (_) {
      return 100;
    }
  }

  Future<String> state() async {
    switch (await _run('--status')) {
      case 0: return 'Enrolled and enabled';
      case 2: return 'Enrolled, reporting paused';
      case 3: return 'Not enrolled';
      default: return 'Monitoring unavailable; contact IT';
    }
  }

  void start() {
    if (!Platform.isMacOS || _timer != null) return;
    _timer = Timer.periodic(const Duration(minutes: 15), (_) => report());
    report();
  }

  Future<void> report() async {
    if (_busy || !Platform.isMacOS) return;
    _busy = true;
    try {
      if (await _run('--status') == 0) await _run('--report');
    } finally { _busy = false; }
  }

  Future<int> enroll() async {
    final code = await _run('--enroll');
    if (code == 0) { start(); unawaited(report()); }
    return code;
  }

  Future<int> pause() => _run('--pause');
  Future<int> resume() async {
    final code = await _run('--resume');
    if (code == 0) { start(); unawaited(report()); }
    return code;
  }
}

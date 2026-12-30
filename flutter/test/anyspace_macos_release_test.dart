import 'package:flutter_hbb/desktop/widgets/anyspace_release.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const arm = 'https://nhgspace.com/download/AnySpace_Mac_AppleSilicon_V.4.1.0.dmg';
  const intel = 'https://nhgspace.com/download/AnySpace_Mac_Intel_V.4.1.0.dmg';
  Map<String, dynamic> manifest(String url) => {
        'schema_version': 1,
        'version': '4.1.0',
        'macos_arm64': {'url': url, 'sha256': 'a' * 64, 'size': 100},
        'macos_x64': {'url': intel, 'sha256': 'b' * 64, 'size': 100},
      };
  AnySpaceRelease read(String url, String platform) =>
      AnySpaceRelease.fromJson(manifest(url), platform: platform);

  test('each kind of Mac gets its own file', () {
    expect(read(arm, 'macos_arm64').installer.toString(), arm);
    expect(read(arm, 'macos_x64').installer.toString(), intel);
    expect(() => AnySpaceRelease.fromJson(manifest(arm)), throwsFormatException,
        reason: 'no Windows file in it');
  });
  test('another file or another address is refused', () {
    for (final url in [
      intel,
      '$arm?redirect=1',
      arm.replaceFirst('nhgspace.com', 'evil.example'),
      arm.replaceFirst('4.1.0', '4'),
      arm.replaceFirst('https', 'http'),
    ]) {
      expect(() => read(url, 'macos_arm64'), throwsFormatException);
    }
  });
}

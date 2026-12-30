import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/desktop/widgets/anyspace_release.dart';
void main() {
  Map<String,dynamic> manifest(String url) => {
    'schema_version':1,'version':'3.1.0',
    'macos_arm64':{'url':url,'sha256':List.filled(64,'a').join(),'size':100},
    'macos_x64':{'url':'https://nhgspace.com/download/AnySpace_V.3.1.0-mac-x64.dmg','sha256':List.filled(64,'b').join(),'size':100},
  };
  test('Mac release uses matching architecture only', () {
    final value=manifest('https://nhgspace.com/download/AnySpace_V.3.1.0-mac-arm64.dmg');
    expect(AnySpaceRelease.fromJson(value,platform:'macos_arm64').installer.path,endsWith('-mac-arm64.dmg'));
    expect(AnySpaceRelease.fromJson(value,platform:'macos_x64').installer.path,endsWith('-mac-x64.dmg'));
    expect(()=>AnySpaceRelease.fromJson(value),throwsFormatException);
  });
  test('Reject incorrect architecture/host and redirect paths', () {
    for(final url in ['https://nhgspace.com/download/AnySpace_V.3.1.0-mac-x64.dmg','https://evil.example/AnySpace_V.3.1.0-mac-arm64.dmg','https://nhgspace.com/download/AnySpace_V.3.1.0-mac-arm64.dmg?redirect=1']) {
      expect(()=>AnySpaceRelease.fromJson(manifest(url),platform:'macos_arm64'),throwsFormatException);
    }
  });
}

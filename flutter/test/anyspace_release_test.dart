import 'dart:io';

import 'package:flutter_hbb/desktop/widgets/anyspace_release.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> releaseJson({
  String version = '4.0.0',
  String url = 'https://nhgspace.com/download/AnySpace_V.4-install.exe',
  String sha = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
  int size = 3,
}) =>
    {
      'schema_version': 1,
      'version': version,
      'windows_x64': {'url': url, 'sha256': sha, 'size': size},
    };

void main() {
  test('accepts only matching official Windows release path', () {
    final release = AnySpaceRelease.fromJson(releaseJson());
    expect(release.version, '4.0.0');
    expect(release.size, 3);
    expect(release.installer.host, 'nhgspace.com');
    expect(AnySpaceRelease.fromJson(releaseJson(
      version: '4.1.2',
      url: 'https://nhgspace.com/download/AnySpace_V.4.1.2-install.exe',
    )).version, '4.1.2');
    for (final url in [
      'http://nhgspace.com/download/AnySpace_V.4-install.exe',
      'https://nhgspace.com.evil.invalid/download/AnySpace_V.4-install.exe',
      'https://evil.invalid@nhgspace.com/download/AnySpace_V.4-install.exe',
      'https://nhgspace.com/download/AnySpace_V.3-install.exe',
      'https://nhgspace.com/download/AnySpace_V.4-install.exe?redirect=x',
      'https://nhgspace.com/download/AnySpace_V.4-install.exe#evil',
    ]) {
      expect(() => AnySpaceRelease.fromJson(releaseJson(url: url)),
          throwsFormatException);
    }
  });

  test('rejects invalid versions, sizes, and hashes', () {
    expect(() => AnySpaceRelease.fromJson(releaseJson(version: '4.0')),
        throwsFormatException);
    expect(() => AnySpaceRelease.fromJson(releaseJson(size: 0)),
        throwsFormatException);
    expect(() => AnySpaceRelease.fromJson(releaseJson(sha: 'invalid')),
        throwsFormatException);
    expect(() => AnySpaceRelease.fromJson({'schema_version': 2}),
        throwsFormatException);
  });

  test('compares numeric components, including patch and minor updates', () {
    expect(compareAnySpaceVersions('3.0.0', '3.0.0'), 0);
    expect(compareAnySpaceVersions('3.10.0', '3.9.0'), 1);
    expect(compareAnySpaceVersions('3.0.0', '3.0.1'), -1);
    expect(compareAnySpaceVersions('2.9.9', '3.0.0'), -1);
  });

  test('verifies actual file size and SHA-256', () async {
    final dir = await Directory.systemTemp.createTemp('anyspace_test_');
    try {
      final file = await File('${dir.path}/test.bin').writeAsString('abc');
      final release = AnySpaceRelease.fromJson(releaseJson());
      await verifyAnySpaceInstaller(file, release);
      await file.writeAsString('xyz');
      await expectLater(
          verifyAnySpaceInstaller(file, release), throwsFormatException);
      await file.writeAsString('ab');
      await expectLater(
          verifyAnySpaceInstaller(file, release), throwsFormatException);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('downgrade and equal-version downloads fail before network or writes',
      () async {
    final dir = await Directory.systemTemp.createTemp('anyspace_test_');
    try {
      for (final version in ['2.0.0', anySpaceProductVersion]) {
        final release = AnySpaceRelease.fromJson(releaseJson(
          version: version,
          url: 'https://nhgspace.com/download/AnySpace_V.${version.split('.').first}-install.exe',
        ));
        await expectLater(
            downloadAnySpaceInstaller(release, dir), throwsFormatException);
      }
      expect(await dir.list().isEmpty, isTrue);
    } finally {
      await dir.delete();
    }
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ffi';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// AnySpace's product release, independently of the RustDesk protocol version.
/// This value must be bumped in each approved branded client release.
const anySpaceProductVersion = '4.0.0';
final anySpaceReleaseManifest =
    Uri.https('nhgspace.com', '/anyspace/version.json');
final anySpaceOfficialPage = Uri.https('nhgspace.com', '/download');

String get anySpaceReleasePlatform {
  if (Platform.isMacOS) {
    return Abi.current() == Abi.macosArm64 ? 'macos_arm64' : 'macos_x64';
  }
  return 'windows_x64';
}

/// The file names on NHGspace's download page.
final _installerNames = <String, String Function(String)>{
  'windows_x64': (v) => 'AnySpace_V.$v-install.exe',
  'macos_arm64': (v) => 'AnySpace_Mac_AppleSilicon_V.$v.dmg',
  'macos_x64': (v) => 'AnySpace_Mac_Intel_V.$v.dmg',
};

const _maxManifestBytes = 16 * 1024;
const _maxInstallerBytes = 250 * 1024 * 1024;
final _versionPattern = RegExp(r'^(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})$');
final _shaPattern = RegExp(r'^[a-f0-9]{64}$');

List<int> _versionParts(String value) {
  if (!_versionPattern.hasMatch(value)) {
    throw const FormatException('Invalid AnySpace release version.');
  }
  return value.split('.').map(int.parse).toList(growable: false);
}

int compareAnySpaceVersions(String first, String second) {
  final a = _versionParts(first);
  final b = _versionParts(second);
  for (var i = 0; i < a.length; i++) {
    final diff = a[i].compareTo(b[i]);
    if (diff != 0) return diff;
  }
  return 0;
}

/// A release manifest is published by the NHGspace website only after an
/// installer has been validated. HTTPS + SHA-256 is an integrity check, not a
/// substitute for code signing. Nothing downloaded here is executed.
class AnySpaceRelease {
  final String version;
  final Uri installer;
  final String sha256Hex;
  final int size;

  const AnySpaceRelease._(
      this.version, this.installer, this.sha256Hex, this.size);

  factory AnySpaceRelease.fromJson(Object? json, {String platform = 'windows_x64'}) {
    if (json is! Map<String, dynamic> || json['schema_version'] != 1) {
      throw const FormatException('Unsupported AnySpace release manifest.');
    }
    final version = json['version'];
    final name = _installerNames[platform];
    if (name == null) {
      throw const FormatException('Unsupported release platform.');
    }
    final details = json[platform];
    if (version is! String || details is! Map<String, dynamic>) {
      throw const FormatException('Missing approved platform release.');
    }
    final parts = _versionParts(version);
    final url = details['url'];
    final digest = details['sha256'];
    final size = details['size'];
    if (url is! String ||
        digest is! String ||
        !_shaPattern.hasMatch(digest) ||
        size is! int ||
        size <= 0 ||
        size > _maxInstallerBytes) {
      throw const FormatException('Invalid platform release details.');
    }
    // Accept the established V.4 spelling for a major release, or a fully
    // versioned filename. Exact strings rule out redirects, credentials,
    // nonstandard ports, encoded paths, alternate hosts, and other executables.
    final full = 'https://nhgspace.com/download/${name(version)}';
    final major = 'https://nhgspace.com/download/${name('${parts.first}')}';
    final isMajor = parts[1] == 0 && parts[2] == 0;
    if (url != full && !(isMajor && url == major)) {
      throw const FormatException('Installer is not on the approved download path.');
    }
    return AnySpaceRelease._(version, Uri.parse(url), digest, size);
  }
}

HttpClient _newClient() =>
    HttpClient()..connectionTimeout = const Duration(seconds: 20);

Future<HttpClientResponse> _get(HttpClient client, Uri uri) async {
  final request = await client.getUrl(uri).timeout(const Duration(seconds: 20));
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
  request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
  final response = await request.close().timeout(const Duration(seconds: 30));
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException('NHGspace returned HTTP ${response.statusCode}.');
  }
  return response;
}

Future<AnySpaceRelease> fetchAnySpaceRelease() async {
  final client = _newClient();
  try {
    final response = await _get(client, anySpaceReleaseManifest);
    if (response.contentLength > _maxManifestBytes) {
      throw const FormatException('Release manifest is too large.');
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      if (bytes.length + chunk.length > _maxManifestBytes) {
        throw const FormatException('Release manifest is too large.');
      }
      bytes.addAll(chunk);
    }
    return AnySpaceRelease.fromJson(jsonDecode(utf8.decode(bytes)), platform: anySpaceReleasePlatform);
  } finally {
    client.close(force: true);
  }
}

/// Reject truncated, modified, or unexpected installer files.
Future<void> verifyAnySpaceInstaller(File file, AnySpaceRelease release) async {
  if (await file.length() != release.size) {
    throw const FormatException('Incomplete installer download.');
  }
  final digest = await sha256.bind(file.openRead()).first;
  if (digest.toString() != release.sha256Hex) {
    throw const FormatException('Installer SHA-256 verification failed.');
  }
}

/// Download to a fresh subdirectory of a folder chosen by the operator. The
/// installer only receives its .exe name after length and hash verification.
Future<File> downloadAnySpaceInstaller(
    AnySpaceRelease release, Directory chosenFolder,
    {void Function(int received, int total)? onProgress}) async {
  if (compareAnySpaceVersions(release.version, anySpaceProductVersion) <= 0) {
    throw const FormatException('A strictly newer AnySpace version is required.');
  }
  final dir = await chosenFolder.createTemp('AnySpace-update-');
  final partial = File(p.join(dir.path, 'download.partial'));
  final client = _newClient();
  try {
    final response = await _get(client, release.installer);
    if (response.contentLength >= 0 &&
        response.contentLength != release.size) {
      throw const FormatException('Installer size does not match the release.');
    }
    var received = 0;
    final sink = partial.openWrite();
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        received += chunk.length;
        if (received > release.size) {
          throw const FormatException('Installer is larger than expected.');
        }
        sink.add(chunk);
        await sink.flush();
        onProgress?.call(received, release.size);
      }
    } finally {
      await sink.close();
    }
    if (received != release.size) {
      throw const FormatException('Incomplete installer download.');
    }
    await verifyAnySpaceInstaller(partial, release);
    return await partial.rename(p.join(dir.path, release.installer.pathSegments.last));
  } catch (_) {
    // Remove only our own incomplete file and the empty directory; retain
    // any files another process might have placed there.
    try {
      if (await partial.exists()) await partial.delete();
      await dir.delete();
    } catch (_) {}
    rethrow;
  } finally {
    client.close(force: true);
  }
}

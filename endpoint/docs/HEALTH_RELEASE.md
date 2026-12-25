# AnySpace V.3 — Health and update channel

The Windows desktop **Settings > Health** tab shows the branded AnySpace
product version. The version in `flutter/lib/desktop/widgets/anyspace_release.dart`
is a product release number; the embedded RustDesk engine/protocol continues to
report its upstream version. Bump the branded product version with each approved
installer release.

Health requests a small, bounded JSON manifest with HTTPS and no redirects:

```text
GET https://nhgspace.com/anyspace/version.json
```

Schema 1:

```json
{
  "schema_version": 1,
  "version": "3.0.0",
  "windows_x64": {
    "url": "https://nhgspace.com/download/AnySpace_V.3-install.exe",
    "sha256": "<64 lowercase hex characters of the complete approved exe>",
    "size": 12345678
  }
}
```

The size is the exact byte count, positive and at most 250 MiB. For zero
minor/patch versions, both the major-version filename and the fully versioned
filename are accepted; otherwise the version must be fully reflected in the
filename (e.g. `AnySpace_V.3.1.0-install.exe`). The URL has to match that
versioned download on the exact NHGspace HTTPS origin; redirect, query, port,
credentials and alternative paths are rejected. Do not publish a manifest
pointing to a candidate, a raw RustDesk release, or an unverified installer.

An update is offered only for a strictly newer version, and the existing client
installation restriction is respected. Clicking Update is an explicit
operator-initiated download to a new subfolder of the chosen destination. The
download is limited to the manifest's byte count, verified against SHA-256, and
only then renamed from a partial file to an EXE. The client opens the containing
folder if asked, never executes the installer, never changes the install path,
never modifies antivirus policy and never sends endpoint data as part of its
update check. The official setup upgrade path is responsible for retaining the
monitoring configuration and the installed application's path.

HTTPS + SHA-256 protects file integrity against corruption and mismatched
releases, but does not itself authenticate the code publisher independently of
the website. Before production publication, verify the approved release artifact
and its signature under NHG IT policy. Fully automatic in-app upgrades would
require a trusted AnySpace-specific signing key/public-key pin, signed release
manifest, and integration with the existing verified native updater. The
RustDesk upstream updater must not be pointed at an unsigned AnySpace artifact.

## Candidate build

The branch-only `.github/workflows/anyspace-health-candidate.yml` runs focused
Flutter tests and reuses the branded native Windows build and packaging
sequence. It emits an Actions artifact named `AnySpace-V3-native-Health-Windows`
containing the native client installer and its SHA-256 file. It never publishes
a public release, never updates the existing download links or relies on V2
binary substitution. The resulting native executable can be incorporated into
the separate V.3 monitoring setup as a verified build input. This artifact by
itself is not the full monitoring setup.

Before release: test Health in an actual Windows pilot, confirm the version
check does not offer the same/older release, verify a future signed installer
download, verify manual install/rollback and monitor enrollment retention, then
publish final V.3 download and manifest together.

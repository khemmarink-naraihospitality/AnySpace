# AnySpace V3 for macOS — controlled validation

The Mac candidate uses the existing AnySpace.app drag-to-Applications DMG flow. Apple Silicon and Intel are separate native builds. Replace the existing AnySpace.app only after normal IT approval and signature review; do not change Gatekeeper, SIP, endpoint protection, or other operating-system security policies to launch the app. Candidate CI uses the branded project's existing ad hoc app signature for integrity, **not** a Developer ID/notarized production signature.

## Enrollment and reporting

1. Open AnySpace > Settings > Health. This is separate from remote desktop.
2. Choose **Enroll / choose property**, enter the one-time code issued by your IT administrator, load the authorized properties from OneSpace, select the correct one, and choose Enroll. If already enrolled, the existing device and property are kept.
3. The per-device credential and device ID are stored in the login Keychain. No credentials are written to a plain configuration file, command-line argument, or log. If the Keychain denies access, ask IT to review normal access and signing; no bypass is performed.
4. While the AnySpace main application is open, the monitor reports approximately every 15 minutes. Report now triggers an explicit check. Pause reporting retains the enrollment and stops new scheduled reports; Resume explicitly enables it. Closing AnySpace stops this user-session monitor. There is no forced startup, launch daemon or privileged persistence.
5. Verify the device appears under the selected property in the OneSpace console. Confirm OS, storage, update availability, observed security status, and report timestamps. Only one authorized device during initial validation.

## Observations

Payload schema_version stays 1; platform is macos. macOS product/build version and architecture, hardware, volume capacity, active IPv4 addresses, application-bundle inventory and application firewall are read locally. mac_security contains only observed Gatekeeper, FileVault, SIP and XProtect version where available. Unknown or unavailable observations are null. The current implementation does not claim third-party AV status or local account enablement; antivirus and local_users are null. Defender is not applicable. macOS softwareupdate listing is read-only, respects system update settings, is time-bounded, and null when no trustworthy result can be obtained. No patch installation, malware scan, remote command or control is performed. A detected security component is not evidence of malware-free status.

## Updates

Health chooses the native macOS architecture and checks the fixed official NHGspace version manifest. Only a strictly newer release, exact approved HTTPS URL, byte count and SHA-256 can be saved. Install manually using the normal DMG flow; the client never executes a download or turns off any security control. Hash verification is not independent publisher verification.

## CI coverage and limits

Candidate workflow runs Swift compilation and local inventory JSON checks on real Intel and Apple Silicon runners, Flutter release manifest unit tests, native branded build, app signature and architecture checks, DMG verification and read-only mount testing. No live OneSpace enrollment or inventory transmission in CI. Live Keychain behavior, application UI, enrollment, first report and normal macOS Gatekeeper/AV approval require an authorized Mac pilot before stable publication.

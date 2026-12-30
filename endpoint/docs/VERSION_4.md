# AnySpace version 4: monitoring, and what IT can order

AnySpace is two programs that are set up together and work apart:

| | Windows | Mac |
|---|---|---|
| Remote desktop | AnySpace (a RustDesk build) | the same, `AnySpace.app` |
| Monitoring | `C:\ProgramData\AnySpaceEndpoint\AnySpaceEndpoint.exe`, by Task Scheduler as SYSTEM | `/Library/PrivilegedHelperTools/com.naraihospitality.anyspace.endpoint`, by launchd as root |
| Source | `endpoint/windows/native` (C#) | `endpoint/macos` (Swift) |

Monitoring does two things. Every 15 minutes it sends a report to NHG OneSpace (hardware, software, disks,
missing updates, protection, IP addresses). Every 5 minutes it asks whether IT has ordered something.

## The orders

OneSpace never calls a computer. The computer asks, and the answer is the **name** of one order or nothing: no
script, file, address or argument. What a name does is written in `Commands.cs` and `Commands.swift`; an unknown
name is refused. A new order therefore needs a new version of these programs on every computer. Keep it so.

| Order | Windows | Mac |
|---|---|---|
| `update_windows` | Microsoft's update service. New versions of Windows and drivers are left out. Never restarts. | |
| `update_macos` | | `softwareupdate`: what needs no restart. macOS itself restarts the Mac and may need its user's password, so a window on the screen asks them to install it. |
| `update_chrome` | Google's own updater, as Chrome's About page | the same; where a Mac has no updater for all its users, the one inside Chrome is set up first, as Google's own installer does |
| `restart`, `shutdown` | `shutdown.exe`, with a notice 1, 5 or 10 minutes before | `/sbin/shutdown`, with the same notice |

An order is handed over once and never again, whatever became of it.

## Enrolling

IT makes a code in OneSpace (Business Tech > AnySpace > Enroll endpoint): good for one computer, for 15 minutes.

- **Windows:** the setup file asks for it at the end.
- **Mac:** the Monitoring card on AnySpace's first page, or Settings > Health. macOS then asks for an administrator's
  password. The app itself never sees it.

The computer's own key is kept where only the system can read it: `config.json` on Windows (encrypted for that
computer), `/Library/Application Support/AnySpace Endpoint/enrollment.json` on a Mac (root only).

A later version keeps the enrollment. On Windows, run the new setup file. On a Mac, replace the app; its Health
page then offers **Update monitoring**.

Taking it off a Mac: `sudo /Library/PrivilegedHelperTools/com.naraihospitality.anyspace.endpoint --remove`.

## Building and trying

1. `anyspace-v4-clients.yml` builds the remote desktop programs. Slow, and only needed when `flutter/` changes. Put
   the artifacts' numbers and sums into the two files below.
2. `anyspace-v4.yml` (Windows) and `anyspace-v4-macos.yml` build the setup files, and try the monitoring programs on
   real machines against `endpoint/windows/tests/stand_in.py`: enrolling through the windows, updating from an
   earlier version, every order. The programs tried there are built to talk to that stand-in only.

Neither publishes anything. A release is made by hand from their artifacts, and the download page, its links and
`/anyspace/version.json` (what Health > Check for updates reads) are in the NHGOne repository.

The programs are not signed by Apple or by a Windows certificate: SmartScreen and Gatekeeper warn once on every
computer, and a Mac asks for its permissions again after every new version.

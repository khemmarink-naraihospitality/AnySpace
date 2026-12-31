"""On a throwaway Mac of GitHub's only: switches on what a person would switch on in System Settings >
Privacy & Security, for whatever runs these tests and for the apps named. sudo python3 allow.py [bundle id ...]
The tests read and press windows through System Events, which macOS allows only to programs on this list."""
import os
import pwd
import sqlite3
import subprocess
import sys
import time

if os.environ.get("GITHUB_ACTIONS") != "true" and "--throwaway" not in sys.argv:
    sys.exit("Not on a Mac somebody uses.")
print(subprocess.run(["csrutil", "status"], capture_output=True, text=True).stdout.strip())
programs, pid = {"/bin/bash", "/bin/sh", "/usr/bin/osascript", os.path.realpath(sys.executable)}, os.getpid()
while pid > 1:  # macOS asks for the permission of the program at the top, not of the one that acts
    line = subprocess.run(["ps", "-o", "ppid=,comm=", "-p", str(pid)], capture_output=True, text=True).stdout.split(None, 1)
    if len(line) < 2:
        break
    pid = int(line[0])
    if line[1].startswith("/"):
        programs.add(os.path.realpath(line[1].strip()))
bundles = ["org.python.python", "com.apple.python3", *(a for a in sys.argv[1:] if not a.startswith("-"))]
print("for:", ", ".join(sorted(programs) + bundles))
home = pwd.getpwnam(os.environ.get("SUDO_USER", "runner")).pw_dir
for base in ("", home):
    path = base + "/Library/Application Support/com.apple.TCC/TCC.db"
    try:
        db = sqlite3.connect(path, timeout=10)
        cols = [r[1] for r in db.execute("PRAGMA table_info(access)")]
        for client, kind in [(p, 1) for p in programs] + [(b, 0) for b in bundles]:
            for service in ("Accessibility", "ScreenCapture", "ListenEvent", "PostEvent", "AppleEvents"):
                events = service == "AppleEvents"
                for target in ("com.apple.systemevents", "com.apple.finder") if events else ("UNUSED",):
                    row = {"service": "kTCCService" + service, "client": client, "client_type": kind, "auth_value": 2, "auth_reason": 4, "auth_version": 1,
                           "indirect_object_identifier_type": 0, "indirect_object_identifier": target, "flags": 0,
                           "last_modified": int(time.time()), "boot_uuid": "UNUSED", "last_reminded": 0}
                    db.execute(f"INSERT OR REPLACE INTO access ({','.join(cols)}) VALUES ({','.join('?' * len(cols))})", [row.get(c) for c in cols])
        db.commit()
        print("written:", path)
    except sqlite3.Error as e:
        print("NOT written:", path, e)
subprocess.run(["killall", "tccd"])

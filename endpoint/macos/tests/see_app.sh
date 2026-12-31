#!/bin/bash
# Opens the finished app on a throwaway Mac as a person who sets it up would, and keeps pictures of what
# is on the screen. see_app.sh <disk image> <folder for the pictures>. Sends nothing anywhere.
mkdir -p "$2"; OUT=$(cd "$2" && pwd); HERE=$(cd "$(dirname "$0")" && pwd); CLICK=/tmp/click; swiftc -O -o $CLICK "$HERE/click.swift"
picture() { sleep "${2:-3}"; screencapture -x "$OUT/$1.png"; }
frame() { osascript -e "tell application \"System Events\" to tell process \"$1\" to get {position, size} of window 1" 2>/dev/null | tr -d ' ' | tr ',' ' '; }
at() { set -- $(frame AnySpace) "$@"; echo "window at $1 $2, $3 x $4: click $5 $6"; $CLICK $(($1 + $5)) $(($2 + $6)); } # from the window's corner
hdiutil attach "$1" -readonly -mountpoint /tmp/image -quiet; picture image; ditto /tmp/image/AnySpace.app /Applications/AnySpace.app; hdiutil detach /tmp/image -quiet
osascript -e 'tell application "Finder" to close every window'
# What a person switches on in System Settings, and the password step.
sudo python3 - <<'PY'
import sqlite3, time
db = sqlite3.connect('/Library/Application Support/com.apple.TCC/TCC.db')
cols = [r[1] for r in db.execute("PRAGMA table_info(access)")]
for service in ("ScreenCapture", "Accessibility", "ListenEvent", "PostEvent"):
    row = {"service": "kTCCService" + service, "client": "com.naraihospitality.anyspace", "client_type": 0, "auth_value": 2, "auth_reason": 4, "auth_version": 1,
           "indirect_object_identifier_type": 0, "indirect_object_identifier": "UNUSED", "flags": 0, "last_modified": int(time.time()), "boot_uuid": "UNUSED", "last_reminded": 0}
    db.execute(f"INSERT OR REPLACE INTO access ({','.join(cols)}) VALUES ({','.join('?' * len(cols))})", [row.get(c) for c in cols])
db.commit()
PY
sudo security authorizationdb write system.privilege.admin allow
open /Applications/AnySpace.app; picture first 25
at 99 504; picture service 15                       # the card that installs the service that starts with the Mac
ls /Library/LaunchDaemons /Library/LaunchAgents | grep -i anyspace
pkill -x AnySpace; sleep 3; open /Applications/AnySpace.app; picture monitoring 20   # then the Monitoring card
at 99 504; picture enroll 8
osascript -e 'tell application "System Events" to tell process "AnySpaceMonitor" to get value of static texts of window 1'
osascript -e 'tell application "System Events" to tell process "AnySpaceMonitor" to click button "Cancel" of window 1'
W=($(frame AnySpace)); at $((W[2] - 20)) 14; picture menu 3
ls "$OUT"

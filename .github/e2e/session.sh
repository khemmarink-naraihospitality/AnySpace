#!/usr/bin/env bash
# One job's part in the remote-session check.
# As a host (SERVE = the controllers allowed in) it publishes its ID and, for each controller,
# the password encrypted to that controller's key. As a controller (CONNECT = the hosts) it
# connects with AnySpace's own command line and takes screenshots of the session.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/sync.sh"
: "${ME:?}" "${PLATFORM:?}" "${SHOTS:?}" "${NOTES:?}"
SERVE=${SERVE:-}; CONNECT=${CONNECT:-}
note() { echo "::notice::$*"; echo "$*" >> "$NOTES"; }
shot() {
  if [ "$PLATFORM" = win ]; then pwsh -NoProfile -File "$(cygpath -w "$here/shot.ps1")" "$(cygpath -w "$SHOTS/$1.png")"
  else screencapture -x "$SHOTS/$1.png"; fi
}
connect() {
  if [ "$PLATFORM" = win ]; then "/c/Program Files/AnySpace/AnySpace.exe" --connect "$1" --password "$2" >/dev/null 2>&1 &
  else /Applications/AnySpace.app/Contents/MacOS/AnySpace --connect "$1" --password "$2" >/dev/null 2>&1 & fi
}
key="$RUNNER_TEMP/key.pem"
if [ -n "$CONNECT" ]; then
  openssl genrsa -out "$key" 2048 2>/dev/null && openssl rsa -in "$key" -pubout -out "$PUB/pub.pem" 2>/dev/null
fi
[ -n "$SERVE" ] && cp "$RUNNER_TEMP/id.txt" "$PUB/id.txt"
publish "e2e-$ME" || note "$ME: could not publish its branch"
end=$(( $(date +%s) + ${LIMIT:-1800} ))
while [ "$(date +%s)" -lt "$end" ]; do
  changed=0
  for c in $SERVE; do
    [ -f "$ST/served-$c" ] && continue
    if fetch_file "e2e-$c" pub.pem > "$ST/pub-$c.pem"; then
      tr -d '\r\n' < "$RUNNER_TEMP/pw.txt" | openssl pkeyutl -encrypt -pubin -inkey "$ST/pub-$c.pem" | base64 | tr -d '\r\n' > "$PUB/pw-$c.b64"
      date +%s > "$ST/served-$c"; changed=1; note "$ME: handed the session details to $c"
    fi
  done
  if [ $changed = 1 ]; then publish "e2e-$ME" || note "$ME: could not publish its branch"; fi
  for h in $CONNECT; do
    [ -f "$ST/connected-$h" ] && continue
    id=$(fetch_file "e2e-$h" id.txt) || continue
    enc=$(fetch_file "e2e-$h" "pw-$ME.b64") || continue
    pw=$(printf %s "$enc" | base64 -d | openssl pkeyutl -decrypt -inkey "$key") || { note "$ME: could not decrypt the password from $h"; continue; }
    echo "::add-mask::$pw"
    note "$ME: connecting to $h (ID of ${#id} characters)"
    connect "$id" "$pw"; sleep 30; shot "c-$ME-to-$h-30s"; sleep 30; shot "c-$ME-to-$h-60s"
    touch "$ST/connected-$h"; echo ok > "$PUB/done-$h.txt"
    publish "e2e-$ME" || note "$ME: could not publish its branch"
  done
  pending=0
  for c in $SERVE; do
    if [ ! -f "$ST/served-$c" ]; then pending=1; continue; fi
    [ -f "$ST/done-$c" ] && continue
    pending=1
    if [ ! -f "$ST/shot-$c" ] && [ $(( $(date +%s) - $(cat "$ST/served-$c") )) -ge 45 ]; then
      shot "h-$ME-while-$c"; touch "$ST/shot-$c"
    fi
    if fetch_file "e2e-$c" "done-$ME.txt" >/dev/null; then touch "$ST/done-$c"; note "$ME: $c has finished its session"; fi
  done
  for h in $CONNECT; do [ -f "$ST/connected-$h" ] || pending=1; done
  [ $pending = 0 ] && break
  sleep 12
done
for c in $SERVE; do [ -f "$ST/served-$c" ] || note "$ME: $c never sent its key"; done
for h in $CONNECT; do [ -f "$ST/connected-$h" ] || note "$ME: never got the session details from $h"; done
true

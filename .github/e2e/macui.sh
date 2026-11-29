#!/usr/bin/env bash
# Mac helpers for the AnySpace check (source it): press a named button of a running app through
# System Events, find where a window is, and click a screen point.
CLICK="$RUNNER_TEMP/click"
[ -x "$CLICK" ] || swiftc -O -o "$CLICK" "$(dirname "${BASH_SOURCE[0]}")/click.swift" 2>/dev/null
# press <process> <button name>: prints "pressed" or the error.
press() {
  perl -e 'alarm 40; exec @ARGV' osascript -e "tell application \"System Events\" to tell process \"$1\"
    set found to false
    repeat with w in windows
      try
        set b to (first UI element of (entire contents of w) whose (role is \"AXButton\") and ((name is \"$2\") or (description is \"$2\") or (title is \"$2\")))
        click b
        set found to true
        exit repeat
      end try
    end repeat
    if found then return \"pressed\"
    return \"not found\"
  end tell" 2>&1 | tr '\n' ' '
}
# frame <process>: "x y w h" of its first window, or nothing.
frame() {
  perl -e 'alarm 15; exec @ARGV' osascript -e "tell application \"System Events\" to tell process \"$1\"
    set {x, y} to position of window 1
    set {w, h} to size of window 1
    return (x as text) & \" \" & (y as text) & \" \" & (w as text) & \" \" & (h as text)
  end tell" 2>/dev/null
}
clickat() { "$CLICK" "$1" "$2"; }
key() { "$CLICK" 0 0 "$1"; }

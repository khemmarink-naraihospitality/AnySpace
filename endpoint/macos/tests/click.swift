// click <x> <y> [key]: a real mouse click at screen point (x, y); with "esc" or "return" as the
// third argument, presses that key instead (used to answer macOS's own dialogs in the check).
import CoreGraphics
import Foundation
let a = CommandLine.arguments
if a.count > 3 {
  let code: CGKeyCode = a[3] == "esc" ? 53 : 36
  for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap); usleep(80000) }
  exit(0)
}
let p = CGPoint(x: Double(a[1])!, y: Double(a[2])!)
for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
  CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
  usleep(150000)
}

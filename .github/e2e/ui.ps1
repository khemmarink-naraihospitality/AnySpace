# Windows screen helpers for the AnySpace checks (dot-source this file): screenshots,
# top-level window names, pressing a named button through UI Automation, and finding the
# filled primary button of a Flutter window by its colour (Flutter's buttons are invisible
# to UI Automation).
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
if (-not ('E2E.Native' -as [type])) {
  $refs = @([System.Drawing.Bitmap].Assembly.Location, [System.Drawing.Color].Assembly.Location) | Select-Object -Unique
  Add-Type -ReferencedAssemblies $refs -TypeDefinition @'
using System; using System.Drawing; using System.Runtime.InteropServices;
namespace E2E {
public static class Native {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(int f, int x, int y, int d, int e);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  static bool Dark(Color c) { return c.R < 60 && c.G < 85 && c.B < 45 && c.G >= c.R; }
  // Centre of the longest horizontal run of dark green pixels in the rectangle (the filled
  // button), as {x, y, run length, height}, or null when no run is minRun pixels long.
  public static int[] FindFilledButton(Bitmap b, int x0, int y0, int x1, int y1, int minRun) {
    x0 = Math.Max(0, x0); y0 = Math.Max(0, y0); x1 = Math.Min(b.Width, x1); y1 = Math.Min(b.Height, y1);
    int best = 0, by = -1, bs = -1;
    for (int y = y0; y < y1; y++) {
      int run = 0, start = 0;
      for (int x = x0; x < x1; x++) {
        if (Dark(b.GetPixel(x, y))) { if (run == 0) start = x; run++; if (run > best) { best = run; by = y; bs = start; } }
        else run = 0;
      }
    }
    if (best < minRun) return null;
    // A button is a block, not a line: walk the rows again and take the longest run that is
    // at least 20 pixels tall (a dark border or a dialog's edge is one pixel).
    int[] found = null;
    for (int y = y0; y < y1; y++) {
      int run = 0, start = 0;
      for (int x = x0; x <= x1; x++) {
        bool d = x < x1 && Dark(b.GetPixel(x, y));
        if (d) { if (run == 0) start = x; run++; continue; }
        if (run >= minRun && (found == null || run > found[2])) {
          int px = start + 3, top = y, bottom = y;
          while (top > y0 && Dark(b.GetPixel(px, top - 1))) top--;
          while (bottom < y1 - 1 && Dark(b.GetPixel(px, bottom + 1))) bottom++;
          if (bottom - top + 1 >= 20) found = new int[] { start + run / 2, (top + bottom) / 2, run, bottom - top + 1 };
        }
        run = 0;
      }
    }
    return found;
  }
}}
'@
}
[E2E.Native]::SetProcessDPIAware() | Out-Null
function Grab {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); $g.Dispose()
  $bmp
}
function Shot($path) { $bmp = Grab; $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose() }
$UiaRoot = [System.Windows.Automation.AutomationElement]::RootElement
function TopWindows {
  $UiaRoot.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition) |
    ForEach-Object { $_.Current.Name } | Where-Object { $_ }
}
function FindWindow($name) {
  $c = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $name)
  $UiaRoot.FindFirst([System.Windows.Automation.TreeScope]::Children, $c)
}
function ClickAt($x, $y) {
  [E2E.Native]::SetCursorPos([int]$x, [int]$y) | Out-Null; Start-Sleep -Milliseconds 300
  [E2E.Native]::mouse_event(2, 0, 0, 0, 0); Start-Sleep -Milliseconds 80; [E2E.Native]::mouse_event(4, 0, 0, 0, 0)
}
# Press the first button or link named $name in any window; returns $true when found.
function PressNamed($name) {
  $c = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $name)
  $e = $UiaRoot.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $c)
  if (-not $e) { return $false }
  try { $e.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }
  catch { $r = $e.Current.BoundingRectangle; ClickAt ($r.X + $r.Width / 2) ($r.Y + $r.Height / 2) }
  $true
}
# Click the filled (primary) button in the lower part of a window; returns where, or $null.
function PressFilledButton($win) {
  $r = $win.Current.BoundingRectangle; $bmp = Grab
  $p = [E2E.Native]::FindFilledButton($bmp, [int]$r.X, [int]($r.Y + $r.Height * 0.5), [int]($r.X + $r.Width), [int]($r.Y + $r.Height), 50)
  $bmp.Dispose()
  if ($p) { ClickAt $p[0] $p[1] }
  $p
}
# Close the runner's own pop-ups (e.g. "System Properties" about the paging file), which sit on
# top of everything and take the clicks meant for AnySpace. Returns the names closed.
function CloseRunnerPopups {
  $closed = @()
  foreach ($n in @('System Properties')) {
    $w = FindWindow $n
    if (-not $w) { continue }
    $c = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'OK')
    $ok = $w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $c)
    if ($ok) { try { $ok.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() } catch {} }
    else { try { $w.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close() } catch {} }
    $closed += $n
  }
  Start-Sleep 1
  $closed
}

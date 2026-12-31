"""Tries the monitoring program on a throwaway Mac, by its own windows, macOS's own password step and the
real launchd, against the stand-in server of the Windows tests. Uses the TESTAPI build only, and needs a
Mac where sudo asks for no password. python3 try_endpoint.py <program> <folder> <part: windows, orders, updates>"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import uuid

PROGRAM, OUT, PART = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2]), sys.argv[3]
HERE = os.path.dirname(os.path.abspath(__file__))
FOLDER = "/Library/Application Support/AnySpace Endpoint"
TOOL = "/Library/PrivilegedHelperTools/com.naraihospitality.anyspace.endpoint"
JOBS = {"com.naraihospitality.anyspace.report": ("--report", 900), "com.naraihospitality.anyspace.commands": ("--commands", 300)}
CHROME = "/Applications/Google Chrome.app"
bad, refused = 0, ""


def run(*words, **more):
    more.setdefault("timeout", 120)
    return subprocess.run(words, capture_output=True, text=True, **more)


def root(*words, **more):
    return run("sudo", "-n", *words, **more)


def check(what, good, more=""):
    global bad
    bad += not good
    print(("ok   " if good else "BAD  ") + what, str(more).strip().replace("\n", " | "), flush=True)
    return good


def heard(path):
    try:
        with open(f"{OUT}/heard.jsonl", encoding="utf-8") as f:
            return [x for x in map(json.loads, f) if x["path"] == path]
    except FileNotFoundError:
        return []


def picture(name):
    run("screencapture", "-x", f"{OUT}/{name}.png")


def events(script):
    answer = run("osascript", "-e", f'tell application "System Events"\n{script}\nend tell', timeout=40)
    global refused
    refused = answer.stderr.strip()
    return answer.stdout.strip() if answer.returncode == 0 else None


def words(process):
    """All the text in its window, or None while it has none."""
    return events(f'tell process "{process}" to get (value of static texts of window 1) as text')


def window(process, text, seconds=60):
    for _ in range(seconds):
        said = words(process)
        if said and text in said:
            return said
        time.sleep(1)
    picture("no-window")
    print("       on the screen:", events('get name of every process whose background only is false or name contains "AnySpace"'), refused)
    print("       in its window:", events(f'tell process "{process}" to get entire contents of window 1'), refused)
    raise SystemExit(f"BAD  no window of {process} that says '{text}': {words(process)} ({refused})")


def press(process, button):
    if events(f'tell process "{process}" to click button "{button}" of window 1') is None:
        picture("no-button")
        raise SystemExit(f"BAD  no button '{button}' ({refused})")
    time.sleep(1)


def enroll():
    """Through its own windows, as a person would."""
    asked = subprocess.Popen([PROGRAM, "--enroll"])
    name = os.path.basename(PROGRAM)
    said = window(name, "enrollment code")
    picture("enroll-code")
    subprocess.run(["pbcopy"], input=b"X" * 43, check=True)
    events(f'tell process "{name}"\nset frontmost to true\nkeystroke "v" using command down\nend tell')
    press(name, "Continue")
    wrong = window(name, "did not work")
    subprocess.run(["pbcopy"], input=b"C" * 43, check=True)
    events(f'tell process "{name}"\nset frontmost to true\nkeystroke "a" using command down\nkeystroke "v" using command down\nend tell')
    press(name, "Continue")
    window(name, "Which property")
    picture("enroll-property")
    press(name, "Enroll")
    window(name, "Monitoring installed", 90)
    picture("enroll-done")
    press(name, "OK")
    check("enrolled through its own windows, the code pasted", asked.wait(30) == 0)
    check("the window says what IT can do from outside", "restart or shut down this Mac" in said)
    check("a wrong code can be corrected", bool(wrong))


def installed():
    modes = root("stat", "-f", "%Su:%Sg %Sp %N", FOLDER, FOLDER + "/enrollment.json", FOLDER + "/status.json", TOOL,
                 *(f"/Library/LaunchDaemons/{j}.plist" for j in JOBS)).stdout
    wanted = ["root:wheel drwxr-xr-x", "root:wheel -rw-------", "root:wheel -rw-r--r--", "root:wheel -rwxr-xr-x", "root:wheel -rw-r--r--", "root:wheel -rw-r--r--"]
    check("its files are the system's, and the key is for root alone", [" ".join(l.split()[:2]) for l in modes.splitlines()] == wanted, modes)
    check("nobody else can read the key", run("cat", FOLDER + "/enrollment.json").returncode != 0)
    for job, (mode, every) in JOBS.items():
        state = root("launchctl", "print", "system/" + job).stdout
        check(f"launchd runs {mode} every {every} s", TOOL in state and mode in state and f"run interval = {every} seconds" in state)
    left = [f for f in os.listdir(os.environ.get("TMPDIR", "/tmp")) if f.startswith("anyspace-")]
    check("the code is not left behind", not left, left)


def idle():
    for _ in range(120):
        if "\n\tstate = running" not in root("launchctl", "print", "system/com.naraihospitality.anyspace.commands").stdout:
            return
        time.sleep(1)


def order(action, minutes=None, seconds=60, id=None):
    """Gives an order, has launchd run the program, and waits for how it ended."""
    idle()
    id = id or str(uuid.uuid4())
    with open(f"{OUT}/order.json", "w") as f:
        json.dump({"id": id, "action": action, "warn_minutes": minutes}, f)
    root("launchctl", "kickstart", "system/com.naraihospitality.anyspace.commands")
    for _ in range(seconds):
        said = [x["body"] for x in heard("/agent/progress") if x["body"]["id"] == id]
        if said and said[-1]["status"] != "running":
            break
        time.sleep(1)
    else:
        said = [*[x["body"] for x in heard("/agent/progress") if x["body"]["id"] == id], {"status": "no end", "message": f"within {seconds} s"}]
    for x in said:
        print("      ", x["status"] + ":", x["message"], flush=True)
    return said[-1]


def call_off():
    """Stops a restart or shutdown that is under way. True when there was one."""
    return root("killall", "shutdown").returncode == 0


def version():
    return run("defaults", "read", CHROME + "/Contents/Info", "CFBundleShortVersionString").stdout.strip()


def windows_part():
    check("before: it says it is not enrolled", run(PROGRAM, "--status").returncode == 3)
    check("only root may install", run(PROGRAM, "--install").returncode == 21)
    enroll()
    installed()
    for _ in range(150):
        if heard("/report"):
            break
        time.sleep(1)
    report = (heard("/report") or [{"body": {}}])[-1]["body"]
    check("it reports by itself", report.get("platform") == "macos" and report.get("hostname"), f"errors: {report.get('errors')}")
    time.sleep(3)
    said = run(PROGRAM, "--status")
    check("the app can say so", said.returncode == 0 and "CI Hotel" in said.stdout and "Last report" in said.stdout, said.stdout)
    # An older version there: the app offers the new one and keeps the enrollment.
    before = root("cat", FOLDER + "/enrollment.json").stdout
    status = json.loads(open(FOLDER + "/status.json").read())
    root("tee", FOLDER + "/status.json", input=json.dumps({**status, "version": "3.9.0"}))
    check("an older one is noticed", run(PROGRAM, "--status").returncode == 4, run(PROGRAM, "--status").stdout)
    asked, name = subprocess.Popen([PROGRAM, "--enroll"]), os.path.basename(PROGRAM)
    window(name, "Keep this Mac")
    picture("update")
    press(name, "Update")
    window(name, "Monitoring installed", 90)
    press(name, "OK")
    check("brought up to date", asked.wait(30) == 0 and run(PROGRAM, "--status").returncode == 0)
    check("same property, same Mac, same key", root("cat", FOLDER + "/enrollment.json").stdout == before)
    installed()
    idle()
    check("taken off again", root(TOOL, "--remove").returncode == 0 and not os.path.exists(FOLDER) and not os.path.exists(TOOL)
          and all(not os.path.exists(f"/Library/LaunchDaemons/{j}.plist") and root("launchctl", "print", "system/" + j).returncode for j in JOBS))


def orders_part(server):
    enroll()
    for _ in range(60):
        if heard("/agent/next"):
            break
        time.sleep(1)
    check("it says which version it is", (heard("/agent/next") or [{"body": {}}])[-1]["body"].get("agent_version") == "4.0.0")
    idle()
    began = time.time()
    check("asking when there is nothing: quick", root(TOOL, "--commands").returncode == 0 and time.time() - began < 15, f"{time.time() - began:.1f} s")
    x = order("run_script")
    check("an unknown order is refused", x["status"] == "failed" and "does not know" in x["message"])
    for action, minutes, does in (("restart", 10, "restarts"), ("shutdown", 5, "shuts down")):
        x = order(action, minutes)
        check(f"{action}: macOS accepted", x["status"] == "done" and f"{does} in {minutes} minutes" in x["message"])
        process = run("ps", "axo", "user,command").stdout
        line = next((l for l in process.splitlines() if "/sbin/shutdown" in l or re.search(r"\bshutdown -[rh]", l)), "")
        check("... and it is really under way, after its program has ended", ("-r" if action == "restart" else "-h") in line and f"+{minutes}" in line, line)
        said = window(os.path.basename(TOOL), "NHG IT has ordered it", 20)
        picture(action)
        check("... with the notice to whoever is using it", f"in {minutes} minutes" in said, said)
        y = order("restart", 1)
        check("... a second one is refused meanwhile", y["status"] == "failed" and "already under way" in y["message"])
        press(os.path.basename(TOOL), "OK")
        check("... stopped here", call_off())
    order("restart", 1, 6, id="not-an-id")
    check("a senseless answer: nothing done", not call_off())
    idle()
    server.kill()
    check("no server: nothing done", root(TOOL, "--commands").returncode == 30)


def chrome():
    """The number of the Chrome that is in use, or ""."""
    return next(iter(run("pgrep", "-x", "Google Chrome").stdout.split()), "")


def open_chrome():
    """As its own program: macOS's first look at an app this size can take minutes on these machines."""
    root("xattr", "-dr", "com.apple.quarantine", CHROME)
    subprocess.Popen([CHROME + "/Contents/MacOS/Google Chrome", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain",
                      "--user-data-dir=" + tempfile.mkdtemp(), "about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    for _ in range(90):
        if events('tell process "Google Chrome" to get count of windows') not in (None, "0"):
            break
        time.sleep(1)
    time.sleep(10)
    picture("chrome-before")
    return chrome()


def updater_says():
    """What passed between Google's updater and Google: whether a newer Chrome was offered, and what became of it."""
    log = root("cat", "/Library/Application Support/Google/GoogleUpdater/updater.log").stdout
    with open(f"{OUT}/updater.log", "w") as f:
        f.write(log)
    for l in log.splitlines():
        if '"updatecheck"' in l or "errorcode" in l or "ERROR:" in l or "nstaller" in l and "exit" in l:
            offered = re.search(r'"nextversion":"[^"]*"|"status":"noupdate"', l)
            print("       google:", l[:60] if offered else l[:500], offered and offered.group(0), flush=True)


def updates_part():
    enroll()
    now = version()
    print("       Chrome here:", now)
    had = os.path.exists("/Library/Google/GoogleSoftwareUpdate/GoogleSoftwareUpdate.bundle")
    was = open_chrome()  # untouched, as on anybody's Mac, and in use
    check("Chrome is open", bool(was), was)
    x = order("update_chrome", seconds=600)
    check(f"Chrome as it is here, {'with' if had else 'without'} an updater for everybody", x["status"] == "done", version())
    updater_says()
    check("... and it is really a newer one, where Google has one", version() != now or "newest" in x["message"], x["message"])
    time.sleep(20)
    now_open = chrome()
    picture("chrome-after")
    check(f"the Chrome in use goes on, undisturbed ({now} -> {version()})", was == now_open, f"{was} -> {now_open}")
    run("pkill", "-x", "Google Chrome")
    time.sleep(5)
    # Its number is changed here, so this one is not opened: its own signature no longer fits it.
    for key in ("CFBundleShortVersionString", "KSVersion"):
        root("plutil", "-replace", key, "-string", "120.0.6099.71", CHROME + "/Contents/Info.plist")
    x = order("update_chrome", seconds=600)
    check("an old Chrome is brought up to date",
          x["status"] == "done" and "it was 120" in x["message"] and not version().startswith("120."), version())
    check("... with Google's signature on it", run("codesign", "--verify", "--deep", CHROME, timeout=300).returncode == 0)
    x = order("update_chrome", seconds=300)
    updater_says()
    check("and then it is the newest", x["status"] == "done" and "newest" in x["message"])
    x = order("update_macos", seconds=2700)
    check("macOS's updates to the end", x["status"] == "done" and re.search(r"^(Installed \d|Nothing to install|macOS)", x["message"]))
    if "waits for this Mac's user" in x["message"]:
        said = window(os.path.basename(TOOL), "is ready for this Mac", 20)
        picture("macos-notice")
        press(os.path.basename(TOOL), "Open Software Update")
        time.sleep(15)
        picture("software-update")
        check("and its user is taken to Software Update", bool(run("pgrep", "-f", "System Settings.app").stdout), said)
    check("a new report followed", len(heard("/report")) > 1)


os.makedirs(OUT, exist_ok=True)
# On this throwaway Mac only: an administrator's password is not asked for, everything else is as it is.
print(root("security", "authorizationdb", "write", "system.privilege.admin", "allow").stderr.strip())
# Without looking up this Mac's name, for which macOS asks whether Python may search the network.
stand_in = subprocess.Popen([sys.executable, "-c", "import runpy, socket, sys; socket.getfqdn = lambda name='': name; sys.argv = sys.argv[1:]; "
                             "runpy.run_path(sys.argv[0], run_name='__main__')", os.path.join(HERE, "../../windows/tests/stand_in.py"), OUT])
time.sleep(1)
try:
    {"windows": windows_part, "orders": lambda: orders_part(stand_in), "updates": updates_part}[PART]()
except SystemExit as stopped:
    print(stopped)
    bad += 1
finally:
    call_off()
    for folder in (os.path.expanduser("~/Library/Logs/DiagnosticReports"), "/Library/Logs/DiagnosticReports"):
        root("sh", "-c", f'cp "{folder}"/*Chrome* "{folder}"/*AnySpace* "{OUT}"/ 2>/dev/null; chmod -R a+r "{OUT}"')
    stand_in.kill()
    run("pkill", "-x", os.path.basename(PROGRAM))
    run("pkill", "-f", TOOL + " --notice")
print("BAD:", bad)
sys.exit(bad > 0)

import Foundation

/// What IT may order from NHG OneSpace: update macOS, update Google Chrome, restart, shut down.
/// The server answers with the NAME of one of the four and nothing else. No script, file, address or
/// argument ever comes from outside: what a name does is all in this file, and any other name is refused.
enum Commands {
    private static var token = "", id = ""

    static func run() throws {
        token = try Enrollment.load().token
        let answer = try Server.post("/agent/next", token, ["agent_version": ourVersion])
        guard let order = answer["command"] as? [String: Any] else { return }
        guard let given = UUID(uuidString: order["id"] as? String ?? "") else { throw Fault(Exit.failed) }
        id = given.uuidString.lowercased()
        let minutes = min(max(order["warn_minutes"] as? Int ?? 5, 1), 60)
        let awake = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "An order from IT")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        switch order["action"] as? String {
        case "update_macos": updateMacOS()
        case "update_chrome": updateChrome()
        case "restart": powerOff(true, minutes)
        case "shutdown": powerOff(false, minutes)
        default: finish(false, "This version of AnySpace does not know that command.")
        }
    }

    private static func send(_ status: String, _ message: String) throws {
        try Server.post("/agent/progress", token, ["id": id, "status": status, "message": String(message.prefix(480)), "restart_needed": NSNull()])
    }

    private static func tell(_ message: String) { try? send("running", message) } // the next one, or the end, says more

    private static func finish(_ done: Bool, _ message: String) {
        for wait: UInt32 in [0, 5, 20, 60, 180] { // the network may be down for a moment after an update
            sleep(wait)
            do { return try send(done ? "done" : "failed", message) } catch let no as Server.Refused where (400..<500).contains(no.status) { return } catch {}
        }
    }

    private static func report() { try? Agent.report() }

    // --- macOS: what Apple has for this Mac and needs no restart. macOS itself is left to its user, who may be asked for a password ---

    private static func updateMacOS() {
        tell("Looking for updates.")
        guard let all = SoftwareUpdate.list() else { return finish(false, "macOS could not look for updates.") }
        let system = all.filter(\.system), rest = all.filter { !$0.system }
        if all.isEmpty { return finish(true, "Nothing to install.") }
        var installed = 0, failed: [String] = []
        for (i, item) in rest.enumerated() {
            tell("Installing \(i + 1) of \(rest.count) (\(item.title)).")
            if SoftwareUpdate.install(item) { installed += 1 } else { failed.append(item.title) }
        }
        var message: [String] = []
        if installed > 0 { message.append("Installed \(installed) update\(installed == 1 ? "" : "s").") }
        if !failed.isEmpty { message.append("Not installed: \(failed.joined(separator: ", ")).") }
        if !system.isEmpty {
            let names = system.prefix(3).map(\.title).joined(separator: ", ")
            let shown = Notice.show("update", names)
            message.append("\(names) waits for this Mac's user: " + (shown ? "a window on its screen asks them to install it." : "nobody is signed in now."))
        }
        tell("Checking what is still missing.")
        report()
        finish(failed.isEmpty || installed > 0, message.joined(separator: " "))
    }

    // --- Chrome: Google's own updater, the one behind its About page. It looks, downloads, checks the signature and installs; an open Chrome goes on ---

    private static let chrome = "/Applications/Google Chrome.app"
    /// The updater's command, where Google's own installer looks for it. It is a link there.
    private static var ksadmin: String {
        URL(fileURLWithPath: "/Library/Google/GoogleSoftwareUpdate/GoogleSoftwareUpdate.bundle/Contents/MacOS/ksadmin").resolvingSymlinksInPath().path
    }

    private static func chromeVersion() -> String? { NSDictionary(contentsOfFile: chrome + "/Contents/Info.plist").map(Inventory.appVersion) }

    private static func updateChrome() {
        guard let before = chromeVersion() else { return finish(false, "Google Chrome is not in this Mac's Applications folder.") }
        tell("Asking Google for the newest version.")
        guard updaterHasChrome() || (setUpdaterUp() && updaterHasChrome()) else {
            return finish(false, "Google's updater could not be set up on this Mac. Install the newest Chrome on it by hand once.")
        }
        // It ends with 0 also when installing went wrong. "Finished updating" says that there was something to
        // install, so an unchanged Chrome after that is not the newest one: once more, then say so.
        var answer: Tool.Answer?, tried = false
        for time in 1...2 {
            if time > 1 { Thread.sleep(forTimeInterval: 30) }
            answer = Tool.run(ksadmin, ["--system-store", "--install", "--productid", "com.google.Chrome", "--user-initiated"], 1800, errors: true)
            tried = answer?.text.contains("Finished updating") == true
            if !tried || chromeVersion() != before { break }
        }
        if let after = chromeVersion(), after != before {
            let open = Tool.run("/usr/bin/pgrep", ["-x", "Google Chrome"], 20)?.code == 0
            report()
            finish(true, "Chrome \(after) installed, it was \(before)." + (open ? " Whoever has it open gets it the next time Chrome is opened." : ""))
        } else if tried {
            finish(false, "There is a newer Chrome, but Google's updater could not install it. It is still \(before). Try again later, or restart this Mac first.")
        } else if answer?.code == 0 {
            finish(true, "Chrome \(before) is the newest version.")
        } else {
            finish(false, "Google's updater answered with an error" + (answer.map { " (code \($0.code))." } ?? "."))
        }
    }

    /// Whether the updater looks after this Chrome for everybody on this Mac.
    private static func updaterHasChrome() -> Bool {
        isRootsAlone(ksadmin) && isGoogles(ksadmin) && Tool.run(ksadmin, ["--system-store", "--print-tickets"], 60)?.text.contains("path=\(chrome)>") == true
    }

    /// Chrome put there by hand keeps itself up to date only for the person who did. This does what Google's own
    /// installer does at its end: the updater that is inside Chrome, set up for everybody, and Chrome entered in it.
    private static func setUpdaterUp() -> Bool {
        // Other programs may change what is in Applications, so what is checked and run is a copy only root can touch.
        let folder = Place.folder + "/updater", copy = folder + "/GoogleUpdater.app", info = chrome + "/Contents/Info.plist"
        try? FileManager.default.removeItem(atPath: folder)
        guard mkdir(folder, 0o700) == 0, let version = NSDictionary(contentsOfFile: info)?["KSVersion"] as? String else { return false }
        defer { try? FileManager.default.removeItem(atPath: folder) }
        return Tool.run("/bin/cp", ["-R", chrome + "/Contents/Frameworks/Google Chrome Framework.framework/Helpers/GoogleUpdater.app", copy], 120, silent: true)?.code == 0
            && isGoogles(copy)
            && Tool.run(copy + "/Contents/MacOS/GoogleUpdater", ["--install", "--system"], 600, silent: true)?.code == 0
            && isRootsAlone(ksadmin) && isGoogles(ksadmin)
            && Tool.run(ksadmin, ["--register", "--system-store", "--productid", "com.google.Chrome", "--version", version, "--xcpath", chrome,
                                  "--tag-path", info, "--tag-key", "KSChannelID", "--version-path", info, "--version-key", "KSVersion"], 120, silent: true)?.code == 0
    }

    /// What is run as root must not be a file somebody else can change.
    private static func isRootsAlone(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && info.st_uid == 0 && info.st_mode & 0o022 == 0
    }

    /// Signed by Google: the test its own installer makes. EQHXZ8M8AV is Google LLC in Apple's certificates.
    private static func isGoogles(_ path: String) -> Bool {
        let google = "=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = EQHXZ8M8AV"
        return Tool.run("/usr/bin/codesign", ["--verify", "--deep", "--strict=symlinks", "--test-requirement", google, path], 120, silent: true)?.code == 0
    }

    // --- Restart and shut down: macOS's own command, with a notice to whoever is using it ---

    private static func powerOff(_ restart: Bool, _ minutes: Int) {
        if Tool.run("/usr/bin/pgrep", ["-x", "shutdown"], 20)?.code == 0 { return finish(false, "A restart or shutdown was already under way.") }
        let answer = Tool.run("/sbin/shutdown", [restart ? "-r" : "-h", "+\(minutes)"], 30, silent: true)
        guard let answer, answer.code == 0 else { return finish(false, "macOS refused\(answer.map { " (code \($0.code))" } ?? "").") }
        Notice.show(restart ? "restart" : "shutdown", "\(minutes)")
        finish(true, "macOS \(restart ? "restarts" : "shuts down") in \(minutes == 1 ? "1 minute" : "\(minutes) minutes").")
    }
}

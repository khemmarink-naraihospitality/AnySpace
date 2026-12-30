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
            message.append("\(names) is left to whoever uses this Mac: it restarts it and may ask for their password. "
                + (shown ? "They have been asked on its screen." : "Nobody is signed in to be asked now."))
        }
        tell("Checking what is still missing.")
        report()
        finish(failed.isEmpty || installed > 0, message.joined(separator: " "))
    }

    // --- Chrome: Google's own updater, the one behind its About page. Where this Mac has none for everybody, Google's own installer ---

    private static let chrome = "/Applications/Google Chrome.app"
    private static let updater = "/Library/Google/GoogleSoftwareUpdate/GoogleSoftwareUpdate.bundle/Contents/Helpers/ksadmin"
    private static let installer = "https://dl.google.com/chrome/mac/universal/stable/gcem/GoogleChrome.pkg"
    private static let google = "EQHXZ8M8AV" // Google LLC, as Apple writes it into the signature of what Google makes

    private static func chromeVersion() -> String? { NSDictionary(contentsOfFile: chrome + "/Contents/Info.plist").map(Inventory.appVersion) }

    private static func updateChrome() {
        guard let before = chromeVersion() else { return finish(false, "Google Chrome is not in this Mac's Applications folder.") }
        func ended(_ otherwise: () -> Void) {
            guard let after = chromeVersion(), after != before else { return otherwise() }
            let open = Tool.run("/usr/bin/pgrep", ["-x", "Google Chrome"], 20)?.code == 0
            report()
            finish(true, "Chrome \(after) installed, it was \(before)." + (open ? " Whoever has it open gets it the next time Chrome is opened." : ""))
        }
        tell("Asking Google for the newest version.")
        if updaterIsGoogles(), Tool.run(updater, ["--system-store", "--print-tickets"], 60)?.text.contains("path=\(chrome)>") == true {
            let answer = Tool.run(updater, ["--system-store", "--install", "--productid", "com.google.Chrome", "--user-initiated"], 1800)
            return ended { finish(answer?.code == 0, answer?.code == 0 ? "Chrome \(before) is the newest version." : "Google's updater answered with an error\(answer.map { " (code \($0.code))" } ?? "").") }
        }
        if let newest = newestChrome(), before.compare(anyspace: newest) != .orderedAscending { return finish(true, "Chrome \(before) is the newest version.") }
        // In a folder of root's alone, so that what was checked is what is installed.
        let folder = Place.folder + "/chrome", file = folder + "/GoogleChrome.pkg"
        try? FileManager.default.removeItem(atPath: folder)
        guard mkdir(folder, 0o700) == 0 else { return finish(false, "The new version could not be fetched.") }
        defer { try? FileManager.default.removeItem(atPath: folder) }
        tell("Fetching the new version from Google.")
        guard Tool.run("/usr/bin/curl", ["--silent", "--fail", "--proto", "=https", "--max-time", "3000", "--output", file, installer], 3060, silent: true)?.code == 0 else {
            return finish(false, "The new version could not be fetched from Google.")
        }
        guard let signature = Tool.run("/usr/sbin/pkgutil", ["--check-signature", file], 300), signature.code == 0,
              signature.text.contains("1. Developer ID Installer: Google LLC (\(google))") else { return finish(false, "What came was not signed by Google, so it was not installed.") }
        tell("Installing it.")
        let answer = Tool.run("/usr/sbin/installer", ["-pkg", file, "-target", "/"], 1800)
        ended { finish(answer?.code == 0, answer?.code == 0 ? "Chrome \(before) is the newest version." : "macOS could not install the new version.") }
    }

    /// It is run as root, so nobody but root may be able to change it, and it must be Google's.
    private static func updaterIsGoogles() -> Bool {
        var info = stat()
        guard lstat(updater, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == 0, info.st_mode & 0o022 == 0 else { return false }
        return Tool.run("/usr/bin/codesign", ["--verify", "--strict", "-R", "=anchor apple generic and certificate leaf[subject.OU] = \"\(google)\"", updater], 60)?.code == 0
    }

    /// The version Google gives to everybody now, by its public list; nil when that cannot be read.
    private static func newestChrome() -> String? {
        let list = "https://versionhistory.googleapis.com/v1/chrome/platforms/mac/channels/stable/versions/all/releases?filter=endtime%3Dnone"
        guard let text = Tool.run("/usr/bin/curl", ["--silent", "--fail", "--proto", "=https", "--max-time", "30", list], 40)?.text,
              let answer = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let releases = answer["releases"] as? [[String: Any]] else { return nil }
        return releases.filter { ($0["fraction"] as? Double ?? 0) >= 0.5 }.compactMap { $0["version"] as? String }.max { $0.compare(anyspace: $1) == .orderedAscending }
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

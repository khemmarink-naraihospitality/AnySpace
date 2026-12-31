import AppKit
import SystemConfiguration

/// The few windows there are: a notice when IT has ordered something, and enrolling.
enum Window {
    static func start() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Without a menu ⌘V does nothing, and an enrollment code is there to be pasted.
        let menu = NSMenu(), holder = NSMenuItem(), edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        holder.submenu = edit
        menu.addItem(holder)
        app.mainMenu = menu
        // Without this macOS shows the window, but neither a screen reader nor anything else can read or press it.
        app.finishLaunching()
    }

    /// The number of the button pressed.
    static func ask(_ title: String, _ text: String, _ buttons: [String], field: NSView? = nil, seconds: Double? = nil) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        if buttons.count > 1 { alert.buttons.last!.keyEquivalent = "\u{1b}" }
        if let icon = ["/Applications/AnySpace.app"].first(where: FileManager.default.fileExists) { alert.icon = NSWorkspace.shared.icon(forFile: icon) }
        alert.accessoryView = field
        alert.layout()
        alert.window.level = .floating
        if field is NSTextField { alert.window.initialFirstResponder = field }
        if let seconds {
            RunLoop.main.add(Timer(timeInterval: seconds, repeats: false) { _ in NSApp.abortModal() }, forMode: .common)
        }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}

enum Notice {
    /// From root: opens the notice for whoever is at the screen, and does not wait for it. False when nobody is.
    @discardableResult
    static func show(_ kind: String, _ detail: String) -> Bool {
        var user: uid_t = 0
        guard let name = SCDynamicStoreCopyConsoleUser(nil, &user, nil) as String?, name != "loginwindow", user != 0 else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["asuser", "\(user)", "/usr/bin/sudo", "-u", "#\(user)", Place.program, "--notice", kind, detail]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return (try? process.run()) != nil
    }

    /// As that person.
    static func window(_ kind: String, _ detail: String) {
        Window.start()
        if kind == "update" {
            let pressed = Window.ask("NHG IT asks you to update macOS",
                "\(detail.prefix(200)) is ready for this Mac. Save your work, then press Update in Software Update. This Mac restarts by itself to finish.",
                ["Open Software Update", "Later"])
            if pressed == 0 { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preferences.softwareupdate")!) }
            return
        }
        let minutes = min(max(Int(detail) ?? 5, 1), 60)
        _ = Window.ask("This Mac will \(kind == "restart" ? "restart" : "shut down") in \(minutes == 1 ? "1 minute" : "\(minutes) minutes")",
            "NHG IT has ordered it. Please save your work now: what is not saved by then is lost.", ["OK"], seconds: Double(minutes * 60))
    }
}

/// Enrolling: a one-time code, the property, and an administrator's password.
enum Enroll {
    static func run() -> Int32 {
        Window.start()
        if let now = Status.load() {
            guard Window.ask("Keep this Mac's enrollment and update its monitoring?",
                "Property: \(now.property_name). It gets the monitoring program of version \(ourVersion). macOS asks for an administrator's password.",
                ["Update", "Cancel"]) == 0 else { return Exit.cancelled }
            return ended(asAdministrator())
        }
        let code = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        code.placeholderString = "Enrollment code"
        var trouble = ""
        while true {
            guard Window.ask("Enroll this Mac in NHG OneSpace", trouble + """
                Enter the one-time enrollment code issued by your IT administrator.

                This Mac then reports hardware, software, macOS updates, security settings and IP addresses to NHG OneSpace. From there IT can update macOS and Google Chrome, restart or shut down this Mac. Nothing else can be run on it.
                """, ["Continue", "Cancel"], field: code) == 0 else { return Exit.cancelled }
            let typed = code.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let found = (1...512).contains(typed.utf8.count) ? try? Server.post("/enrollment-options", typed)["properties"] as? [String] : nil
            let properties = (found ?? []).filter { !$0.isEmpty && $0.count <= 200 }
            if properties.isEmpty {
                trouble = "That code did not work, or OneSpace could not be reached. Try again, or ask for a new code.\n\n"
                continue
            }
            let choice = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
            choice.addItems(withTitles: Array(properties.prefix(500)))
            guard Window.ask("Which property does this Mac belong to?", "macOS then asks for an administrator's password, to install the monitoring program.",
                             ["Enroll", "Cancel"], field: choice) == 0, let property = choice.titleOfSelectedItem else { return Exit.cancelled }
            // Handed over in a file only this person can read, never on a command line. Root deletes it at once.
            let file = NSTemporaryDirectory() + "anyspace-" + UUID().uuidString
            guard let data = try? JSONEncoder().encode(["code": typed, "property_name": property]),
                  FileManager.default.createFile(atPath: file, contents: data, attributes: [.posixPermissions: 0o600]) else { return ended(Exit.files) }
            defer { unlink(file) }
            return ended(asAdministrator(file))
        }
    }

    /// macOS shows its own window for the password. This program never sees it.
    private static func asAdministrator(_ file: String? = nil) -> Int32 {
        let script = ["on run argv", "set work to quoted form of (item 1 of argv) & \" --install\"",
                      "if (count of argv) > 1 then set work to work & \" \" & quoted form of (item 2 of argv)",
                      "do shell script work with prompt \"AnySpace installs its monitoring program.\" with administrator privileges", "end run"]
        guard let answer = Tool.run("/usr/bin/osascript", script.flatMap { ["-e", $0] } + [Agent.ownPath()] + (file.map { [$0] } ?? []), 600, errors: true) else { return Exit.failed }
        if answer.code == 0 { return 0 }
        // "... execution error: User canceled. (-128)", or our own number in its place
        let number = answer.text.split(separator: "(").last.flatMap { Int32($0.prefix { $0 != ")" }) } ?? Exit.failed
        return number == -128 ? Exit.cancelled : number
    }

    private static func ended(_ code: Int32) -> Int32 {
        switch code {
        case 0: _ = Window.ask("Monitoring installed", "Check this Mac's first report in the console before going on to the next one.", ["OK"])
        case Exit.cancelled: break
        default:
            let why = [Exit.busy: "This Mac is carrying out an order from IT, such as an update. Try again when it has finished.",
                       Exit.server: "OneSpace refused the enrollment or could not be reached. Ask for a new code.",
                       Exit.enrollment: "The enrollment on this Mac could not be read. Ask IT to remove it and enroll again.",
                       Exit.jobs: "macOS did not start the monitoring program. Look in System Settings > General > Login Items."][code]
            _ = Window.ask("Monitoring was not installed", (why ?? "Something on this Mac was not as expected. Contact IT.") + " (Status \(code))", ["OK"])
        }
        return code
    }
}

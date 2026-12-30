import Foundation

let ourVersion = "4.0.0"

#if TESTAPI
// Only the build that is tried on a test machine against its own stand-in server. Never released.
let apiBase = "http://127.0.0.1:8099/api/anyspace"
#else
let apiBase = "https://one.nhgspace.com/api/anyspace"
#endif

/// How the program ends: the Windows one's numbers, where they mean the same.
enum Exit {
    static let cancelled: Int32 = 2, notEnrolled: Int32 = 3, older: Int32 = 4, notRoot: Int32 = 21, folder: Int32 = 24
    static let files: Int32 = 25, server: Int32 = 26, jobs: Int32 = 28, failed: Int32 = 30, busy: Int32 = 44, enrollment: Int32 = 45
}

struct Fault: Error {
    let exit: Int32
    init(_ exit: Int32) { self.exit = exit }
}

enum Place {
    static let folder = "/Library/Application Support/AnySpace Endpoint"
    static let enrollment = folder + "/enrollment.json" // root's alone: it holds this Mac's key
    static let status = folder + "/status.json" // for anybody: no secrets
    static let tools = "/Library/PrivilegedHelperTools"
    // What launchd runs as root must not be a file the user may change, so not the one in Applications.
    static let program = tools + "/com.naraihospitality.anyspace.endpoint"
}

/// What this Mac was given when it was enrolled.
struct Enrollment: Codable {
    let device_id: String, property_name: String, token: String

    static func load() throws -> Enrollment {
        guard let data = Files.read(Place.enrollment, privateToRoot: true),
              let found = try? JSONDecoder().decode(Enrollment.self, from: data), UUID(uuidString: found.device_id) != nil,
              !found.property_name.isEmpty, (1...4096).contains(found.token.utf8.count) else { throw Fault(Exit.enrollment) }
        return found
    }
}

/// How it stands, for the app's Health page and for the Enroll window.
struct Status: Codable {
    var version: String, property_name: String, last_report_at: Date?

    static func load() -> Status? {
        Files.read(Place.status).flatMap { try? JSONDecoder().decode(Status.self, from: $0) }
    }

    func save() throws { try Files.write(JSONEncoder().encode(self), Place.status, 0o644) }

    static func say() -> Int32 {
        guard let now = load() else {
            print("This Mac is not enrolled in NHG OneSpace.")
            return Exit.notEnrolled
        }
        if now.version.compare(anyspace: ourVersion) == .orderedAscending {
            print("Enrolled to \(now.property_name). Its monitoring program is version \(now.version), and this app brings \(ourVersion).")
            return Exit.older
        }
        let form = DateFormatter()
        form.locale = Locale(identifier: "en_GB")
        form.dateFormat = "d MMM yyyy, HH:mm"
        print("Enrolled to \(now.property_name). " + (now.last_report_at.map { "Last report: \(form.string(from: $0))." } ?? "It has not reported yet."))
        return 0
    }
}

extension String {
    func compare(anyspace other: String) -> ComparisonResult { compare(other, options: .numeric) }
}

/// The two things launchd runs for us.
struct Job {
    let label: String, mode: String, every: Int
    static let report = Job(label: "com.naraihospitality.anyspace.report", mode: "--report", every: 900)
    static let commands = Job(label: "com.naraihospitality.anyspace.commands", mode: "--commands", every: 300)
    static let all = [report, commands]

    var file: String { "/Library/LaunchDaemons/\(label).plist" }
    var isRunning: Bool { launchctl("print", "system/\(label)")?.text.contains("\n\tstate = running") == true }

    @discardableResult
    private func launchctl(_ words: String...) -> Tool.Answer? { Tool.run("/bin/launchctl", words, 60) }

    func write() throws {
        let job: [String: Any] = [
            "Label": label, "ProgramArguments": [Place.program, mode], "StartInterval": every, "RunAtLoad": true,
            "AbandonProcessGroup": true, // a restart that is under way, and its notice, outlive the program that began them
            "AssociatedBundleIdentifiers": "com.naraihospitality.anyspace", // the name shown in Login Items
        ]
        try Files.write(PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0), file, 0o644)
    }

    func start() throws {
        launchctl("enable", "system/\(label)")
        for _ in 0..<10 { // one that was just stopped may take a moment to be gone
            if launchctl("bootstrap", "system", file)?.code == 0 { return }
            sleep(1)
        }
        throw Fault(Exit.jobs)
    }

    func stop() { launchctl("bootout", "system/\(label)") }
}

enum Agent {
    /// As root, after an administrator's password. With a file: the code and the property the person chose,
    /// to enroll with. Without: keeps the enrollment there is and only brings this version.
    static func install(_ choice: String?) throws {
        guard geteuid() == 0 else { throw Fault(Exit.notRoot) }
        // An order from IT in progress, such as an update, is not cut short. Asking alone takes a second or two.
        var waited = 0
        while Job.commands.isRunning {
            if waited == 15 { throw Fault(Exit.busy) }
            sleep(1)
            waited += 1
        }
        let program = try Data(contentsOf: URL(fileURLWithPath: ownPath()))
        try Files.folder(Place.folder)
        try Files.folder(Place.tools)
        let enrollment: Enrollment
        if let choice {
            enrollment = try enroll(choice)
            try Files.write(JSONEncoder().encode(enrollment), Place.enrollment, 0o600)
        } else {
            enrollment = try .load()
        }
        Job.all.forEach { $0.stop() }
        try Files.write(program, Place.program, 0o755)
        for job in Job.all { try job.write() }
        try Status(version: ourVersion, property_name: enrollment.property_name, last_report_at: choice == nil ? Status.load()?.last_report_at : nil).save()
        for job in Job.all { try job.start() }
    }

    private static func enroll(_ choice: String) throws -> Enrollment {
        let data = Files.read(choice)
        unlink(choice)
        guard let data, let chosen = try? JSONDecoder().decode([String: String].self, from: data),
              let code = chosen["code"], let property = chosen["property_name"] else { throw Fault(Exit.files) }
        guard let answer = try? Server.post("/enroll", code, ["property_name": property]),
              let id = UUID(uuidString: answer["device_id"] as? String ?? ""), answer["property_name"] as? String == property,
              let token = answer["token"] as? String, (1...4096).contains(token.utf8.count) else { throw Fault(Exit.server) }
        return Enrollment(device_id: id.uuidString.lowercased(), property_name: property, token: token)
    }

    /// sudo /Library/PrivilegedHelperTools/com.naraihospitality.anyspace.endpoint --remove
    static func remove() throws {
        guard geteuid() == 0 else { throw Fault(Exit.notRoot) }
        for job in Job.all {
            job.stop()
            unlink(job.file)
        }
        for file in [Place.program, Place.enrollment, Place.status] { unlink(file) }
        rmdir(Place.folder)
    }

    static func report() throws {
        let enrollment = try Enrollment.load()
        try Server.post("/report", enrollment.token, Inventory.collect(enrollment.device_id))
        try Status(version: ourVersion, property_name: enrollment.property_name, last_report_at: Date()).save()
    }

    static func ownPath() -> String {
        var path = [CChar](repeating: 0, count: 4096)
        proc_pidpath(getpid(), &path, UInt32(path.count))
        return String(cString: path)
    }
}

/// Files of ours, written by root. A link in the place of one of them is never followed.
enum Files {
    static func read(_ path: String, privateToRoot: Bool = false) -> Data? {
        let file = open(path, O_RDONLY | O_NOFOLLOW)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 65536 else { return nil }
        if privateToRoot && (info.st_uid != 0 || info.st_mode & 0o077 != 0) { return nil }
        return FileHandle(fileDescriptor: file, closeOnDealloc: false).readDataToEndOfFile()
    }

    /// Whole or not at all: beside it first, and then in its place.
    static func write(_ data: Data, _ path: String, _ mode: mode_t) throws {
        let new = path + ".new"
        unlink(new)
        let file = open(new, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard file >= 0 else { throw Fault(Exit.files) }
        defer { close(file) }
        let written = data.withUnsafeBytes { bytes -> Bool in
            var done = 0
            while done < bytes.count {
                let n = Darwin.write(file, bytes.baseAddress! + done, bytes.count - done)
                if n <= 0 { return false }
                done += n
            }
            return true
        }
        guard written, fchown(file, 0, 0) == 0, fchmod(file, mode) == 0, fsync(file) == 0, rename(new, path) == 0 else {
            unlink(new)
            throw Fault(Exit.files)
        }
    }

    /// A folder only root may change.
    static func folder(_ path: String) throws {
        if mkdir(path, 0o755) == 0 { chown(path, 0, 0); chmod(path, 0o755) }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == 0, info.st_mode & 0o022 == 0 else { throw Fault(Exit.folder) }
    }
}

/// macOS's own tools. What they print is read as text and never run.
enum Tool {
    struct Answer { let code: Int32, text: String }

    /// nil when it could not be started or did not end in time. `errors`: with what it prints as errors.
    static func run(_ tool: String, _ words: [String], _ seconds: Double, errors: Bool = false, silent: Bool = false) -> Answer? {
        let process = Process(), pipe = Pipe(), ended = DispatchSemaphore(value: 0), read = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = words
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "LANG": "C", "HOME": NSHomeDirectory()]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = silent ? FileHandle.nullDevice : pipe
        process.standardError = errors && !silent ? pipe : FileHandle.nullDevice
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { return nil }
        var said = Data()
        if silent { read.signal() } else {
            DispatchQueue.global().async {
                said = pipe.fileHandleForReading.readDataToEndOfFile()
                read.signal()
            }
        }
        if ended.wait(timeout: .now() + seconds) == .timedOut {
            process.terminate()
            return nil
        }
        guard read.wait(timeout: .now() + 5) == .success else { return nil }
        return Answer(code: process.terminationStatus, text: String(decoding: said.prefix(2_000_000), as: UTF8.self))
    }

    /// Its first line, when it ended well.
    static func line(_ tool: String, _ words: String...) -> String? {
        guard let answer = run(tool, words, 20), answer.code == 0 else { return nil }
        let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// One request to OneSpace: no redirects, nothing kept, and no more of an answer than a short one.
final class Server: NSObject, URLSessionDataDelegate {
    struct Refused: Error { let status: Int }
    private var answer = Data(), failure: Error?
    private let ended = DispatchSemaphore(value: 0)

    @discardableResult
    static func post(_ path: String, _ token: String, _ body: [String: Any]? = nil) throws -> [String: Any] {
        let call = Server(), settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 35
        settings.timeoutIntervalForResource = 90
        let session = URLSession(configuration: settings, delegate: call, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: URL(string: apiBase + path)!)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let task = session.dataTask(with: request)
        task.resume()
        call.ended.wait()
        if let failure = call.failure { throw failure }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Refused(status: status) }
        return (try? JSONSerialization.jsonObject(with: call.answer)) as? [String: Any] ?? [:]
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        answer.append(data)
        if answer.count > 65536 { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        failure = error
        ended.signal()
    }
}

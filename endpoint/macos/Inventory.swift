import Foundation
import SystemConfiguration

/// What this Mac reports of itself (schema 1, the same as the Windows program's). Read only: null is "not known".
enum Inventory {
    static func collect(_ id: String, updates: Bool = true) -> [String: Any] {
        var errors: [String] = []
        func known(_ name: String, _ value: Any?) -> Any {
            if value == nil { errors.append(name) }
            return value ?? NSNull()
        }
        let form = ISO8601DateFormatter()
        var report: [String: Any] = [
            "schema_version": 1, "platform": "macos", "device_id": id,
            "collected_at": form.string(from: Date()), "hostname": name(),
            "os": known("os", system()), "hardware": known("hardware", hardware()), "disks": known("disks", disks()),
            "ip_addresses": known("network", addresses()), "software": known("software", software()),
            "firewall": known("firewall", firewall()), "mac_security": security(),
            "last_boot_at": known("last_boot", started().map(form.string(from:))),
            // Not claimed: whose antivirus a Mac has, or its accounts, is not read.
            "defender": NSNull(), "antivirus": NSNull(), "local_users": NSNull(), "restart_needed": NSNull(),
        ]
        report["patches"] = known("patches", updates ? SoftwareUpdate.list().map { found in
            ["missing_count": found.count,
             "missing": found.prefix(500).map { ["title": $0.title, "kb": [String](), "severity": NSNull()] as [String: Any] }] as [String: Any]
        } : nil)
        report["errors"] = errors
        return report
    }

    /// The name it has on the network: plain letters, so that it can be typed.
    static func name() -> String { SCDynamicStoreCopyLocalHostName(nil) as String? ?? ProcessInfo.processInfo.hostName }

    private static func system() -> [String: Any]? {
        guard let version = Tool.line("/usr/bin/sw_vers", "-productVersion"), let build = Tool.line("/usr/bin/sw_vers", "-buildVersion"),
              let kind = Tool.line("/usr/bin/uname", "-m") else { return nil }
        return ["Caption": "macOS " + version, "Version": version, "BuildNumber": build, "OSArchitecture": kind]
    }

    private static func hardware() -> [String: Any]? {
        guard let model = Tool.line("/usr/sbin/sysctl", "-n", "hw.model") else { return nil }
        let info = ProcessInfo.processInfo
        return ["Manufacturer": "Apple", "Model": model, "TotalPhysicalMemory": info.physicalMemory, "NumberOfLogicalProcessors": info.processorCount]
    }

    private static func disks() -> [[String: Any]]? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let volume = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys), let size = volume.volumeTotalCapacity,
              let free = volume.volumeAvailableCapacity else { return nil }
        // As Finder counts it: with what macOS would clear by itself.
        return [["drive": "/", "size_bytes": size, "free_bytes": max(Int64(free), volume.volumeAvailableCapacityForImportantUsage ?? 0)]]
    }

    private static func addresses() -> [String]? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var found = Set<String>()
        for item in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let item = item?.pointee, let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  item.ifa_flags & UInt32(IFF_UP) != 0, item.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let value = String(cString: text)
            if !value.hasPrefix("169.254.") { found.insert(value) }
        }
        return Array(found.sorted().prefix(32))
    }

    private static func software() -> [[String: Any]]? {
        var found: [[String: Any]] = []
        for folder in ["/Applications", "/Applications/Utilities", "/System/Applications"] {
            for item in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where item.hasSuffix(".app") {
                guard let info = NSDictionary(contentsOfFile: "\(folder)/\(item)/Contents/Info.plist") else { continue }
                found.append(["name": String(item.dropLast(4).prefix(500)), "version": String(appVersion(info).prefix(200)), "publisher": ""])
            }
        }
        return found.isEmpty ? nil : Array(found.prefix(1500))
    }

    static func appVersion(_ info: NSDictionary) -> String {
        info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? ""
    }

    private static func firewall() -> [[String: Any]]? {
        guard let on = says(Tool.line("/usr/libexec/ApplicationFirewall/socketfilterfw", "--getglobalstate"), "enabled", "disabled") else { return nil }
        return [["name": "Application Firewall", "enabled": on ? "True" : "False"]]
    }

    private static func security() -> [String: Any] {
        let bundle = "/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist"
        let xprotect = NSDictionary(contentsOfFile: "/Library/Apple" + bundle) ?? NSDictionary(contentsOfFile: bundle)
        return [
            "gatekeeper_enabled": says(Tool.line("/usr/sbin/spctl", "--status"), "assessments enabled", "assessments disabled") ?? NSNull(),
            "filevault_enabled": says(Tool.line("/usr/bin/fdesetup", "status"), "FileVault is On", "FileVault is Off") ?? NSNull(),
            "sip_enabled": says(Tool.line("/usr/bin/csrutil", "status"), "status: enabled", "status: disabled") ?? NSNull(),
            "xprotect_version": xprotect.map(appVersion) ?? NSNull(),
        ] as [String: Any]
    }

    private static func says(_ text: String?, _ yes: String, _ no: String) -> Bool? {
        guard let text else { return nil }
        return text.contains(no) ? false : text.contains(yes) ? true : nil
    }

    private static func started() -> Date? {
        var when = timeval(), size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &when, &size, nil, 0) == 0, when.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(when.tv_sec))
    }
}

/// Apple's own update service, by its command.
enum SoftwareUpdate {
    /// `system`: macOS itself, or anything else that restarts the Mac.
    struct Item { let label: String; var title: String, system: Bool }

    /// What Apple has for this Mac, or nil when it could not be asked.
    static func list() -> [Item]? {
        guard let answer = Tool.run("/usr/sbin/softwareupdate", ["--list"], 600, errors: true), answer.code == 0 else { return nil }
        let found = read(answer.text)
        return found.isEmpty && !answer.text.contains("No new software available") ? nil : found
    }

    static func read(_ text: String) -> [Item] {
        var found: [Item] = []
        for line in text.components(separatedBy: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("* Label: ") {
                found.append(Item(label: String(line.dropFirst(9)), title: String(line.dropFirst(9)), system: false))
            } else if line.hasPrefix("Title: "), let last = found.indices.last {
                // Title: macOS Tahoe 26.2, Version: 26.2, Size: 3614577KiB, Recommended: YES, Action: restart,
                found[last].title = String((line.components(separatedBy: ", Version:").first ?? line).dropFirst(7))
                found[last].system = line.contains("Action: ")
            }
        }
        return found
    }

    /// Whether it is there now.
    static func install(_ item: Item) -> Bool {
        guard let answer = Tool.run("/usr/sbin/softwareupdate", ["--install", item.label], 7200, errors: true), answer.code == 0 else { return false }
        return !answer.text.contains("No such update") && answer.text.contains("Done")
    }
}

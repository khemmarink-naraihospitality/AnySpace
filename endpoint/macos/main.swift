import Foundation

// AnySpace's monitoring program for a Mac. It is inside AnySpace.app, which only opens its windows
// (--enroll, --status); what runs in the background is a copy of it that belongs to the system
// (Agent.swift). It does the same as the Windows one in endpoint/windows/native.

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    switch arguments.first {
    case "--status" where arguments.count == 1:
        exit(Status.say())
    case "--enroll" where arguments.count == 1:
        exit(Enroll.run())
    case "--install" where arguments.count <= 2:
        try Agent.install(arguments.dropFirst().first)
    case "--remove" where arguments.count == 1:
        try Agent.remove()
    case "--report" where arguments.count == 1:
        alarm(12 * 60) // launchd sets no limit of its own
        try Agent.report()
    case "--commands" where arguments.count == 1:
        alarm(4 * 3600)
        try Commands.run()
    case "--notice" where arguments.count == 3:
        Notice.window(arguments[1], arguments[2])
    case "--test-inventory" where arguments.count == 1:
        // Its shape only: nothing is sent or printed.
        let report = Inventory.collect(UUID().uuidString, updates: false)
        guard JSONSerialization.isValidJSONObject(report), report["os"] is [String: Any], report["hardware"] is [String: Any],
              !(report["hostname"] as? String ?? "").isEmpty else { exit(31) }
    default:
        exit(Exit.notRoot)
    }
} catch let fault as Fault {
    exit(fault.exit)
} catch {
    exit(Exit.failed)
}

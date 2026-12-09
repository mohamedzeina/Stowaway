import Foundation
@testable import StowawayCore

/// A Mac inside a temporary folder: every path is mapped under `root`, and
/// the administrator scripts run for real in `sh`, with stand-ins only for
/// `launchctl` (which records what it was asked), `chown` and the
/// root-owner check (which can't pass without root). For SW-43's tests.
final class SandboxSystem: System, @unchecked Sendable {
    let root: String
    let homeDirectory = "/Users/me"
    let userID = 501
    private let live = LiveSystem()
    private let lock = NSLock()
    private var launchctlLog: [[String]] = []
    /// Makes the next administrator prompt "cancelled".
    var cancelNextPrompt = false
    /// The owner the root-owner check reports.
    var storedOwner = "0"
    /// What `launchctl print <domain>` says, by domain.
    var domains: [String: String] = [:]

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("stowaway-sandbox-\(UUID().uuidString)").path
        for folder in ["/Library/LaunchDaemons", "/Library/LaunchAgents", "/Library/Application Support", "/Users/me/Library"] {
            try FileManager.default.createDirectory(atPath: root + folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    func real(_ path: String) -> String { root + path }

    var launchctlCommands: [[String]] { lock.withLock { launchctlLog } }

    func dumpBTM() throws -> String { "" }
    func contentsOfDirectory(atPath path: String) throws -> [String] { try live.contentsOfDirectory(atPath: real(path)) }
    func contents(atPath path: String) -> Data? { live.contents(atPath: real(path)) }
    func destinationOfSymbolicLink(atPath path: String) -> String? { live.destinationOfSymbolicLink(atPath: real(path)) }
    func fileExists(atPath path: String) -> Bool { live.fileExists(atPath: real(path)) }
    func applicationPath(forBundleIdentifier bundleIdentifier: String) -> String? { nil }
    func appInfo(atPath path: String) -> AppInfo? { nil }
    func installedApps() -> [AppInfo] { [] }
    func signature(atPath path: String) -> Signature? { nil }
    func launchdDomain(_ name: String) -> String? { domains[name] }
    func isRestricted(atPath path: String) -> Bool { false }
    func createDirectory(atPath path: String) throws { try live.createDirectory(atPath: real(path)) }
    func writeFile(_ data: Data, atPath path: String) throws { try live.writeFile(data, atPath: real(path)) }
    func moveItem(atPath path: String, toPath: String) throws { try live.moveItem(atPath: real(path), toPath: real(toPath)) }
    func removeItem(atPath path: String) throws { try live.removeItem(atPath: real(path)) }

    func launchctl(_ arguments: [String]) throws -> String {
        lock.withLock { launchctlLog.append(arguments) }
        return ""
    }

    func runAsAdministrator(_ script: String) throws {
        if cancelNextPrompt {
            cancelNextPrompt = false
            throw SystemError.failed("/usr/bin/osascript", status: 1, message: "execution error: User canceled. (-128)")
        }
        let log = root + "/launchctl.log"
        let stub = root + "/launchctl"
        try """
            #!/bin/sh
            echo "$*" >> \(shellQuoted(log))
            exit 0
            """.write(toFile: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub)
        let local = script
            .replacingOccurrences(of: "'/Library/", with: "'\(root)/Library/")
            .replacingOccurrences(of: "'/Users/", with: "'\(root)/Users/")
            .replacingOccurrences(of: "/bin/launchctl", with: stub)
            .replacingOccurrences(of: "/usr/sbin/chown", with: "/usr/bin/true")
            .replacingOccurrences(of: "owner_of() { /usr/bin/stat -f %u \"$1\"; }", with: "owner_of() { echo \(storedOwner); }")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", local]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        for line in ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n") {
            lock.withLock { launchctlLog.append(line.split(separator: " ").map(String.init)) }
        }
        try? FileManager.default.removeItem(atPath: log)
        guard process.terminationStatus == 0 else {
            throw SystemError.failed("/usr/bin/osascript", status: process.terminationStatus, message: message)
        }
    }
}

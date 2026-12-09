import AppKit
import Foundation

/// Everything Stowaway asks of the Mac it runs on (SW-13). The logic only
/// talks to this, so tests can hand it a `FakeSystem` instead of a real Mac.
/// Reading, and from M4 the changes the user asks for.
public protocol System: Sendable {
    /// The user's home folder, for `~/Library/LaunchAgents`.
    var homeDirectory: String { get }
    /// The user's numeric ID (`501`). The dump writes the home folder as
    /// `/Users/<this>` (SW-12).
    var userID: Int { get }

    /// The output of `sfltool dumpbtm`. On a real Mac this shows the
    /// system's admin password dialog and waits for it (SW-17), so only
    /// call it when the user asked for the full list.
    func dumpBTM() throws -> String

    /// The names in a folder; throws if it doesn't exist or can't be read.
    func contentsOfDirectory(atPath path: String) throws -> [String]
    /// A file's contents, following links; `nil` if it can't be read.
    func contents(atPath path: String) -> Data?
    /// Where a symbolic link points; `nil` if `path` isn't a link.
    func destinationOfSymbolicLink(atPath path: String) -> String?
    /// Whether a file exists, following links.
    func fileExists(atPath path: String) -> Bool

    /// The path of the installed app with this bundle identifier, if any.
    func applicationPath(forBundleIdentifier bundleIdentifier: String) -> String?
    /// The app bundle at `path`; `nil` if there's none.
    func appInfo(atPath path: String) -> AppInfo?
    /// The apps in the Applications folders (SW-20).
    func installedApps() -> [AppInfo]
    /// Who signed the program or bundle at `path` (SW-21); `nil` if it
    /// can't be read.
    func signature(atPath path: String) -> Signature?
    /// What `launchctl print <name>` prints for a launchd domain (`system`,
    /// `gui/501`); `nil` if it can't be read (SW-24).
    func launchdDomain(_ name: String) -> String?

    // MARK: Changing things (M4). Only called when the user asked.

    /// Run `launchctl` as the user, returning what it printed (SW-41).
    func launchctl(_ arguments: [String]) throws -> String
    /// Run an `sh` script as root, after macOS's administrator password
    /// prompt (SW-40). Throws if it's cancelled or the script fails.
    func runAsAdministrator(_ script: String) throws
    /// Whether the file carries the SIP `restricted` flag (SW-44).
    func isRestricted(atPath path: String) -> Bool
    /// Make a folder and any missing ones above it (SW-42).
    func createDirectory(atPath path: String) throws
    /// Write a file, replacing one that's there.
    func writeFile(_ data: Data, atPath path: String) throws
    /// Move a file or link; throws if something is already at `toPath`.
    func moveItem(atPath path: String, toPath: String) throws
    /// Delete a file or an empty folder: only Stowaway's own notes and
    /// entries, never a background item's files.
    func removeItem(atPath path: String) throws
}

public enum SystemError: Error, Equatable, CustomStringConvertible {
    /// The command couldn't be started at all.
    case couldNotRun(String, reason: String)
    /// The command ran and exited with a non-zero status.
    case failed(String, status: Int32, message: String)

    public var description: String {
        switch self {
        case let .couldNotRun(command, reason): "couldn't run \(command): \(reason)"
        case let .failed(command, status, message):
            "\(command) failed (exit status \(status))" + (message.isEmpty ? "" : ": \(message)")
        }
    }
}

/// The real Mac.
public struct LiveSystem: System {
    public init() {}

    public var homeDirectory: String { NSHomeDirectory() }

    public var userID: Int { Int(getuid()) }

    public func dumpBTM() throws -> String {
        try Self.run("/usr/bin/sfltool", ["dumpbtm"])
    }

    public func contentsOfDirectory(atPath path: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: path)
    }

    public func contents(atPath path: String) -> Data? {
        FileManager.default.contents(atPath: path)
    }

    public func destinationOfSymbolicLink(atPath path: String) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: path)
    }

    public func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    public func launchdDomain(_ name: String) -> String? {
        try? Self.run("/bin/launchctl", ["print", name])
    }

    public func launchctl(_ arguments: [String]) throws -> String {
        try Self.run("/bin/launchctl", arguments)
    }

    public func runAsAdministrator(_ script: String) throws {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        _ = try Self.run("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"])
    }

    public func isRestricted(atPath path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return info.st_flags & UInt32(SF_RESTRICTED) != 0
    }

    public func createDirectory(atPath path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    public func writeFile(_ data: Data, atPath path: String) throws {
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    public func moveItem(atPath path: String, toPath: String) throws {
        try FileManager.default.moveItem(atPath: path, toPath: toPath)
    }

    public func removeItem(atPath path: String) throws {
        try FileManager.default.removeItem(atPath: path)
    }

    public func applicationPath(forBundleIdentifier bundleIdentifier: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)?.path
    }

    public func appInfo(atPath path: String) -> AppInfo? {
        var isFolder: ObjCBool = false
        guard path.hasSuffix(".app"), FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            return nil
        }
        let url = URL(fileURLWithPath: path)
        var name = (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? url.lastPathComponent
        if name.hasSuffix(".app") { name.removeLast(4) }
        return AppInfo(path: path, bundleIdentifier: Bundle(path: path)?.bundleIdentifier, name: name)
    }

    /// `/Applications`, `~/Applications` and `/System/Applications`, and
    /// one level of folders inside them (`Utilities`, `TeX`).
    public func installedApps() -> [AppInfo] {
        let roots = ["/Applications", (homeDirectory as NSString).appendingPathComponent("Applications"), "/System/Applications"]
        var apps: [AppInfo] = []
        for root in roots {
            for name in ((try? contentsOfDirectory(atPath: root)) ?? []).sorted() where !name.hasPrefix(".") {
                let path = (root as NSString).appendingPathComponent(name)
                if name.hasSuffix(".app") {
                    if let app = appInfo(atPath: path) { apps.append(app) }
                } else {
                    for inner in ((try? contentsOfDirectory(atPath: path)) ?? []).sorted() where inner.hasSuffix(".app") {
                        if let app = appInfo(atPath: (path as NSString).appendingPathComponent(inner)) { apps.append(app) }
                    }
                }
            }
        }
        return apps
    }

    /// Run a program and return what it printed. What it prints to standard
    /// error goes to a temporary file, so neither pipe can fill up and stall it.
    static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let command = ([executable] + arguments).joined(separator: " ")
        let errorFile = FileManager.default.temporaryDirectory.appendingPathComponent("stowaway-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: errorFile.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errorFile) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = try FileHandle(forWritingTo: errorFile)
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw SystemError.couldNotRun(command, reason: error.localizedDescription)
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
            throw SystemError.failed(command, status: process.terminationStatus,
                                     message: message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return String(decoding: data, as: UTF8.self)
    }
}

extension Inventory {
    /// Read everything from `system` and merge it. The launchd folders are
    /// always read (no password); the dump only when `includingDump` is
    /// set, since it asks for an admin password (SW-17). If the dump fails,
    /// is cancelled or can't be read, the list falls back to the launchd
    /// folders and `dumpProblem` says why (SW-16). Never throws.
    public static func read(from system: System, includingDump: Bool, knownItems: KnownItems = .bundled) -> Inventory {
        let scan = LaunchdScan.scan(LaunchdFolder.standard(home: system.homeDirectory), system: system)
        var dump: BTMDump?
        var problem: DumpProblem?
        if includingDump {
            switch Result(catching: { try system.dumpBTM() }) {
            case let .failure(error):
                problem = dumpProblem(for: error)
            case let .success(text) where text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                problem = .empty
            case let .success(text):
                let parsed = BTMDump.parse(text)
                if parsed.groups.isEmpty {
                    problem = .unreadable(warnings: parsed.warnings.count)
                } else {
                    dump = parsed
                }
            }
        }
        var inventory = merge(dump: dump, scan: scan, homes: [system.userID: system.homeDirectory],
                              currentUserID: system.userID, apps: AppCatalog(system))
        inventory.dumpProblem = problem
        return inventory
            .findingOrphans(exists: { system.fileExists(atPath: $0) })
            .readingSignatures { system.signature(atPath: $0) }
            .readingRunStates(system: system.launchdDomain("system").map(LaunchdDomain.parse),
                              user: system.launchdDomain("gui/\(system.userID)").map(LaunchdDomain.parse))
            .identifyingKnownItems(knownItems)
            .readingProtection { system.isRestricted(atPath: $0) }
    }

    /// A failure whose message mentions cancelling is the user saying no to
    /// the password dialog.
    static func dumpProblem(for error: Error) -> DumpProblem {
        let text = "\(error)"
        if text.range(of: "cancel", options: .caseInsensitive) != nil { return .cancelled }
        return .failed(text)
    }
}

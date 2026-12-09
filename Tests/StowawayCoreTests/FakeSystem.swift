import Foundation
@testable import StowawayCore

/// A made-up Mac for tests (SW-13): files, links and apps in memory, and a
/// dump that returns whatever the test says. Counts how often the dump was
/// asked for, since on a real Mac each time shows a password dialog.
final class FakeSystem: System, @unchecked Sendable {
    let homeDirectory: String
    let userID: Int
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var links: [String: String] = [:]
    private var folders: Set<String> = []
    private var apps: [AppInfo] = []
    private var installed: Set<String> = []
    private var signatures: [String: Signature] = [:]
    private var domains: [String: String] = [:]
    private var dump: Result<String, SystemError> = .failure(.couldNotRun("sfltool dumpbtm", reason: "no dump in this test"))
    private var dumpCalls = 0
    private var launchctlCalls: [[String]] = []
    private var launchctlFailures: [String: String] = [:]
    private var adminScripts: [String] = []
    private var adminResult: Result<Void, SystemError> = .success(())

    init(home: String = "/Users/me", userID: Int = 501) {
        homeDirectory = home
        self.userID = userID
    }

    // MARK: Setting it up

    func addFile(_ path: String, _ data: Data) {
        locked {
            files[path] = data
            addFolders(for: path)
        }
    }

    func addPlist(_ path: String, _ plist: [String: Any]) throws {
        addFile(path, try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
    }

    func addLink(_ path: String, to destination: String) {
        locked {
            links[path] = destination
            addFolders(for: path)
        }
    }

    func addFolder(_ path: String) { locked { addFolders(for: path + "/x") } }

    /// An app; `installed` ones are in an Applications folder.
    func addApp(_ path: String, bundleIdentifier: String?, name: String, installed isInstalled: Bool = true) {
        locked {
            apps.append(AppInfo(path: path, bundleIdentifier: bundleIdentifier, name: name))
            if isInstalled { installed.insert(path) }
        }
    }

    func setDump(_ result: Result<String, SystemError>) { locked { dump = result } }

    func setSignature(_ signature: Signature, at path: String) { locked { signatures[path] = signature } }

    /// What `launchctl print <name>` prints.
    func setLaunchdDomain(_ name: String, _ text: String) { locked { domains[name] = text } }

    var dumpCallCount: Int { locked { dumpCalls } }

    /// Make `launchctl <verb> …` fail with this message.
    func failLaunchctl(_ verb: String, with message: String) { locked { launchctlFailures[verb] = message } }
    func setAdminResult(_ result: Result<Void, SystemError>) { locked { adminResult = result } }
    var launchctlCommands: [[String]] { locked { launchctlCalls } }
    var adminScriptsRun: [String] { locked { adminScripts } }

    // MARK: System

    func dumpBTM() throws -> String {
        try locked {
            dumpCalls += 1
            return try dump.get()
        }
    }

    func contentsOfDirectory(atPath path: String) throws -> [String] {
        try locked {
            guard folders.contains(path) else { throw CocoaError(.fileReadNoSuchFile) }
            let children = (Array(files.keys) + Array(links.keys) + Array(folders))
                .filter { ($0 as NSString).deletingLastPathComponent == path && $0 != path }
                .map { ($0 as NSString).lastPathComponent }
            return Array(Set(children))
        }
    }

    func contents(atPath path: String) -> Data? {
        locked { files[resolved(path)] }
    }

    func destinationOfSymbolicLink(atPath path: String) -> String? {
        locked { links[path] }
    }

    func fileExists(atPath path: String) -> Bool {
        locked {
            let target = resolved(path)
            return files[target] != nil || folders.contains(target)
        }
    }

    func applicationPath(forBundleIdentifier bundleIdentifier: String) -> String? {
        locked { apps.first { $0.bundleIdentifier == bundleIdentifier }?.path }
    }

    func appInfo(atPath path: String) -> AppInfo? {
        locked { apps.first { $0.path == path } }
    }

    func installedApps() -> [AppInfo] {
        locked { apps.filter { installed.contains($0.path) } }
    }

    func signature(atPath path: String) -> Signature? {
        locked { signatures[path] }
    }

    func launchdDomain(_ name: String) -> String? {
        locked { domains[name] }
    }

    func launchctl(_ arguments: [String]) throws -> String {
        try locked {
            launchctlCalls.append(arguments)
            if let verb = arguments.first, let message = launchctlFailures[verb] {
                throw SystemError.failed("/bin/launchctl " + arguments.joined(separator: " "), status: 5, message: message)
            }
            return ""
        }
    }

    /// What the "root" script does to the fake's files, when a test wants
    /// its effect: called after a successful prompt, outside the lock.
    var onAdministrator: ((FakeSystem, String) throws -> Void)?

    func runAsAdministrator(_ script: String) throws {
        try locked {
            adminScripts.append(script)
            try adminResult.get()
        }
        try onAdministrator?(self, script)
    }

    private var restricted: Set<String> = []
    /// Mark a path as SIP-restricted.
    func setRestricted(_ path: String) { locked { _ = restricted.insert(path) } }
    func isRestricted(atPath path: String) -> Bool { locked { restricted.contains(path) } }

    private var failingMoves = false
    /// Make every move fail, as a full disk or a locked file would.
    func failMoves() { locked { failingMoves = true } }

    func createDirectory(atPath path: String) throws {
        locked { addFolders(for: path + "/x") }
    }

    func writeFile(_ data: Data, atPath path: String) throws {
        locked {
            files[path] = data
            addFolders(for: path)
        }
    }

    func moveItem(atPath path: String, toPath: String) throws {
        try locked {
            if failingMoves { throw CocoaError(.fileWriteNoPermission) }
            guard files[toPath] == nil, links[toPath] == nil, !folders.contains(toPath) else { throw CocoaError(.fileWriteFileExists) }
            guard folders.contains((toPath as NSString).deletingLastPathComponent) else { throw CocoaError(.fileNoSuchFile) }
            if let link = links.removeValue(forKey: path) {
                links[toPath] = link
            } else if let data = files.removeValue(forKey: path) {
                files[toPath] = data
            } else {
                throw CocoaError(.fileNoSuchFile)
            }
        }
    }

    func removeItem(atPath path: String) throws {
        try locked {
            if files.removeValue(forKey: path) != nil || links.removeValue(forKey: path) != nil { return }
            guard folders.contains(path) else { throw CocoaError(.fileNoSuchFile) }
            let inside = (Array(files.keys) + Array(links.keys) + Array(folders)).contains { $0.hasPrefix(path + "/") }
            if inside { throw CocoaError(.fileWriteNoPermission) }
            folders.remove(path)
        }
    }

    // MARK: Helpers (call with the lock held)

    private func resolved(_ path: String) -> String {
        var path = path
        var hops = 0
        while let next = links[path], hops < 8 {
            path = next
            hops += 1
        }
        return path
    }

    private func addFolders(for path: String) {
        var folder = (path as NSString).deletingLastPathComponent
        while !folder.isEmpty, folder != "/" {
            folders.insert(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}

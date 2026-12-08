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
    private var apps: [String: String] = [:]
    private var dump: Result<String, SystemError> = .failure(.couldNotRun("sfltool dumpbtm", reason: "no dump in this test"))
    private var dumpCalls = 0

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

    func addApp(_ bundleIdentifier: String, at path: String) { locked { apps[bundleIdentifier] = path } }

    func setDump(_ result: Result<String, SystemError>) { locked { dump = result } }

    var dumpCallCount: Int { locked { dumpCalls } }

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
        locked { apps[bundleIdentifier] }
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

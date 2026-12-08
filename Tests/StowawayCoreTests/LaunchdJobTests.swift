import Foundation
import Testing
@testable import StowawayCore

/// Every test works in its own temporary folder, never the real
/// LaunchAgents or LaunchDaemons folders.
@Suite struct LaunchdJobTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("stowaway-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // No deinit on a struct: clean up at the end of each test instead.
    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    private func folder(_ name: String, _ domain: LaunchdFolder.Domain = .userAgent) throws -> LaunchdFolder {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return LaunchdFolder(path: url.path, domain: domain)
    }

    private func write(_ plist: [String: Any], to folder: LaunchdFolder, as name: String,
                       format: PropertyListSerialization.PropertyListFormat = .xml) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try data.write(to: URL(fileURLWithPath: folder.path).appendingPathComponent(name))
    }

    private func job(_ plist: [String: Any]) throws -> LaunchdJob {
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        return try LaunchdJob.parse(data, path: "/x.plist", domain: .userAgent)
    }

    // MARK: Reading one plist

    @Test func readsAnUpdaterAgent() throws {
        defer { cleanUp() }
        let updater = try job([
            "Label": "com.example.updater",
            "ProgramArguments": ["/Applications/Example.app/Contents/Updater", "--check"],
            "RunAtLoad": true,
            "StartInterval": 3600,
            "LimitLoadToSessionType": "Aqua",
        ])
        #expect(updater.label == "com.example.updater")
        #expect(updater.executable == "/Applications/Example.app/Contents/Updater")
        #expect(updater.arguments == ["/Applications/Example.app/Contents/Updater", "--check"])
        #expect(updater.runAtLoad)
        #expect(updater.startInterval == 3600)
        #expect(updater.keepAlive == .no)
        #expect(!updater.hasCalendarSchedule)
        #expect(!updater.disabledInPlist)
        #expect(updater.otherKeys == ["LimitLoadToSessionType"])
    }

    @Test func programWinsOverProgramArguments() throws {
        defer { cleanUp() }
        let daemon = try job(["Label": "d", "Program": "/usr/local/bin/d", "ProgramArguments": ["d", "-v"]])
        #expect(daemon.executable == "/usr/local/bin/d")
        #expect(daemon.arguments == ["d", "-v"])
    }

    @Test func readsKeepAlive() throws {
        defer { cleanUp() }
        #expect(try job(["Label": "a", "KeepAlive": true]).keepAlive == .always)
        #expect(try job(["Label": "a", "KeepAlive": false]).keepAlive == .no)
        #expect(try job(["Label": "a", "KeepAlive": ["SuccessfulExit": false, "NetworkState": true]]).keepAlive
            == .when(["NetworkState", "SuccessfulExit"]))
    }

    @Test func readsSchedulesAndTriggers() throws {
        defer { cleanUp() }
        let calendar = try job(["Label": "a", "StartCalendarInterval": ["Hour": 3, "Minute": 0]])
        #expect(calendar.hasCalendarSchedule)
        let several = try job(["Label": "a", "StartCalendarInterval": [["Weekday": 1], ["Weekday": 4]]])
        #expect(several.hasCalendarSchedule)
        let watcher = try job(["Label": "a", "WatchPaths": ["/etc/hosts"], "QueueDirectories": ["/var/spool/x"]])
        #expect(watcher.watchedPaths == ["/etc/hosts", "/var/spool/x"])
    }

    @Test func readsDisabled() throws {
        defer { cleanUp() }
        #expect(try job(["Label": "a", "Disabled": true]).disabledInPlist)
    }

    @Test func aJobWithoutALabelIsStillRead() throws {
        defer { cleanUp() }
        let nameless = try job(["Program": "/bin/true"])
        #expect(nameless.label == nil)
        #expect(nameless.executable == "/bin/true")
    }

    @Test func wrongTypesAreIgnored() throws {
        defer { cleanUp() }
        let odd = try job(["Label": 7, "RunAtLoad": "yes", "ProgramArguments": ["/bin/x", 3], "StartInterval": "often"])
        #expect(odd.label == nil)
        #expect(!odd.runAtLoad)
        #expect(odd.arguments == ["/bin/x"])
        #expect(odd.startInterval == nil)
    }

    @Test func rejectsWhatIsntAPlistDictionary() throws {
        defer { cleanUp() }
        #expect(throws: LaunchdJob.ReadError.notAPropertyList) {
            try LaunchdJob.parse(Data("not a plist".utf8), path: "/x", domain: .daemon)
        }
        let array = try PropertyListSerialization.data(fromPropertyList: ["a", "b"], format: .xml, options: 0)
        #expect(throws: LaunchdJob.ReadError.notADictionary) {
            try LaunchdJob.parse(array, path: "/x", domain: .daemon)
        }
    }

    /// Found on a real Mac: Google's old updater leaves empty `<dict/>` plists.
    @Test func anEmptyPlistIsAProblem() throws {
        defer { cleanUp() }
        let user = try folder("user")
        try write([:], to: user, as: "com.google.keystone.agent.plist")
        let scan = LaunchdScan.scan([user])
        #expect(scan.jobs == [])
        #expect(scan.problems == [LaunchdProblem(path: user.path + "/com.google.keystone.agent.plist",
                                                 reason: "empty, so launchd ignores it")])
    }

    // MARK: Scanning folders

    @Test func scansEachFolderWithItsDomain() throws {
        defer { cleanUp() }
        let user = try folder("user", .userAgent)
        let global = try folder("global", .globalAgent)
        let daemons = try folder("daemons", .daemon)
        try write(["Label": "u"], to: user, as: "u.plist")
        try write(["Label": "g"], to: global, as: "g.plist")
        try write(["Label": "d"], to: daemons, as: "d.plist", format: .binary)
        let scan = LaunchdScan.scan([user, global, daemons])
        #expect(scan.jobs.map(\.label) == ["u", "g", "d"])
        #expect(scan.jobs.map(\.domain) == [.userAgent, .globalAgent, .daemon])
        #expect(scan.jobs[2].path == daemons.path + "/d.plist")
        #expect(scan.problems == [])
    }

    @Test func sortsJobsByFileName() throws {
        defer { cleanUp() }
        let user = try folder("user")
        for name in ["c", "a", "b"] { try write(["Label": name], to: user, as: "\(name).plist") }
        #expect(LaunchdScan.scan([user]).jobs.map(\.label) == ["a", "b", "c"])
    }

    @Test func aMissingFolderIsSkipped() throws {
        defer { cleanUp() }
        let missing = LaunchdFolder(path: root.appendingPathComponent("nope").path, domain: .userAgent)
        #expect(LaunchdScan.scan([missing]) == LaunchdScan())
    }

    @Test func skipsFilesThatArentPlists() throws {
        defer { cleanUp() }
        let user = try folder("user")
        try Data("x".utf8).write(to: URL(fileURLWithPath: user.path).appendingPathComponent(".DS_Store"))
        try Data("x".utf8).write(to: URL(fileURLWithPath: user.path).appendingPathComponent("notes.txt"))
        try write(["Label": "hidden"], to: user, as: ".hidden.plist")
        #expect(LaunchdScan.scan([user]) == LaunchdScan())
    }

    @Test func aBrokenPlistIsAProblemNotAFailure() throws {
        defer { cleanUp() }
        let user = try folder("user")
        try Data("<plist>broken".utf8).write(to: URL(fileURLWithPath: user.path).appendingPathComponent("bad.plist"))
        try write(["Label": "good"], to: user, as: "good.plist")
        let scan = LaunchdScan.scan([user])
        #expect(scan.jobs.map(\.label) == ["good"])
        #expect(scan.problems == [LaunchdProblem(path: user.path + "/bad.plist", reason: "not a property list")])
    }

    @Test func followsSymbolicLinks() throws {
        defer { cleanUp() }
        let user = try folder("user")
        let real = try folder("cellar")
        try write(["Label": "homebrew.mxcl.thing"], to: real, as: "thing.plist")
        let link = user.path + "/homebrew.mxcl.thing.plist"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real.path + "/thing.plist")
        let scan = LaunchdScan.scan([user])
        #expect(scan.jobs.first?.label == "homebrew.mxcl.thing")
        #expect(scan.jobs.first?.path == link)
        #expect(scan.jobs.first?.linkDestination == real.path + "/thing.plist")
    }

    @Test func aBrokenLinkIsAProblem() throws {
        defer { cleanUp() }
        let user = try folder("user")
        try FileManager.default.createSymbolicLink(atPath: user.path + "/gone.plist", withDestinationPath: "/nowhere/gone.plist")
        let scan = LaunchdScan.scan([user])
        #expect(scan.jobs == [])
        #expect(scan.problems.first?.reason == "a link to a file that no longer exists (/nowhere/gone.plist)")
    }

    @Test func standardFoldersAreTheThreeThirdPartyOnes() {
        let folders = LaunchdFolder.standard(home: "/Users/test")
        #expect(folders == [
            LaunchdFolder(path: "/Users/test/Library/LaunchAgents", domain: .userAgent),
            LaunchdFolder(path: "/Library/LaunchAgents", domain: .globalAgent),
            LaunchdFolder(path: "/Library/LaunchDaemons", domain: .daemon),
        ])
    }

    /// The real folders on this Mac, read-only, when asked for:
    /// `STOWAWAY_REAL_FOLDERS=1 swift test --filter readsTheRealFolders`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STOWAWAY_REAL_FOLDERS"] != nil))
    func readsTheRealFolders() throws {
        defer { cleanUp() }
        let folders = LaunchdFolder.standard()
        let scan = LaunchdScan.scan(folders)
        let plistCount = folders.reduce(0) { count, folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return count + names.filter { $0.hasSuffix(".plist") && !$0.hasPrefix(".") }.count
        }
        #expect(scan.jobs.count + scan.problems.count == plistCount)
        #expect(scan.jobs.allSatisfy { $0.label != nil })
        print("read \(scan.jobs.count) jobs, \(scan.problems.count) problems: \(scan.problems.map(\.reason))")
    }
}

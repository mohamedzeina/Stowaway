import Foundation
import Testing
@testable import StowawayCore

@Suite struct SystemTests {
    // MARK: Reading through the fake

    @Test func scansTheFakesFolders() throws {
        let system = FakeSystem()
        try system.addPlist("/Users/me/Library/LaunchAgents/com.example.a.plist", ["Label": "com.example.a", "Program": "/bin/a"])
        try system.addPlist("/Library/LaunchDaemons/com.example.d.plist", ["Label": "com.example.d", "RunAtLoad": true])
        system.addFile("/Library/LaunchAgents/broken.plist", Data("not a plist".utf8))
        system.addLink("/Users/me/Library/LaunchAgents/gone.plist", to: "/opt/gone.plist")

        let scan = LaunchdScan.scan(LaunchdFolder.standard(home: system.homeDirectory), system: system)
        #expect(scan.jobs.map(\.label) == ["com.example.a", "com.example.d"])
        #expect(scan.jobs.map(\.domain) == [.userAgent, .daemon])
        #expect(scan.problems.map(\.path).sorted() == ["/Library/LaunchAgents/broken.plist", "/Users/me/Library/LaunchAgents/gone.plist"])
        #expect(scan.problems.first { $0.path.hasSuffix("gone.plist") }?.reason == "a link to a file that no longer exists (/opt/gone.plist)")
    }

    @Test func followsLinksInTheFake() throws {
        let system = FakeSystem()
        try system.addPlist("/opt/homebrew/opt/thing/homebrew.mxcl.thing.plist", ["Label": "homebrew.mxcl.thing"])
        system.addLink("/Users/me/Library/LaunchAgents/homebrew.mxcl.thing.plist", to: "/opt/homebrew/opt/thing/homebrew.mxcl.thing.plist")
        let scan = LaunchdScan.scan(LaunchdFolder.standard(home: system.homeDirectory), system: system)
        #expect(scan.jobs.map(\.label) == ["homebrew.mxcl.thing"])
        #expect(scan.jobs.first?.linkDestination == "/opt/homebrew/opt/thing/homebrew.mxcl.thing.plist")
    }

    // MARK: Reading the inventory

    @Test func withoutTheDumpTheDumpIsNeverAskedFor() throws {
        let system = FakeSystem()
        try system.addPlist("/Library/LaunchAgents/com.example.a.plist", ["Label": "com.example.a"])
        system.setDump(.success(try Fixtures.text("dumpbtm-27.2.txt")))
        let inventory = try Inventory.read(from: system, includingDump: false)
        #expect(system.dumpCallCount == 0)
        #expect(inventory.items.map(\.name) == ["com.example.a"])
    }

    @Test func withTheDumpItIsAskedForOnce() throws {
        let system = FakeSystem(home: "/Users/501")
        try system.addPlist("/Users/501/Library/LaunchAgents/org.example.cachewarmer.plist", ["Label": "org.example.cachewarmer"])
        system.setDump(.success(try Fixtures.text("dumpbtm-27.2.txt")))
        let inventory = try Inventory.read(from: system, includingDump: true)
        #expect(system.dumpCallCount == 1)
        #expect(inventory.items.count == 10)
        #expect(inventory.items.first { $0.id == "8.org.example.cachewarmer" }?.source == .both)
        // The dump's /Users/501 is put right to the fake's home folder.
        let me = FakeSystem(home: "/Users/me", userID: 501)
        try me.addPlist("/Users/me/Library/LaunchAgents/org.example.cachewarmer.plist", ["Label": "org.example.cachewarmer"])
        me.setDump(.success(try Fixtures.text("dumpbtm-27.2.txt")))
        let fixed = try Inventory.read(from: me, includingDump: true)
        #expect(fixed.items.first { $0.id == "8.org.example.cachewarmer" }?.plistPath == "/Users/me/Library/LaunchAgents/org.example.cachewarmer.plist")
    }

    @Test func aFailedDumpThrows() {
        let system = FakeSystem()
        let failure = SystemError.failed("/usr/bin/sfltool dumpbtm", status: 1, message: "User canceled.")
        system.setDump(.failure(failure))
        #expect(throws: failure) { try Inventory.read(from: system, includingDump: true) }
    }

    @Test func anEmptyMac() throws {
        let system = FakeSystem()
        system.setDump(.success(""))
        #expect(try Inventory.read(from: system, includingDump: true) == Inventory())
    }

    @Test func looksUpApps() {
        let system = FakeSystem()
        system.addApp("com.example.lanternnotes", at: "/Applications/Lantern Notes.app")
        #expect(system.applicationPath(forBundleIdentifier: "com.example.lanternnotes") == "/Applications/Lantern Notes.app")
        #expect(system.applicationPath(forBundleIdentifier: "com.example.gone") == nil)
    }

    // MARK: The live system, without sfltool

    @Test func runReturnsWhatTheProgramPrinted() throws {
        #expect(try LiveSystem.run("/bin/echo", ["hello", "there"]) == "hello there\n")
    }

    @Test func runReportsAFailureWithItsMessage() {
        #expect(throws: SystemError.failed("/bin/sh -c echo nope >&2; exit 3", status: 3, message: "nope")) {
            try LiveSystem.run("/bin/sh", ["-c", "echo nope >&2; exit 3"])
        }
    }

    @Test func runReportsAMissingProgram() {
        #expect {
            try LiveSystem.run("/nowhere/tool", [])
        } throws: { error in
            if case .couldNotRun("/nowhere/tool", _)? = error as? SystemError { return true }
            return false
        }
    }

    @Test func runCopesWithLotsOfOutput() throws {
        // More than a pipe holds, on both streams at once.
        let output = try LiveSystem.run("/bin/sh", ["-c", "yes x | head -c 300000; yes y | head -c 300000 >&2"])
        #expect(output.count == 300000)
    }

    @Test func findsAnAppEveryMacHas() {
        let live = LiveSystem()
        #expect(live.applicationPath(forBundleIdentifier: "com.apple.finder") == "/System/Library/CoreServices/Finder.app")
        #expect(live.applicationPath(forBundleIdentifier: "com.example.no-such-app-\(UUID().uuidString)") == nil)
    }
}

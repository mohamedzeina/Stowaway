import Foundation
import Testing
@testable import StowawayCore

/// SW-24: whether each item is running now, and when it last ran.
@Suite struct RunStateTests {
    private func domains() throws -> (system: LaunchdDomain, user: LaunchdDomain) {
        (LaunchdDomain.parse(try Fixtures.text("launchctl-print-system-27.2.txt")),
         LaunchdDomain.parse(try Fixtures.text("launchctl-print-gui-27.2.txt")))
    }

    private func fixtureInventory(jobs: [LaunchdJob] = []) throws -> Inventory {
        let (system, user) = try domains()
        return Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan(jobs: jobs))
            .readingRunStates(system: system, user: user)
    }

    private func item(_ id: String, in inventory: Inventory) throws -> BackgroundItem {
        try #require(inventory.items.first { $0.id == id }, "no item \(id)")
    }

    // MARK: Parsing launchctl print

    @Test func readsServicesAndOverrides() throws {
        let user = try domains().user
        #expect(user.services.count == 6)
        #expect(user.services["org.example.cachewarmer"] == .init(pid: 812, lastExitStatus: nil))
        #expect(user.services["com.example.lanternnotes.launcher"] == .init(pid: nil, lastExitStatus: 0))
        #expect(user.services["com.oldmeet.updater"] == .init(pid: nil, lastExitStatus: 78))
        #expect(user.overrides == ["com.example.lanternnotes.launcher": true, "com.oldmeet.updater": false])
        // Nested blocks (security context, unmanaged processes) aren't services.
        #expect(user.services["uid"] == nil)
        #expect(!user.services.keys.contains { $0.contains("loginwindow") })
    }

    @Test func oddInputParsesToNothing() {
        #expect(LaunchdDomain.parse("") == LaunchdDomain())
        #expect(LaunchdDomain.parse("Bad request.\nCould not find domain for gui/999\n") == LaunchdDomain())
        // Lines that don't fit inside a services block are skipped.
        let odd = LaunchdDomain.parse("x = {\n\tservices = {\n\t\tnot a number - label\n\t\t  12  -  ok.label\n\t}\n}\n")
        #expect(odd.services == ["ok.label": .init(pid: 12, lastExitStatus: nil)])
    }

    @Test func labelsWithSpacesAndWindowsLineEndings() {
        let domain = LaunchdDomain.parse("x = {\r\n\tservices = {\r\n\t\t  5  -  com.example.with space\r\n\t}\r\n}\r\n")
        #expect(domain.services["com.example.with space"]?.pid == 5)
    }

    // MARK: Matching items

    @Test func agentsAndDaemonsByLabel() throws {
        let inventory = try fixtureInventory()
        #expect(try item("8.org.example.cachewarmer", in: inventory).runState == .running(pid: 812))
        #expect(try item("8.com.example.lanternnotes.sync", in: inventory).runState == .running(pid: 733))
        #expect(try item("8.com.oldmeet.updater", in: inventory).runState == .notRunning(lastExitStatus: 78))
        // Daemons are looked up in the system domain.
        #expect(try item("16.com.harborlabs.tunnel.daemon", in: inventory).runState == .running(pid: 587))
        #expect(try item("16.org.example.backupd", in: inventory).runState == .notRunning(lastExitStatus: nil))
        #expect(try item("16.com.harborlabs.tunnel.helper", in: inventory).runState == .notLoaded)
    }

    @Test func loginItemsByBundleIdentifier() throws {
        let inventory = try fixtureInventory()
        #expect(try item("4.com.example.lanternnotes.launcher", in: inventory).runState == .notRunning(lastExitStatus: 0))
    }

    @Test func pluginsHaveNoRunState() throws {
        let inventory = try fixtureInventory()
        #expect(try item("64.com.example.lanternnotes.importer", in: inventory).runState == nil)
        #expect(try item("2048.com.example.lanternnotes.preview", in: inventory).runState == nil)
        #expect(try item("4096.com.apple.weather", in: inventory).runState == nil)
    }

    @Test func appsThatOpenAtLogin() throws {
        let (system, user) = try domains()
        func app(_ bundleID: String) -> BTMRecord {
            BTMRecord(name: bundleID, type: BTMItemType(name: "app", rawValue: 0x2), disposition: BTMDisposition(names: [], rawValue: 0xb),
                      identifier: "2.\(bundleID)", bundleIdentifier: bundleID)
        }
        let dump = BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [app("com.example.lanternnotes"), app("com.example.lantern")])])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan()).readingRunStates(system: system, user: user)
        #expect(try item("2.com.example.lanternnotes", in: inventory).runState == .running(pid: 1444))
        // "com.example.lantern" is a prefix of the running app's ID, but not the same app.
        #expect(try item("2.com.example.lantern", in: inventory).runState == .notRunning(lastExitStatus: nil))
    }

    @Test func aDomainThatCouldntBeReadLeavesItUnknown() throws {
        let user = try domains().user
        let inventory = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan())
            .readingRunStates(system: nil, user: user)
        #expect(try item("16.com.harborlabs.tunnel.daemon", in: inventory).runState == nil)
        #expect(try item("8.org.example.cachewarmer", in: inventory).runState == .running(pid: 812))
    }

    @Test func jobsWithoutTheDumpToo() throws {
        let job = LaunchdJob(path: "/Library/LaunchDaemons/com.harborlabs.tunnel.daemon.plist", domain: .daemon, label: "com.harborlabs.tunnel.daemon")
        let (system, user) = try domains()
        let inventory = Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [job])).readingRunStates(system: system, user: user)
        #expect(inventory.items[0].runState == .running(pid: 587))
    }

    @Test func readUsesTheSystemsDomains() throws {
        let system = FakeSystem(userID: 501)
        try system.addPlist("/Users/me/Library/LaunchAgents/org.example.cachewarmer.plist", ["Label": "org.example.cachewarmer"])
        system.setLaunchdDomain("gui/501", try Fixtures.text("launchctl-print-gui-27.2.txt"))
        #expect(Inventory.read(from: system, includingDump: false).items[0].runState == .running(pid: 812))
    }

    // MARK: Last used, and the report

    @Test func lastUsedComesFromTheDump() throws {
        let inventory = try fixtureInventory()
        let warmer = try item("8.org.example.cachewarmer", in: inventory)
        #expect(warmer.lastUsed == ISO8601DateFormatter().date(from: "2026-12-08T21:29:50+03:00"))
        #expect(try item("16.com.harborlabs.tunnel.helper", in: inventory).lastUsed == nil)
    }

    @Test func theReportShowsBoth() throws {
        let report = ListReport(try fixtureInventory())
        let items = report.groups.flatMap(\.items)
        let warmer = try #require(items.first { $0.id == "8.org.example.cachewarmer" })
        #expect(warmer.running == "running")
        #expect(warmer.pid == 812)
        #expect(items.first { $0.id == "16.com.harborlabs.tunnel.helper" }?.running == "not loaded")
        #expect(items.first { $0.id == "64.com.example.lanternnotes.importer" }?.running == nil)

        let text = report.text()
        let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("  cachewarmer ") })
        #expect(line.contains("  running  "))
        // The day is in the Mac's time zone: 21:29 at +03:00 is the 8th or the 9th.
        #expect(text.contains("Last ran 2026-12-08.") || text.contains("Last ran 2026-12-09."))
        let json = try report.json()
        #expect(json.contains("\"lastUsed\" : \"2026-12-08T18:29:50Z\""))
        #expect(try ListReport.decode(Data(json.utf8)) == report)
    }

    // MARK: The live system

    @Test func liveSystemReadsTheSystemDomain() throws {
        let text = try #require(LiveSystem().launchdDomain("system"))
        // Every Mac runs launchd's own services.
        #expect(!LaunchdDomain.parse(text).services.isEmpty)
        #expect(LiveSystem().launchdDomain("gui/999999") == nil)
    }
}

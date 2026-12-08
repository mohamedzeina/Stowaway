import Foundation
import Testing
@testable import StowawayCore

/// SW-22: items left behind by something that's gone.
@Suite struct OrphanTests {
    private func fixture(jobs: [LaunchdJob] = []) throws -> Inventory {
        Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan(jobs: jobs))
    }

    private func item(_ id: String, in inventory: Inventory) throws -> BackgroundItem {
        try #require(inventory.items.first { $0.id == id }, "no item \(id)")
    }

    /// Every path exists except these.
    private func allBut(_ gone: Set<String>) -> (String) -> Bool { { !gone.contains($0) } }

    @Test func nothingMissingMeansNoOrphans() throws {
        let inventory = try fixture().findingOrphans(exists: { _ in true })
        #expect(!inventory.items.contains { $0.isOrphan })
    }

    @Test func beforeLookingNothingIsAnOrphan() throws {
        let inventory = try fixture()
        #expect(!inventory.items.contains { $0.isOrphan })
    }

    @Test func aDeletedAppIsReportedOnceForEverythingInside() throws {
        let inventory = try fixture().findingOrphans(exists: allBut([
            "/Applications/Lantern Notes.app",
            "/Applications/Lantern Notes.app/Contents/Library/LaunchAgents/com.example.lanternnotes.sync.plist",
            "/Applications/Lantern Notes.app/Contents/MacOS/LanternSync",
        ]))
        let sync = try item("8.com.example.lanternnotes.sync", in: inventory)
        #expect(sync.missingFiles == [MissingFile(.app, "/Applications/Lantern Notes.app")])
        let lanternItems = inventory.groups.first { $0.owner?.identifier == "2.com.example.lanternnotes" }?.items ?? []
        #expect(lanternItems.count == 4)
        #expect(lanternItems.allSatisfy { $0.isOrphan })
        let tunnel = try item("16.com.harborlabs.tunnel.daemon", in: inventory)
        #expect(!tunnel.isOrphan)
    }

    @Test func aMissingProgram() throws {
        let inventory = try fixture().findingOrphans(exists: allBut(["/usr/local/bin/backupd"]))
        #expect(try item("16.org.example.backupd", in: inventory).missingFiles == [MissingFile(.program, "/usr/local/bin/backupd")])
    }

    @Test func aRecordWhosePlistIsGone() throws {
        let helperPlist = "/Library/LaunchDaemons/com.harborlabs.tunnel.helper.plist"
        let inventory = try fixture().findingOrphans(exists: allBut([helperPlist]))
        #expect(try item("16.com.harborlabs.tunnel.helper", in: inventory).missingFiles == [MissingFile(.plist, helperPlist)])
    }

    @Test func aBundleGoneFromAnAppThatsStillThere() throws {
        let launcher = "/Applications/Lantern Notes.app/Contents/Library/LoginItems/LanternLauncher.app"
        let inventory = try fixture().findingOrphans(exists: allBut([launcher]))
        #expect(try item("4.com.example.lanternnotes.launcher", in: inventory).missingFiles == [MissingFile(.bundle, launcher)])
    }

    @Test func anAppThatOpensAtLoginFromTheTrash() throws {
        // Seen on a real Mac: Steam's login item pointed into an emptied Trash.
        let steam = BTMRecord(name: "Steam", type: BTMItemType(name: "app", rawValue: 0x2),
                              disposition: BTMDisposition(names: [], rawValue: 0xb), identifier: "2.com.valvesoftware.steam",
                              url: "/Users/me/.Trash/Steam.app")
        let inventory = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [steam])]), scan: LaunchdScan())
            .findingOrphans(exists: allBut(["/Users/me/.Trash/Steam.app"]))
        // The app and the bundle are the same path: listed once.
        #expect(inventory.items[0].missingFiles == [MissingFile(.app, "/Users/me/.Trash/Steam.app")])
    }

    @Test func pathsThatCantBeCheckedArent() throws {
        // A bare command name and a path relative to an unknown app.
        let job = LaunchdJob(path: "/Library/LaunchAgents/a.plist", domain: .globalAgent, label: "a", executable: "sh")
        let relative = BTMRecord(type: BTMItemType(name: "agent", rawValue: 0x8), identifier: "8.x", executablePath: "Contents/MacOS/X")
        var checked: [String] = []
        let inventory = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [relative])]),
                                        scan: LaunchdScan(jobs: [job]))
            .findingOrphans(exists: { checked.append($0); return false })
        #expect(checked == ["/Library/LaunchAgents/a.plist"])
        #expect(inventory.items.first { $0.id == "8.x" }?.isOrphan == false)
    }

    @Test func anUnreadablePlistIsAProblemNotAnOrphan() {
        let record = BTMRecord(type: BTMItemType(name: "legacy agent", rawValue: 0x10008), identifier: "8.com.google.keystone.agent",
                               url: "/Users/me/Library/LaunchAgents/com.google.keystone.agent.plist")
        let problem = LaunchdProblem(path: "/Users/me/Library/LaunchAgents/com.google.keystone.agent.plist", reason: "empty, so launchd ignores it")
        let inventory = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [record])]),
                                        scan: LaunchdScan(problems: [problem]))
            .findingOrphans(exists: { _ in false })
        #expect(inventory.items[0].missingFiles == [])
        #expect(inventory.items[0].plistProblem == "empty, so launchd ignores it")
    }

    @Test func readFindsOrphansThroughTheSystem() throws {
        let system = FakeSystem()
        try system.addPlist("/Library/LaunchDaemons/com.example.d.plist", ["Label": "com.example.d", "Program": "/Library/PrivilegedHelperTools/com.example.d"])
        let inventory = Inventory.read(from: system, includingDump: false)
        #expect(inventory.items[0].missingFiles == [MissingFile(.program, "/Library/PrivilegedHelperTools/com.example.d")])

        system.addFile("/Library/PrivilegedHelperTools/com.example.d", Data())
        #expect(!Inventory.read(from: system, includingDump: false).items[0].isOrphan)
    }

    @Test func theReportSaysWhatsGone() throws {
        let inventory = try fixture().findingOrphans(exists: allBut(["/usr/local/bin/backupd"]))
        let report = ListReport(inventory)
        let backupd = try #require(report.groups.flatMap(\.items).first { $0.id == "16.org.example.backupd" })
        #expect(backupd.missing == [ListReport.Missing(kind: "program", path: "/usr/local/bin/backupd")])
        let line = try #require(report.text().split(separator: "\n").first { $0.contains("backupd") && $0.contains("legacy daemon") })
        #expect(line.hasSuffix("← left behind: program gone (/usr/local/bin/backupd)"))
        #expect(try report.json().contains("\"missing\" : ["))
    }
}

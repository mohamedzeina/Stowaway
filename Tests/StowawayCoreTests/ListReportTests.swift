import Foundation
import Testing
@testable import StowawayCore

@Suite struct ListReportTests {
    private func fixtureReport() throws -> ListReport {
        let job = LaunchdJob(path: "/Library/LaunchAgents/com.example.unlisted.plist", domain: .globalAgent,
                             label: "com.example.unlisted", disabledInPlist: true)
        let inventory = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")),
                                        scan: LaunchdScan(jobs: [job], problems: [LaunchdProblem(path: "/Library/LaunchAgents/x.plist", reason: "empty, so launchd ignores it")]))
        return ListReport(inventory)
    }

    private func item(_ id: String, in report: ListReport) throws -> ListReport.Item {
        try #require(report.groups.flatMap(\.items).first { $0.id == id })
    }

    /// A text line's columns, which are separated by two or more spaces.
    private func columns(_ line: Substring) -> [String] {
        line.split(separator: "  ", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func named(_ name: String, in report: ListReport) throws -> ListReport.Item {
        try #require(report.groups.flatMap(\.items).first { $0.name == name })
    }

    @Test func statesFollowTheDisposition() throws {
        let report = try fixtureReport()
        #expect(try item("16.com.harborlabs.tunnel.daemon", in: report).state == "on")       // 0xb
        #expect(try item("16.com.harborlabs.tunnel.helper", in: report).state == "off")      // 0x9, disallowed
        #expect(try named("com.example.unlisted", in: report).state == "disabled")
    }

    @Test func stateIsUnknownWithOnlyThePlist() throws {
        let job = LaunchdJob(path: "/Library/LaunchAgents/a.plist", domain: .globalAgent, label: "a")
        let report = ListReport(Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [job])))
        #expect(report.groups[0].items[0].state == "unknown")
        #expect(report.groups[0].items[0].source == "launchd")
    }

    @Test func textGroupsByOwner() throws {
        let text = try fixtureReport().text()
        #expect(text.hasPrefix("11 background items.\n"))
        #expect(text.contains("\nHarbor Labs Inc. (developer)\n"))
        #expect(text.contains("\nLantern Notes (app)\n"))
        #expect(text.contains("\nNo known owner\n"))
        #expect(text.contains("\nbackupd (unidentified developer)\n"))
        let tunnel = try #require(text.split(separator: "\n").first { $0.contains("Harbor Tunnel") })
        #expect(tunnel.contains("legacy daemon"))
        #expect(tunnel.hasSuffix("/Library/LaunchDaemons/com.harborlabs.tunnel.daemon.plist"))
        #expect(text.contains("/Library/LaunchAgents/x.plist: empty, so launchd ignores it"))
        let importer = try #require(text.split(separator: "\n").first { $0.contains("LanternImporter") })
        #expect(importer.hasSuffix("/Applications/Lantern Notes.app/Contents/Library/Spotlight/LanternImporter.mdimporter"))
        #expect(!text.split(separator: "\n").contains { $0.hasSuffix(" ") })
    }

    @Test func textSaysWhatsMissingWithoutTheDump() {
        let text = ListReport(Inventory()).text()
        #expect(text.hasPrefix("0 background items in the launchd folders."))
        #expect(text.contains("stowaway list --all"))
    }

    @Test func appsThatOpenAtLoginSaySo() throws {
        let app = BTMRecord(name: "Opens", type: BTMItemType(name: "app", rawValue: 0x2),
                            disposition: BTMDisposition(names: [], rawValue: 0xb), identifier: "2.com.example.opens")
        let inventory = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [app])]), scan: LaunchdScan())
        let line = try #require(ListReport(inventory).text().split(separator: "\n").first { $0.hasPrefix("  Opens") })
        #expect(columns(line) == ["Opens", "opens at login", "user", "on", "-"])
    }

    @Test func jsonRoundTrips() throws {
        let report = try fixtureReport()
        let json = try report.json()
        #expect(json.contains("\"includesDump\" : true"))
        #expect(json.contains("/Library/LaunchDaemons/"))   // slashes not escaped
        let decoded = try JSONDecoder().decode(ListReport.self, from: Data(json.utf8))
        #expect(decoded == report)
        #expect(decoded.itemCount == 11)
    }

    @Test func showsWhoEachItemRunsFor() throws {
        let report = try fixtureReport()
        #expect(try item("16.com.harborlabs.tunnel.daemon", in: report).scope == "system")
        #expect(try item("8.org.example.cachewarmer", in: report).scope == "user")
        #expect(try named("com.example.unlisted", in: report).scope == "all users")
        let tunnel = try #require(report.text().split(separator: "\n").first { $0.contains("Harbor Tunnel") })
        #expect(columns(tunnel) == ["Harbor Tunnel", "legacy daemon", "system", "on", "-", "/Library/LaunchDaemons/com.harborlabs.tunnel.daemon.plist"])
    }

    @Test func mentionsOtherUsersItems() {
        #expect(!ListReport(Inventory(includesDump: true)).text().contains("other user"))
        #expect(ListReport(Inventory(otherUsersItemCount: 1, includesDump: true)).text().contains("1 item of another user on this Mac isn't shown."))
        #expect(ListReport(Inventory(otherUsersItemCount: 3, includesDump: true)).text().contains("3 items of other users on this Mac aren't shown."))
    }

    @Test func saysWhyTheFullListIsMissing() throws {
        let inventory = Inventory(dumpProblem: .cancelled)
        let text = ListReport(inventory).text()
        #expect(text.hasPrefix("The full list couldn't be read: the password dialog was cancelled.\n0 background items in the launchd folders only"))
        #expect(!text.contains("--all"))
        let json = try ListReport(inventory).json()
        #expect(json.contains("\"dumpProblem\" : \"the password dialog was cancelled\""))
        #expect(json.contains("\"includesDump\" : false"))
    }

    @Test func mentionsUnreadableDumpLines() {
        var inventory = Inventory(includesDump: true)
        inventory.dumpWarnings = ["line 1: not a field: x", "line 2: not a field: y"]
        #expect(ListReport(inventory).text().contains("2 lines of the BTM dump couldn't be read"))
    }
}

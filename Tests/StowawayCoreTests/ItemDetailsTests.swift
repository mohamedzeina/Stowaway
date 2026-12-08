import Foundation
import Testing
@testable import StowawayCore

/// SW-31: what the detail pane shows.
@Suite struct ItemDetailsTests {
    private let utc = TimeZone(identifier: "UTC")!

    private func fixture() throws -> Inventory {
        let job = LaunchdJob(path: "/Users/me/Library/LaunchAgents/org.example.cachewarmer.plist", domain: .userAgent,
                             label: "org.example.cachewarmer", executable: "/opt/homebrew/opt/cachewarmer/bin/cachewarmer",
                             arguments: ["/opt/homebrew/opt/cachewarmer/bin/cachewarmer", "--quiet"], runAtLoad: true,
                             keepAlive: .when(["SuccessfulExit"]), startInterval: 3600, otherKeys: ["StandardOutPath"])
        let (system, user) = (LaunchdDomain.parse(try Fixtures.text("launchctl-print-system-27.2.txt")),
                              LaunchdDomain.parse(try Fixtures.text("launchctl-print-gui-27.2.txt")))
        return Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan(jobs: [job]))
            .findingOrphans(exists: { $0 != "/Applications/Lantern Notes.app/Contents/MacOS/LanternSync" })
            .readingSignatures { _ in Signature(kind: .developerID, teamIdentifier: "LANTERN123", developerName: "Jane Example",
                                                certificateName: "Developer ID Application: Jane Example (LANTERN123)") }
            .readingRunStates(system: system, user: user)
    }

    private func details(_ id: String, in inventory: Inventory) throws -> [String: [String: DetailSection.Row]] {
        let group = try #require(inventory.groups.first { $0.items.contains { $0.id == id } })
        let item = try #require(group.items.first { $0.id == id })
        return Dictionary(uniqueKeysWithValues: item.details(owner: group.owner, timeZone: utc).map { section in
            (section.title, Dictionary(section.rows.map { ($0.label, $0) }, uniquingKeysWith: { a, _ in a }))
        })
    }

    @Test func aLegacyAgentFromBothSources() throws {
        let d = try details("8.org.example.cachewarmer", in: try fixture())
        #expect(Set(d.keys) == ["About", "Files", "Signature", "Launch settings", "BTM record"])
        #expect(d["About"]?["Kind"]?.value == "Agent (legacy plist)")
        #expect(d["About"]?["Runs for"]?.value == "You")
        #expect(d["About"]?["Switch"]?.value == "On")
        #expect(d["About"]?["Now"]?.value == "Running (process 812)")
        #expect(d["About"]?["Last ran"]?.value == "2026-12-08 18:29")
        #expect(d["About"]?["Belongs to"]?.value == "cachewarmer")   // its unidentified developer's entry
        #expect(d["About"]?["Found in"]?.value == "The system's list and a launchd folder")

        #expect(d["Files"]?["Plist"] == .init("Plist", "/Users/me/Library/LaunchAgents/org.example.cachewarmer.plist", isPath: true))
        #expect(d["Files"]?["Program"]?.isPath == true)

        #expect(d["Signature"]?["Signed"]?.value == "Developer ID")
        #expect(d["Signature"]?["Team ID"]?.value == "LANTERN123")

        #expect(d["Launch settings"]?["Arguments"]?.value == "/opt/homebrew/opt/cachewarmer/bin/cachewarmer --quiet")
        #expect(d["Launch settings"]?["Label"]?.isCode == true)
        #expect(d["Files"]?["Plist"]?.isCode == true)          // paths are code too
        #expect(d["About"]?["Runs for"]?.isCode == false)
        #expect(d["Launch settings"]?["KeepAlive"]?.value == "When: SuccessfulExit")
        #expect(d["Launch settings"]?["StartInterval"]?.value == "3600 seconds (every hour)")
        #expect(d["Launch settings"]?["Other keys"]?.value == "StandardOutPath")

        #expect(d["BTM record"]?["Type"]?.value == "legacy agent (0x10008)")
        #expect(d["BTM record"]?["Disposition"]?.value == "[enabled, allowed, notified] (0xb)")
        #expect(d["BTM record"]?["User IDs"]?.value == "501")
    }

    @Test func aModernAgentWithItsProgramGone() throws {
        let d = try details("8.com.example.lanternnotes.sync", in: try fixture())
        #expect(d["Launch settings"] == nil)   // its plist is inside the app and wasn't read
        #expect(d["About"]?["Kind"]?.value == "Agent")
        #expect(d["About"]?["Belongs to"]?.value == "Lantern Notes")
        let program = try #require(d["Files"]?["Program"])
        #expect(program.value == "/Applications/Lantern Notes.app/Contents/MacOS/LanternSync")
        #expect(program.isMissing)
        #expect(d["Files"]?["App"]?.value == "/Applications/Lantern Notes.app")
        #expect(d["About"]?["Left behind"] != nil)
    }

    @Test func aJobWithoutTheDump() throws {
        let job = LaunchdJob(path: "/Library/LaunchDaemons/d.plist", domain: .daemon, label: "d", executable: "/usr/local/bin/d")
        let item = Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [job])).items[0]
        let sections = item.details(owner: nil, timeZone: utc)
        #expect(sections.map(\.title) == ["About", "Files", "Launch settings"])
        let about = sections[0].rows.map(\.label)
        #expect(!about.contains("Switch") && !about.contains("Now") && !about.contains("Belongs to"))
        #expect(sections[0].rows.contains(.init("Runs as root", ItemBadge.runsAsRoot.explanation)))
    }

    @Test func aKnownItemWithItsSources() throws {
        let entry = KnownItems.Item(id: "x", name: "Example Updater", labels: ["d"], teamIdentifiers: ["GOOD"], does: "Updates.",
                                    ifRemoved: "Stops updating.", sources: [.init(title: "Docs", url: "https://example.com", kind: "vendor")])
        let job = LaunchdJob(path: "/Library/LaunchAgents/d.plist", domain: .globalAgent, label: "d", executable: "/bin/d")
        let item = Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [job]))
            .readingSignatures { _ in Signature(kind: .developerID, teamIdentifier: "BAD") }
            .identifyingKnownItems(KnownItems(checked: "", items: [entry])).items[0]
        let section = try #require(item.details(owner: nil).first { $0.title == "Example Updater" })
        #expect(section.rows.map(\.label) == ["What it does", "If removed", "Signer", "Source (vendor)"])
        #expect(section.rows[2].value == "Not the usual maker's Team ID (GOOD)")
        #expect(section.rows[3].value == "Docs: https://example.com")
    }

    @Test func unknownRecordFieldsAreShown() {
        let record = BTMRecord(type: BTMItemType(name: "agent", rawValue: 0x8), identifier: "8.x", otherFields: ["Brand New Field": "42"])
        let item = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [record])]), scan: LaunchdScan()).items[0]
        let btm = item.details(owner: nil).first { $0.title == "BTM record" }
        #expect(btm?.rows.contains(.init("Brand New Field", "42")) == true)
    }
}

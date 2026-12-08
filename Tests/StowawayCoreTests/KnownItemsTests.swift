import Foundation
import Testing
@testable import StowawayCore

/// SW-25: the curated list of known items.
@Suite struct KnownItemsTests {
    private let list = KnownItems(checked: "2026-12-09", items: [
        .init(id: "zoom-updater", name: "Zoom updater", labels: ["us.zoom.updater", "us.zoom.updater.login.check"],
              teamIdentifiers: ["BJ4HAAB9B3"], does: "Checks for Zoom updates.", ifRemoved: "Zoom stops updating itself.",
              sources: [.init(title: "Zoom", url: "https://example.com/zoom", kind: "forum")]),
        .init(id: "homebrew-service", name: "Homebrew service", labels: ["homebrew.mxcl.*"], teamIdentifiers: nil,
              does: "A Homebrew program.", ifRemoved: "Use brew services stop.", sources: []),
    ])

    private func inventory(label: String, signature: Signature?) -> Inventory {
        let job = LaunchdJob(path: "/Library/LaunchAgents/\(label).plist", domain: .globalAgent, label: label, executable: "/bin/x")
        return Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [job]))
            .readingSignatures { _ in signature }
            .identifyingKnownItems(list)
    }

    // MARK: The list that ships

    @Test func theBundledListLoadsAndEveryEntryIsComplete() throws {
        let bundled = KnownItems.bundled
        #expect(bundled.items.count >= 10)
        #expect(bundled.checked == "2026-12-09")
        #expect(Set(bundled.items.map(\.id)).count == bundled.items.count)
        for item in bundled.items {
            #expect(!item.name.isEmpty && !item.does.isEmpty && !item.ifRemoved.isEmpty, "\(item.id)")
            #expect(!item.labels.isEmpty, "\(item.id) has no labels")
            #expect(!item.sources.isEmpty, "\(item.id) has no sources")
            for source in item.sources {
                #expect(source.url.hasPrefix("https://"), "\(item.id): \(source.url)")
                #expect(["vendor", "forum", "research"].contains(source.kind), "\(item.id): \(source.kind)")
            }
            // Facts, not promises: the makers don't say what's safe to remove (decided 2026-12-09).
            #expect(item.ifRemoved.range(of: "safe", options: .caseInsensitive) == nil, "\(item.id): \(item.ifRemoved)")
            // A "*" only at the end, where it means "starts with".
            #expect(!item.labels.contains { $0.dropLast().contains("*") }, "\(item.id)")
        }
    }

    @Test func theBundledListKnowsTheItemsOnARealMac() {
        let bundled = KnownItems.bundled
        #expect(bundled.item(forLabel: "com.google.GoogleUpdater.wake")?.id == "google-updater")
        #expect(bundled.item(forLabel: "com.google.keystone.agent")?.id == "google-updater")
        #expect(bundled.item(forLabel: "us.zoom.ZoomDaemon")?.id == "zoom-daemon")
        #expect(bundled.item(forLabel: "com.docker.vmnetd")?.id == "docker-vmnetd")
        #expect(bundled.item(forLabel: "homebrew.mxcl.redis")?.id == "homebrew-service")
        #expect(bundled.item(forLabel: "com.example.nothing") == nil)
    }

    // MARK: Matching

    @Test func exactAndPrefixLabels() {
        #expect(list.item(forLabel: "us.zoom.updater")?.id == "zoom-updater")
        #expect(list.item(forLabel: "us.zoom.updater.login.check")?.id == "zoom-updater")
        #expect(list.item(forLabel: "us.zoom.updater.other") == nil)
        #expect(list.item(forLabel: "homebrew.mxcl.postgresql@16")?.id == "homebrew-service")
        #expect(list.item(forLabel: "homebrew.mxcl") == nil)
    }

    @Test func theSignerIsCompared() {
        let zoom = Signature(kind: .developerID, teamIdentifier: "BJ4HAAB9B3")
        #expect(inventory(label: "us.zoom.updater", signature: zoom).items[0].known?.signerMatches == true)
        // Someone else's program wearing Zoom's label.
        let other = Signature(kind: .developerID, teamIdentifier: "XXXXXXXXXX")
        #expect(inventory(label: "us.zoom.updater", signature: other).items[0].known?.signerMatches == false)
        #expect(inventory(label: "us.zoom.updater", signature: Signature(kind: .adHoc)).items[0].known?.signerMatches == false)
        // Can't tell.
        #expect(inventory(label: "us.zoom.updater", signature: Signature(kind: .unreadable)).items[0].known?.signerMatches == nil)
        #expect(inventory(label: "us.zoom.updater", signature: nil).items[0].known?.signerMatches == nil)
        // No Team ID on the list.
        #expect(inventory(label: "homebrew.mxcl.redis", signature: Signature(kind: .adHoc)).items[0].known?.signerMatches == nil)
    }

    @Test func itemsFromTheDumpByTheirLabel() throws {
        let entry = KnownItems.Item(id: "lantern-sync", name: "Lantern Sync", labels: ["com.example.lanternnotes.sync"], teamIdentifiers: nil,
                                    does: "Syncs notes.", ifRemoved: "Notes stop syncing.", sources: [])
        let inventory = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan())
            .identifyingKnownItems(KnownItems(checked: "", items: [entry]))
        #expect(inventory.items.filter { $0.known != nil }.map(\.id) == ["8.com.example.lanternnotes.sync"])
    }

    @Test func aBrokenListIsAnErrorButTheBundledOneNeverFails() {
        #expect(throws: (any Error).self) { try KnownItems.decode(Data("{\"items\": 3}".utf8)) }
        #expect(throws: (any Error).self) { try KnownItems.decode(Data()) }
    }

    @Test func readUsesTheGivenList() throws {
        let system = FakeSystem()
        try system.addPlist("/Library/LaunchAgents/us.zoom.updater.plist", ["Label": "us.zoom.updater"])
        #expect(Inventory.read(from: system, includingDump: false, knownItems: list).items[0].known?.item.id == "zoom-updater")
        #expect(Inventory.read(from: system, includingDump: false, knownItems: KnownItems(checked: "", items: [])).items[0].known == nil)
    }

    // MARK: In the report

    @Test func theReportExplainsAndWarns() throws {
        let good = ListReport(inventory(label: "us.zoom.updater", signature: Signature(kind: .developerID, teamIdentifier: "BJ4HAAB9B3")))
        let known = try #require(good.groups[0].items[0].known)
        #expect(known.id == "zoom-updater")
        #expect(known.sources.first?.url == "https://example.com/zoom")
        #expect(good.text().contains("\n      Zoom updater: Checks for Zoom updates. If removed: Zoom stops updating itself.\n"))
        #expect(!good.text().contains("someone other than"))

        let bad = ListReport(inventory(label: "us.zoom.updater", signature: Signature(kind: .developerID, teamIdentifier: "XXXXXXXXXX")))
        #expect(bad.text().contains("! Signed by someone other than the usual maker of Zoom updater; look closer before trusting it."))
        #expect(try bad.json().contains("\"signerMatches\" : false"))
        #expect(try ListReport.decode(Data(bad.json().utf8)) == bad)
    }
}

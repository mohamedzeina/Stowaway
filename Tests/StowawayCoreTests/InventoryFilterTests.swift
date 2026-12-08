import Foundation
import Testing
@testable import StowawayCore

/// SW-32: search and filters.
@Suite struct InventoryFilterTests {
    private func fixture() throws -> Inventory {
        let extra = [
            LaunchdJob(path: "/Library/LaunchAgents/com.example.unlisted.plist", domain: .globalAgent, label: "com.example.unlisted",
                       executable: "/usr/local/bin/unlisted"),
            LaunchdJob(path: "/Users/me/Library/LaunchAgents/com.example.café.plist", domain: .userAgent, label: "com.example.café",
                       executable: "/usr/local/bin/cafe", disabledInPlist: true),
        ]
        return Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")),
                               scan: LaunchdScan(jobs: extra, problems: [LaunchdProblem(path: "/Users/me/Library/LaunchAgents/com.google.keystone.agent.plist",
                                                                                         reason: "empty, so launchd ignores it")]))
            .findingOrphans(exists: { $0 != "/usr/local/bin/backupd" })
            .readingSignatures { path in
                path == "/usr/local/bin/unlisted" ? Signature(kind: .unsigned)
                    : path.hasPrefix("/opt/homebrew") ? Signature(kind: .adHoc)
                    : Signature(kind: .developerID, teamIdentifier: "LANTERN123", developerName: "Jane Example")
            }
    }

    private func ids(_ inventory: Inventory) -> Set<String> { Set(inventory.items.map(\.id)) }

    @Test func noFilterChangesNothing() throws {
        let inventory = try fixture()
        #expect(!InventoryFilter().isActive)
        #expect(InventoryFilter(text: "   ").isActive == false)
        #expect(inventory.filtered(by: InventoryFilter()) == inventory)
    }

    @Test func searchesNamesLabelsAndPaths() throws {
        let inventory = try fixture()
        #expect(ids(inventory.filtered(by: .init(text: "harbor-helper"))) == ["16.com.harborlabs.tunnel.helper"])
        #expect(ids(inventory.filtered(by: .init(text: "CACHEWARMER"))) == ["8.org.example.cachewarmer"])
        #expect(ids(inventory.filtered(by: .init(text: "PrivilegedHelperTools"))) == ["16.com.harborlabs.tunnel.helper"])
        // Every word has to match, anywhere.
        #expect(ids(inventory.filtered(by: .init(text: "lantern sync"))) == ["8.com.example.lanternnotes.sync"])
        #expect(inventory.filtered(by: .init(text: "nothing-like-this")).groups.isEmpty)
    }

    @Test func ignoresAccentsAndFindsSigners() throws {
        let inventory = try fixture()
        #expect(ids(inventory.filtered(by: .init(text: "cafe"))) == ["plist:/Users/me/Library/LaunchAgents/com.example.café.plist"])
        #expect(ids(inventory.filtered(by: .init(text: "jane example"))).count >= 5)
        #expect(ids(inventory.filtered(by: .init(text: "spotlight"))) == ["64.com.example.lanternnotes.importer"])
    }

    @Test func anOwnersNameKeepsItsWholeGroup() throws {
        let filtered = try fixture().filtered(by: .init(text: "lantern notes"))
        #expect(filtered.groups.map(\.title) == ["Lantern Notes"])
        #expect(filtered.groups[0].items.count == 4)
    }

    @Test func toggles() throws {
        let inventory = try fixture()
        #expect(ids(inventory.filtered(by: .init(leftBehindOnly: true))) == ["16.org.example.backupd"])
        #expect(ids(inventory.filtered(by: .init(unsignedOnly: true))) == ["8.org.example.cachewarmer", "plist:/Library/LaunchAgents/com.example.unlisted.plist"])
        // Off in System Settings (harbor-helper, OldMeet's updater) and off in its plist (café).
        let on = ids(inventory.filtered(by: .init(switchedOnOnly: true)))
        #expect(!on.contains("16.com.harborlabs.tunnel.helper"))
        #expect(!on.contains("8.com.oldmeet.updater"))
        #expect(!on.contains("plist:/Users/me/Library/LaunchAgents/com.example.café.plist"))
        #expect(on.contains("plist:/Library/LaunchAgents/com.example.unlisted.plist"))   // unknown isn't off
        #expect(ids(inventory.filtered(by: .init(systemWideOnly: true))) == [
            "16.com.harborlabs.tunnel.daemon", "16.com.harborlabs.tunnel.helper", "16.org.example.backupd",
            "plist:/Library/LaunchAgents/com.example.unlisted.plist",
        ])
    }

    @Test func togglesAndSearchTogether() throws {
        let inventory = try fixture()
        #expect(ids(inventory.filtered(by: .init(text: "harbor", systemWideOnly: true))) == ["16.com.harborlabs.tunnel.daemon", "16.com.harborlabs.tunnel.helper"])
        #expect(ids(inventory.filtered(by: .init(text: "harbor", switchedOnOnly: true, systemWideOnly: true))) == ["16.com.harborlabs.tunnel.daemon"])
        #expect(InventoryFilter(leftBehindOnly: true, systemWideOnly: true).toggleCount == 2)
    }

    @Test func filesLaunchdIgnores() throws {
        let inventory = try fixture()
        #expect(inventory.filtered(by: .init(text: "keystone")).launchdProblems.count == 1)
        #expect(inventory.filtered(by: .init(text: "harbor")).launchdProblems.isEmpty)
        #expect(inventory.filtered(by: .init(leftBehindOnly: true)).launchdProblems.isEmpty)
    }
}

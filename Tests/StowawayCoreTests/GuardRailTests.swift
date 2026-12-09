import Foundation
import Testing
@testable import StowawayCore

/// SW-44: what Stowaway won't touch, and what it says first.
@Suite struct GuardRailTests {
    private func agent(plist: String = "/Users/me/Library/LaunchAgents/org.example.sync.plist",
                       program: String? = "/Applications/Sync.app/Contents/MacOS/sync") -> BackgroundItem {
        var item = BackgroundItem(id: "a", name: "org.example.sync", kind: .agent, isLegacy: true, uids: [501],
                                  job: LaunchdJob(path: plist, domain: .userAgent, label: "org.example.sync"),
                                  plistPath: plist, executablePath: program)
        item.runState = .running(pid: 1)
        return item
    }

    private let app = ItemOwner(identifier: "2.org.example.sync", name: "Sync", kind: .app, appPath: "/Applications/Sync.app")

    @Test(arguments: ["/System/Library/LaunchAgents/x.plist", "/usr/libexec/thing", "/bin/sh", "/sbin/launchd",
                      "/Library/Apple/System/Library/LaunchDaemons/x.plist"])
    func protectedFoldersAreRefused(path: String) {
        let item = agent(program: path)
        #expect(item.isProtected)
        #expect(item.switchPlan(.off, userID: 501) == .failure(.apple))
        #expect(item.removalPlan(userID: 501) == .failure(.apple))
    }

    @Test func usrLocalAndApplicationsAreNot() {
        #expect(!agent(program: "/usr/local/bin/redis-server").isProtected)
        #expect(!agent(program: "/opt/homebrew/bin/redis-server").isProtected)
        #expect(!agent().isProtected)
        #expect(!BackgroundItem.isInProtectedFolder("/Systematic/x"))   // a prefix, not the folder
    }

    @Test func theRestrictedFlagIsReadAndRefused() throws {
        let inventory = Inventory(groups: [ItemGroup(owner: nil, items: [agent()])])
            .readingProtection { $0 == "/Applications/Sync.app/Contents/MacOS/sync" }
        let item = try #require(inventory.items.first)
        #expect(item.hasRestrictedFile)
        #expect(item.switchPlan(.off, userID: 501) == .failure(.apple))
        #expect(Inventory(groups: [ItemGroup(owner: nil, items: [agent()])]).readingProtection { _ in false }
            .items.first?.hasRestrictedFile == false)
    }

    @Test func theFakeSystemsRestrictedFilesReachTheInventory() throws {
        let system = FakeSystem()
        try system.addPlist("/Users/me/Library/LaunchAgents/org.example.sync.plist",
                            ["Label": "org.example.sync", "Program": "/Users/me/bin/sync"])
        system.setRestricted("/Users/me/bin/sync")
        let item = try #require(Inventory.read(from: system, includingDump: false).items.first)
        #expect(item.isProtected)
    }

    @Test func removingSaysItsAppWillPutItBack() {
        let notes = agent().notesBeforeChange(.remove, owner: app, ownerAppInstalled: true)
        #expect(notes.contains { $0.contains("Parts of Sync may stop working") })
        #expect(notes.contains { $0.contains("Sync is still installed") && $0.contains("uninstall Sync") })
        // A left-behind item's app is gone: nothing will put it back.
        #expect(!agent().notesBeforeChange(.remove, owner: app, ownerAppInstalled: false)
            .contains { $0.contains("still installed") })
    }

    @Test func switchingOffSaysTheAppMayComplain() {
        let notes = agent().notesBeforeChange(.switchOff, owner: app, ownerAppInstalled: true)
        #expect(notes.contains { $0.contains("may not work fully") })
        #expect(!notes.contains { $0.contains("still installed") })
    }

    @Test func aKnownItemSaysWhatStopsWorking() throws {
        var item = agent()
        let known = try #require(KnownItems.bundled.items.first { $0.id == "zoom-updater" })
        item.known = KnownMatch(item: known, signerMatches: true)
        #expect(item.notesBeforeChange(.remove, owner: nil, ownerAppInstalled: false).first == "Without it: " + known.ifRemoved)
    }

    @Test func rootItemsAndUnknownOwnersSaySo() {
        var daemon = agent(plist: "/Library/LaunchDaemons/org.example.sync.plist")
        daemon.uids = [0]
        daemon.job = LaunchdJob(path: "/Library/LaunchDaemons/org.example.sync.plist", domain: .daemon, label: "org.example.sync")
        #expect(daemon.notesBeforeChange(.switchOff, owner: app, ownerAppInstalled: false).first?.contains("administrator rights") == true)
        let developer = ItemOwner(identifier: "d", name: "Example Ltd", kind: .developer)
        #expect(agent().notesBeforeChange(.remove, owner: developer, ownerAppInstalled: false).first?.contains("software from Example Ltd") == true)
        #expect(agent().notesBeforeChange(.remove, owner: nil, ownerAppInstalled: false).first?.contains("doesn't know") == true)
    }
}

import Foundation
import Testing
@testable import StowawayCore

/// SW-30: what the main window shows for each item and group.
@Suite struct ItemDisplayTests {
    private func item(_ domain: LaunchdFolder.Domain = .userAgent, _ change: (inout BackgroundItem) -> Void = { _ in }) -> BackgroundItem {
        let job = LaunchdJob(path: "/x/a.plist", domain: domain, label: "a", executable: "/bin/a")
        var item = Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [job])).items[0]
        change(&item)
        return item
    }

    @Test func aPlainItemHasNoBadges() {
        #expect(item().badges == [])
        #expect(item { $0.signature = Signature(kind: .developerID, teamIdentifier: "T") }.badges == [])
    }

    @Test func badgesMostImportantFirst() {
        let everything = item(.daemon) {
            $0.missingFiles = [MissingFile(.program, "/bin/a")]
            $0.signature = Signature(kind: .unsigned)
            $0.known = KnownMatch(item: .init(id: "x", name: "X", labels: ["a"], teamIdentifiers: ["T"], does: "", ifRemoved: "", sources: []),
                                  signerMatches: false)
        }
        #expect(everything.badges == [.leftBehind, .unexpectedSigner, .unsigned, .runsAsRoot])
        #expect(item { $0.signature = Signature(kind: .adHoc) }.badges == [.adHoc])
        #expect(item(.daemon).badges == [.runsAsRoot])
        // Every user's agents don't run as root.
        #expect(item(.globalAgent).badges == [])
        // Unreadable isn't the same as unsigned.
        #expect(item(.daemon) { $0.signature = Signature(kind: .unreadable) }.badges == [.runsAsRoot])
    }

    @Test func everyBadgeExplainsItself() {
        for badge in ItemBadge.allCases {
            #expect(!badge.label.isEmpty && badge.explanation.hasSuffix("."), "\(badge)")
        }
        #expect(ItemBadge.leftBehind.isWarning)
        #expect(!ItemBadge.runsAsRoot.isWarning)
        #expect(!ItemBadge.adHoc.isWarning)
    }

    @Test func switchStates() throws {
        let inventory = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan())
        func state(_ id: String) -> SwitchState? { inventory.items.first { $0.id == id }?.switchState }
        #expect(state("16.com.harborlabs.tunnel.daemon") == .on)       // 0xb
        #expect(state("16.com.harborlabs.tunnel.helper") == .off)      // 0x9, disallowed
        #expect(item().switchState == .unknown)
        var off = LaunchdJob(path: "/x/b.plist", domain: .userAgent, label: "b")
        off.disabledInPlist = true
        #expect(Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [off])).items[0].switchState == .disabled)
    }

    @Test func groupTitles() throws {
        let job = LaunchdJob(path: "/Library/LaunchDaemons/com.docker.vmnetd.plist", domain: .daemon, label: "com.docker.vmnetd")
        let docker = AppInfo(path: "/Applications/Docker.app", bundleIdentifier: "com.docker.docker", name: "Docker")
        let guessed = Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [job]), apps: AppCatalog(installed: [docker]))
        #expect(guessed.groups[0].title == "Docker")
        #expect(guessed.groups[0].subtitle == "App (guessed)")

        let fixture = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan(jobs: [
            LaunchdJob(path: "/Library/LaunchAgents/z.plist", domain: .globalAgent, label: "z"),
        ]))
        let subtitles = Dictionary(fixture.groups.map { ($0.title, $0.subtitle ?? "-") }, uniquingKeysWith: { a, _ in a })
        #expect(subtitles["Lantern Notes"] == "App")
        #expect(subtitles["Harbor Labs Inc."] == "Developer")
        #expect(subtitles["backupd"] == "Unidentified developer")
        #expect(subtitles["No known owner"] == "-")
    }

    @Test func kindNamesForPeople() {
        #expect(BTMItemType.Kind.spotlight.displayName == "Spotlight plug-in")
        #expect(BTMItemType.Kind.app.displayName == "Opens at login")
        #expect(BTMItemType.Kind.daemon.displayName == "Daemon")
    }

    @Test func statusLines() throws {
        #expect(Inventory(includesDump: false).statusLine == "Showing the 0 background items Stowaway can read without a password. Items inside apps aren't listed yet.")
        let full = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan())
        #expect(full.statusLine == "10 background items, as System Settings lists them.")
        let cancelled = Inventory(groups: [ItemGroup(owner: nil, items: [item()])], dumpProblem: .cancelled)
        #expect(cancelled.statusLine == "The full list couldn't be read (the password dialog was cancelled). Showing the 1 background item in the launchd folders.")
    }
}

import Testing
@testable import StowawayCore

/// SW-36: what VoiceOver reads for a row.
@Suite struct ItemAccessibilityTests {
    @Test func aRunningRootDaemon() {
        var item = BackgroundItem(id: "d", name: "com.example.helper", kind: .daemon, isLegacy: true, uids: [0],
                                  plistPath: "/Library/LaunchDaemons/com.example.helper.plist")
        item.runState = .running(pid: 42)
        let spoken = item.spokenDescription
        #expect(spoken.hasPrefix("com.example.helper, Daemon, running"))
        #expect(spoken.contains(item.summary))
        #expect(spoken.contains("Runs as root"))
        #expect(spoken.hasSuffix("."))
        #expect(!spoken.contains(".."))
    }

    @Test func anItemWithNothingKnown() {
        let item = BackgroundItem(id: "x", name: "Lantern", kind: .app, isLegacy: false)
        let spoken = item.spokenDescription
        #expect(spoken.hasPrefix("Lantern, \(BTMItemType.Kind.app.displayName)"))
        #expect(!spoken.contains("running"))
        #expect(!spoken.contains(".."))
    }

    @Test func includesTheKnownNote() throws {
        var item = BackgroundItem(id: "k", name: "com.google.GoogleUpdater.wake", kind: .agent, isLegacy: true, uids: [501])
        let known = try #require(KnownItems.bundled.items.first)
        item.known = KnownMatch(item: known, signerMatches: nil)
        #expect(item.spokenDescription.contains(known.does))
    }
}

import Foundation
import Testing
@testable import StowawayCore

/// SW-48: the record of what Stowaway changed.
@Suite struct ActivityLogTests {
    private let file = "/Users/me/Library/Application Support/Stowaway/Activity.json"

    private func plan(_ direction: SwitchPlan.Direction) -> SwitchPlan {
        SwitchPlan(direction: direction, label: "org.example.sync", domain: "gui/501", steps: [], needsAdmin: false)
    }

    @Test func anEmptyLogReadsAsNothing() {
        #expect(ActivityLog.read(on: FakeSystem()).isEmpty)
    }

    @Test func recordsNewestFirst() throws {
        let system = FakeSystem()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try ActivityLog.record(Activity(plan(.off), title: "Sync", ownerName: nil, date: start), on: system)
        try ActivityLog.record(Activity(plan(.on), title: "Sync", ownerName: nil, date: start.addingTimeInterval(60)), on: system)
        let entries = ActivityLog.read(on: system)
        #expect(entries.map(\.action) == [.switchedOn, .switchedOff])
        #expect(entries.first?.actionName == "Switched on")
        #expect(entries.first?.label == "org.example.sync")
        #expect(entries.first?.domain == "gui/501")
        #expect(entries.first?.date == start.addingTimeInterval(60))
        #expect(Set(entries.map(\.id)).count == 2)
    }

    @Test func describesRemovalsAndRestores() {
        let removal = RemovalPlan(label: "com.example.helper", title: "Helper", plistPath: "/Library/LaunchDaemons/com.example.helper.plist",
                                  domain: "system", stopStep: nil, needsAdmin: true)
        let removed = Activity(removal)
        #expect(removed.action == .removed)
        #expect(removed.title == "Helper")
        #expect(removed.domain == "system")
        let entry = RemovedItem(id: "e", label: "com.example.helper", title: "Helper",
                                originalPath: "/Library/LaunchDaemons/com.example.helper.plist", domain: "system",
                                removedAt: Date(), needsAdmin: true, sha256: nil)
        #expect(Activity(restored: entry, .done).note == nil)
        #expect(Activity(restored: entry, .backButNotLoaded("")).note?.contains("next login") == true)
        #expect(Activity(restored: entry, .backAndStillOff).note?.contains("still switched off") == true)
        #expect(Activity(restored: entry, .done).actionName == "Restored")
    }

    @Test func keepsOnlyTheNewest() throws {
        let system = FakeSystem()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<(ActivityLog.limit + 5) {
            try ActivityLog.record(Activity(plan(.off), title: "Sync \(i)", ownerName: nil, date: start.addingTimeInterval(Double(i))), on: system)
        }
        let entries = ActivityLog.read(on: system)
        #expect(entries.count == ActivityLog.limit)
        #expect(entries.first?.title == "Sync \(ActivityLog.limit + 4)")
    }

    @Test func anUnreadableLogIsKeptAside() throws {
        let system = FakeSystem()
        try system.createDirectory(atPath: (file as NSString).deletingLastPathComponent)
        try system.writeFile(Data("not json".utf8), atPath: file)
        #expect(ActivityLog.read(on: system).isEmpty)
        try ActivityLog.record(Activity(plan(.off), title: "Sync", ownerName: nil), on: system)
        #expect(ActivityLog.read(on: system).count == 1)
        #expect(system.contents(atPath: file + ".unreadable") == Data("not json".utf8))
        // A second bad log replaces the first one kept aside.
        try system.writeFile(Data("still not json".utf8), atPath: file)
        try ActivityLog.record(Activity(plan(.on), title: "Sync", ownerName: nil), on: system)
        #expect(system.contents(atPath: file + ".unreadable") == Data("still not json".utf8))
    }

    @Test func theFileIsReadableJSON() throws {
        let system = FakeSystem()
        try ActivityLog.record(Activity(plan(.off), title: "Sync", ownerName: nil, date: Date(timeIntervalSince1970: 1_800_000_000)), on: system)
        let text = try #require(system.contents(atPath: file).flatMap { String(data: $0, encoding: .utf8) })
        #expect(text.contains("\"action\" : \"switchedOff\""))
        #expect(text.contains("2027-01-15T08:00:00Z"))
    }

    @Test func keepsWhoseItWas() throws {
        let system = FakeSystem()
        try ActivityLog.record(Activity(plan(.off), title: "Helper Updater", ownerName: "Usage"), on: system)
        #expect(ActivityLog.read(on: system).first?.ownerName == "Usage")
        var removal = RemovalPlan(label: "a", title: "Helper", plistPath: "/p.plist", domain: "gui/501", stopStep: nil, needsAdmin: false)
        removal.ownerName = "Lantern"
        #expect(Activity(removal).ownerName == "Lantern")
        let entry = RemovedItem(id: "e", label: "a", title: "Helper", originalPath: "/p.plist", domain: "gui/501",
                                removedAt: Date(), needsAdmin: nil, sha256: nil, ownerName: "Lantern")
        #expect(Activity(restored: entry, .done).ownerName == "Lantern")
        // Logs written before owners were kept still read.
        let old = Data(#"[{"action":"removed","date":"2027-01-15T08:00:00Z","domain":"gui/501","label":"a","title":"Helper"}]"#.utf8)
        try system.writeFile(old, atPath: file)
        #expect(ActivityLog.read(on: system).first?.ownerName == nil)
    }

    @Test func titlesNameTheOwner() {
        #expect(titleWithOwner("Helper Updater", "Usage") == "Usage · Helper Updater")
        #expect(titleWithOwner("Helper Updater", nil) == "Helper Updater")
        #expect(titleWithOwner("Lantern", "Lantern") == "Lantern")
        #expect(titleWithOwner("Lantern", "") == "Lantern")
    }
}

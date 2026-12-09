import Foundation
import Testing
@testable import StowawayCore

/// SW-37: what the cards show at a glance.
@Suite struct ItemPresentationTests {
    private func job(_ kind: BTMItemType.Kind = .agent, domain: LaunchdFolder.Domain = .userAgent,
                     runAtLoad: Bool = false, keepAlive: LaunchdJob.KeepAlive = .no, interval: Int? = nil,
                     calendar: Bool = false, watched: [String] = [], other: [String] = []) -> BackgroundItem {
        let job = LaunchdJob(path: "/x.plist", domain: domain, label: "org.example.x", runAtLoad: runAtLoad,
                             keepAlive: keepAlive, startInterval: interval, hasCalendarSchedule: calendar,
                             watchedPaths: watched, otherKeys: other)
        return BackgroundItem(id: "x", name: "org.example.x", kind: kind, isLegacy: true,
                              uids: domain == .userAgent ? [501] : [0], job: job, plistPath: "/x.plist")
    }

    @Test func tagsSayWhenItRuns() {
        #expect(job(runAtLoad: true, keepAlive: .always).tag == "Always on")
        #expect(job(runAtLoad: true, interval: 3600).tag == "Hourly")
        #expect(job(interval: 86400).tag == "Daily")
        #expect(job(interval: 21600).tag == "Every 6 hours")
        #expect(job(calendar: true).tag == "Scheduled")
        #expect(job(runAtLoad: true).tag == "At login")
        #expect(job(.daemon, domain: .daemon, runAtLoad: true).tag == "At startup")
        #expect(job(watched: ["/tmp"]).tag == "On file change")
        #expect(job(keepAlive: .when(["SuccessfulExit"])).tag == "When needed")
        #expect(job(other: ["MachServices"]).tag == "On demand")
        #expect(job().tag == "Manual")
        #expect(BackgroundItem(id: "a", name: "A", kind: .app, isLegacy: false).tag == "At login")
        #expect(BackgroundItem(id: "b", name: "B", kind: .agent, isLegacy: false).tag == "In background")
    }

    @Test func offWinsOverRunning() {
        var item = job()
        item.runState = .running(pid: 3)
        #expect(item.status == .running)
        item.launchdOverride = false
        #expect(item.status == .off)
        item = job()
        #expect(item.status == .unknown)
        item.runState = .notLoaded
        #expect(item.status == .notLoaded)
        #expect(BackgroundItem.Status.notRunning.label == "Not running")
    }

    @Test func plainFacts() {
        var item = job(runAtLoad: true, keepAlive: .always)
        item.signature = Signature(kind: .developerID, teamIdentifier: "T", developerName: "Jane Example")
        item.record = BTMRecord(lastUse: Date(timeIntervalSince1970: 1_000_000))
        let facts = item.keyFacts(relativeTo: Date(timeIntervalSince1970: 1_000_000 + 3 * 86400))
        #expect(facts.map(\.label) == ["When", "Runs for", "Signed by", "Last ran"])
        #expect(facts[0].value == "Starts when you log in and keeps running.")
        #expect(facts[1].value == "You")
        #expect(facts[2].value == "Jane Example")
        #expect(facts[3].value == "3 days ago")
        #expect(job(.daemon, domain: .daemon).runsFor == "The whole Mac")
        item.signature = Signature(kind: .unsigned)
        #expect(item.signedBy == "Not signed")
        item.signature = nil
        #expect(item.signedBy == "Couldn't check")
        #expect(!job().keyFacts().contains { $0.label == "Last ran" })
    }

    @Test func theDescriptionPrefersTheKnownNote() throws {
        var item = job()
        #expect(item.plainDescription == nil)   // the key facts say it all
        #expect(BackgroundItem(id: "u", name: "com.example.updater", kind: .agent, isLegacy: true).plainDescription
            == "Its name suggests it checks for updates.")
        let known = try #require(KnownItems.bundled.items.first)
        item.known = KnownMatch(item: known, signerMatches: nil)
        #expect(item.plainDescription == known.does)
    }

    @Test func groupIDsAreStableAndUnique() {
        let dev = ItemOwner(identifier: "dev", name: "x", kind: .unidentifiedDeveloper)
        let a = ItemGroup(owner: dev, items: [BackgroundItem(id: "a", name: "a", kind: .agent, isLegacy: true)])
        let b = ItemGroup(owner: dev, items: [BackgroundItem(id: "b", name: "b", kind: .agent, isLegacy: true)])
        #expect(a.id != b.id)
        let app = ItemOwner(identifier: "2.com.example", name: "Example", kind: .app)
        #expect(ItemGroup(owner: app, items: []).id == "2.com.example")
        #expect(ItemGroup(owner: nil, items: []).id == "no-owner")
    }
}

import Foundation
import Testing
@testable import StowawayCore

@Suite struct BTMDumpTests {
    private func fixture() throws -> BTMDump {
        BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt"))
    }

    private func record(_ identifier: String, in dump: BTMDump) throws -> BTMRecord {
        try #require(dump.records.first { $0.identifier == identifier }, "no record \(identifier)")
    }

    // MARK: The fixture

    @Test func readsTheFixtureWithoutWarnings() throws {
        let dump = try fixture()
        #expect(dump.warnings == [])
    }

    /// SW-10's acceptance: as many records as `grep -c '^ #'` counts.
    @Test func recordCountMatchesTheRecordLines() throws {
        let text = try Fixtures.text("dumpbtm-27.2.txt")
        let recordLines = text.split(separator: "\n").filter { $0.hasPrefix(" #") }.count
        #expect(BTMDump.parse(text).records.count == recordLines)
        #expect(recordLines == 14)
    }

    @Test func readsEachUserGroup() throws {
        let groups = try fixture().groups
        #expect(groups.map(\.uid) == [-2, 0, 501])
        #expect(groups.map(\.records.count) == [3, 2, 9])
        #expect(groups[0].uuid == "FFFFEEEE-DDDD-CCCC-BBBB-AAAAFFFFFFFE")
        #expect(groups[0].serviceManagementMigrated == true)
        #expect(groups[0].launchServicesRegistered == false)
        #expect(groups[1].serviceManagementMigrated == false)
        #expect(groups[2].launchServicesRegistered == true)
    }

    @Test func readsEveryFieldOfALegacyDaemon() throws {
        let daemon = try record("16.com.harborlabs.tunnel.daemon", in: fixture())
        #expect(daemon.uuid == "1A2B3C4D-0001-4000-8000-000000000002")
        #expect(daemon.name == "Harbor Tunnel")
        #expect(daemon.developerName == "Harbor Labs Inc.")
        #expect(daemon.teamIdentifier == "HARBOR1234")
        #expect(daemon.type == BTMItemType(name: "legacy daemon", rawValue: 0x10010))
        #expect(daemon.type?.kind == .daemon)
        #expect(daemon.type?.isLegacy == true)
        #expect(daemon.flags == BTMFlags(names: ["legacy"], rawValue: 0x1))
        #expect(daemon.flags?.isLegacy == true)
        #expect(daemon.disposition == BTMDisposition(names: ["enabled", "allowed", "notified"], rawValue: 0xb))
        #expect(daemon.url == "/Library/LaunchDaemons/com.harborlabs.tunnel.daemon.plist")
        #expect(daemon.executablePath == "/Applications/Harbor Tunnel.app/Contents/Resources/harbord")
        #expect(daemon.generation == 21)
        #expect(daemon.parentIdentifier == "Harbor Labs Inc.")
        #expect(daemon.bundleIdentifier == nil)
        #expect(daemon.otherFields == [:])
    }

    @Test func readsTheLastUseDateWithItsTimeZone() throws {
        let daemon = try record("16.com.harborlabs.tunnel.daemon", in: fixture())
        // 2026-12-08 21:29:50 at +03:00 is 18:29:50 UTC.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let expected = utc.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 18, minute: 29, second: 50))
        #expect(daemon.lastUse == expected)
    }

    @Test func treatsNullAsMissing() throws {
        let dump = try fixture()
        let unknownDeveloper = try #require(dump.groups[2].records.first)
        #expect(unknownDeveloper.name == nil)
        #expect(unknownDeveloper.developerName == nil)
        #expect(unknownDeveloper.url == nil)
        #expect(unknownDeveloper.identifier == "Unknown Developer")
    }

    @Test func readsEmbeddedItemLists() throws {
        let dump = try fixture()
        let developer = try record("Harbor Labs Inc.", in: dump)
        #expect(developer.embeddedItemIdentifiers == ["16.com.harborlabs.tunnel.daemon", "16.com.harborlabs.tunnel.helper"])
        let app = try record("2.com.example.lanternnotes", in: dump)
        #expect(app.embeddedItemIdentifiers.count == 4)
        #expect(app.embeddedItemIdentifiers.last == "2048.com.example.lanternnotes.preview")
        // The list ends at the blank line: the next record has none.
        #expect(try record("4.com.example.lanternnotes.launcher", in: dump).embeddedItemIdentifiers == [])
    }

    @Test func recognizesEveryKindInTheFixture() throws {
        let kinds = Set(try fixture().records.compactMap { $0.type?.kind })
        #expect(kinds == [.app, .loginItem, .agent, .daemon, .developer, .spotlight, .quickLook, .backgroundAppRefresh])
    }

    @Test func tellsLegacyItemsFromModernOnes() throws {
        let dump = try fixture()
        #expect(try record("8.org.example.cachewarmer", in: dump).type?.isLegacy == true)
        let modern = try record("8.com.example.lanternnotes.sync", in: dump)
        #expect(modern.type?.kind == .agent)
        #expect(modern.type?.isLegacy == false)
        #expect(modern.url == "Contents/Library/LaunchAgents/com.example.lanternnotes.sync.plist")
    }

    @Test func readsSandboxedFlag() throws {
        let preview = try record("2048.com.example.lanternnotes.preview", in: fixture())
        #expect(preview.flags?.isSandboxed == true)
        #expect(preview.flags?.isLegacy == false)
    }

    // MARK: Dispositions

    @Test(arguments: [
        ("[enabled, allowed, notified] (0xb)", true, true, true),
        ("[disabled, allowed, not notified] (0x2)", false, true, false),
        ("[disabled, allowed, notified] (0xa)", false, true, true),
        ("[enabled, disallowed, notified] (0x9)", true, false, true),
        ("[enabled, allowed, not notified] (0x3)", true, true, false),
    ])
    func decodesDispositions(_ text: String, enabled: Bool, allowed: Bool, notified: Bool) throws {
        let dump = BTMDump.parse(oneRecord(["Disposition: \(text)"]))
        let disposition = try #require(dump.records.first?.disposition)
        #expect(disposition.isEnabled == enabled)
        #expect(disposition.isAllowed == allowed)
        #expect(disposition.isNotified == notified)
    }

    @Test func decodesDispositionWordsWhenTheNumberIsMissing() throws {
        let dump = BTMDump.parse(oneRecord(["Disposition: [enabled, disallowed, not notified]"]))
        let disposition = try #require(dump.records.first?.disposition)
        #expect(disposition.rawValue == nil)
        #expect(disposition.isEnabled)
        #expect(!disposition.isAllowed)
        #expect(!disposition.isNotified)
    }

    // MARK: Awkward input

    @Test func emptyInputGivesAnEmptyDump() {
        #expect(BTMDump.parse("") == BTMDump())
    }

    @Test func keepsUnknownFields() throws {
        let dump = BTMDump.parse(oneRecord(["Name: Thing", "Sparkle Factor: 11"]))
        let thing = try #require(dump.records.first)
        #expect(thing.name == "Thing")
        #expect(thing.otherFields == ["Sparkle Factor": "11"])
        #expect(dump.warnings == [])
    }

    @Test func keepsUnknownGroupHeaderFields() throws {
        let text = " Records for UID 501 : X\n New Header: yes\n\n Items:\n\n #1:\n Name: A\n"
        let group = try #require(BTMDump.parse(text).groups.first)
        #expect(group.otherFields == ["New Header": "yes"])
        #expect(group.records.count == 1)
    }

    @Test func unknownTypeKeepsItsNameAndNumber() throws {
        let type = try #require(BTMDump.parse(oneRecord(["Type: teleporter (0x8000)"])).records.first?.type)
        #expect(type == BTMItemType(name: "teleporter", rawValue: 0x8000))
        #expect(type.kind == .unknown)
        #expect(!type.isLegacy)
    }

    @Test func typeWithoutANumberGoesByName() throws {
        let type = try #require(BTMDump.parse(oneRecord(["Type: legacy agent"])).records.first?.type)
        #expect(type.rawValue == nil)
        #expect(type.kind == .agent)
        #expect(type.isLegacy)
    }

    @Test func aBadLineIsAWarningNotAFailure() throws {
        let dump = BTMDump.parse(oneRecord(["Name: A", "this line makes no sense", "Generation: 4"]))
        let record = try #require(dump.records.first)
        #expect(record.name == "A")
        #expect(record.generation == 4)
        #expect(dump.warnings.count == 1)
        #expect(dump.warnings.first?.contains("this line makes no sense") == true)
    }

    @Test func valuesMayContainColons() throws {
        let dump = BTMDump.parse(oneRecord(["Name: Backup: Nightly", "URL: file:///Applications/X.app"]))
        let record = try #require(dump.records.first)
        #expect(record.name == "Backup: Nightly")
        #expect(record.url == "file:///Applications/X.app")
    }

    @Test func readsWindowsLineEndings() throws {
        let text = oneRecord(["Name: A", "Generation: 2"]).replacingOccurrences(of: "\n", with: "\r\n")
        let dump = BTMDump.parse(text)
        #expect(dump.records.first?.name == "A")
        #expect(dump.records.first?.generation == 2)
        #expect(dump.warnings == [])
    }

    @Test func badNumbersAndDatesAreMissing() throws {
        let dump = BTMDump.parse(oneRecord(["Generation: lots", "Last Use: yesterday"]))
        let record = try #require(dump.records.first)
        #expect(record.generation == nil)
        #expect(record.lastUse == nil)
    }

    @Test func aRecordBeforeAnyGroupIsKeptWithAWarning() throws {
        let dump = BTMDump.parse(" #1:\n Name: Stray\n")
        #expect(dump.records.map(\.name) == ["Stray"])
        #expect(dump.groups.first?.uid == Int.min)
        #expect(dump.warnings.count == 1)
    }

    @Test func aGroupWithoutAUserIDIsKeptWithAWarning() throws {
        let dump = BTMDump.parse(" Records for UID ? : X\n\n Items:\n\n #1:\n Name: A\n")
        #expect(dump.records.count == 1)
        #expect(dump.warnings.count == 1)
    }

    @Test func aListEntryOutsideAListIsAWarning() {
        let dump = BTMDump.parse(oneRecord(["Name: A", "#1: loose.id"]))
        #expect(dump.records.first?.embeddedItemIdentifiers == [])
        #expect(dump.warnings.count == 1)
    }

    @Test func aRecordWithNoFieldsStillCounts() {
        let dump = BTMDump.parse(" Records for UID 501 : X\n\n Items:\n\n #1:\n\n #2:\n Name: B\n")
        #expect(dump.records.count == 2)
        #expect(dump.records.first == BTMRecord())
    }

    /// A real dump from this Mac, when one is given. Real dumps list the
    /// user's software, so they are never committed (see Fixtures/README.md):
    /// `sfltool dumpbtm > /tmp/btm.txt; STOWAWAY_REAL_DUMP=/tmp/btm.txt swift test`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STOWAWAY_REAL_DUMP"] != nil))
    func readsARealDump() throws {
        let path = try #require(ProcessInfo.processInfo.environment["STOWAWAY_REAL_DUMP"])
        let text = try String(contentsOfFile: path, encoding: .utf8)
        let dump = BTMDump.parse(text)
        let recordLines = text.split(separator: "\n").filter { $0.hasPrefix(" #") }.count
        #expect(dump.records.count == recordLines)
        #expect(dump.warnings == [])
        #expect(!dump.records.contains { $0.type == nil || $0.type?.kind == .unknown })
        #expect(!dump.records.contains { $0.disposition?.rawValue == nil })
    }
}

/// A dump with one group and one record made of `fields`.
private func oneRecord(_ fields: [String]) -> String {
    ([" Records for UID 501 : X", "", " Items:", "", " #1:"] + fields.map { "    \($0)" }).joined(separator: "\n") + "\n"
}

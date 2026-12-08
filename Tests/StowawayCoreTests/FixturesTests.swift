import Testing
@testable import StowawayCore

/// Checks on the fixtures themselves, so a broken fixture fails here with a
/// clear message rather than deep inside a parser test.
@Suite struct FixturesTests {
    @Test func btmDumpHasEveryUserGroup() throws {
        let dump = try Fixtures.text("dumpbtm-27.2.txt")
        let groups = dump.split(separator: "\n").filter { $0.hasPrefix(" Records for UID ") }
        #expect(groups.count == 3)
    }

    @Test func btmDumpHasFourteenRecords() throws {
        let dump = try Fixtures.text("dumpbtm-27.2.txt")
        let records = dump.split(separator: "\n").filter { $0.hasPrefix(" #") }
        #expect(records.count == 14)
    }

    @Test func versionIsSet() {
        #expect(!Stowaway.version.isEmpty)
    }
}

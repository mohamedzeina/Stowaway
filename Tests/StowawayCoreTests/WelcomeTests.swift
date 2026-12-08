import Testing
@testable import StowawayCore

/// SW-35: the first-run screen.
@Suite struct WelcomeTests {
    @Test func showsOnceForEachVersion() {
        #expect(Welcome.shouldShow(seenVersion: 0))
        #expect(!Welcome.shouldShow(seenVersion: Welcome.version))
        #expect(Welcome.shouldShow(seenVersion: Welcome.version - 1))
        #expect(!Welcome.shouldShow(seenVersion: Welcome.version + 1))   // a newer build was run before
    }

    @Test func coversWhatItReadsWhatItChangesAndUndo() {
        let text = Welcome.points.map { "\($0.title) \($0.text)" }.joined(separator: " ").lowercased()
        #expect(Welcome.points.count == 3)
        #expect(text.contains("password"))
        #expect(text.contains("confirm"))
        #expect(text.contains("removed folder"))
        #expect(!text.contains("safe"))   // facts, not promises (as in SW-25)
        #expect(Welcome.points.allSatisfy { !$0.symbol.isEmpty && !$0.text.isEmpty })
    }
}

import Foundation
import Testing
@testable import StowawayCore

/// SW-42: removing a user's agent by moving its plist aside. Only the fake
/// and temporary folders are touched.
@Suite struct RemovalTests {
    private let plist = "/Users/me/Library/LaunchAgents/org.example.sync.plist"
    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    private func agent(runState: RunState? = .running(pid: 9), path: String? = nil,
                       domain: LaunchdFolder.Domain = .userAgent) -> BackgroundItem {
        let path = path ?? plist
        var item = BackgroundItem(id: "a", name: "org.example.sync", kind: .agent, isLegacy: true, uids: [501],
                                  job: LaunchdJob(path: path, domain: domain, label: "org.example.sync"), plistPath: path)
        item.runState = runState
        return item
    }

    private func system() throws -> FakeSystem {
        let system = FakeSystem()
        try system.addPlist(plist, ["Label": "org.example.sync"])
        return system
    }

    @Test func stopsItAndMovesItsPlistAside() throws {
        let system = try system()
        let plan = try agent().removalPlan(userID: 501).get()
        guard case let .done(entry) = plan.perform(on: system, now: now) else { Issue.record("not removed"); return }
        let folder = removedFolder(home: "/Users/me")
        #expect(system.launchctlCommands == [["bootout", "gui/501/org.example.sync"]])
        #expect(!system.fileExists(atPath: plist))
        #expect(system.fileExists(atPath: entry.storedPath(in: folder)))
        #expect(entry.originalPath == plist)
        #expect(entry.title == "Sync")
        #expect(RemovedItem.list(on: system) == [entry])
        #expect(plan.explanation.contains("Nothing is deleted"))
    }

    @Test func anItemThatIsNotLoadedIsOnlyMoved() throws {
        let system = try system()
        let plan = try agent(runState: .notLoaded).removalPlan(userID: 501).get()
        #expect(plan.stopStep == nil)
        guard case .done = plan.perform(on: system, now: now) else { Issue.record("not removed"); return }
        #expect(system.launchctlCommands.isEmpty)
    }

    @Test func aFailedStopMovesNothing() throws {
        let system = try system()
        system.failLaunchctl("bootout", with: "Operation not permitted")
        let outcome = try agent().removalPlan(userID: 501).get().perform(on: system, now: now)
        guard case let .failed(message) = outcome else { Issue.record("expected a failure"); return }
        #expect(message.contains("nothing was moved"))
        #expect(system.fileExists(atPath: plist))
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    @Test func aStopOfSomethingAlreadyGoneStillRemoves() throws {
        let system = try system()
        system.failLaunchctl("bootout", with: "Boot-out failed: 3: No such process")
        guard case .done = try agent().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("not removed"); return
        }
        #expect(!system.fileExists(atPath: plist))
    }

    @Test func aFailedMoveSaysItWasLeftStopped() throws {
        let system = try system()
        system.failMoves()
        guard case let .failed(message) = try agent().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("expected a failure"); return
        }
        #expect(message.contains("couldn't be moved"))
        #expect(system.fileExists(atPath: plist))
        #expect(RemovedItem.list(on: system).isEmpty)   // a note with no plist isn't listed
    }

    @Test func twoRemovalsInTheSameSecondGetTheirOwnEntries() throws {
        let system = try system()
        let other = "/Users/me/Library/LaunchAgents/org.example.sync 2.plist"
        try system.addPlist(other, ["Label": "org.example.sync"])
        guard case let .done(first) = try agent().removalPlan(userID: 501).get().perform(on: system, now: now),
              case let .done(second) = try agent(path: other).removalPlan(userID: 501).get().perform(on: system, now: now)
        else { Issue.record("not removed"); return }
        #expect(first.id != second.id)
        #expect(RemovedItem.list(on: system).count == 2)
    }

    @Test func aLinkedPlistMovesAsTheLink() throws {
        let system = FakeSystem()
        try system.addPlist("/Applications/Sync.app/Contents/Library/org.example.sync.plist", ["Label": "org.example.sync"])
        system.addLink(plist, to: "/Applications/Sync.app/Contents/Library/org.example.sync.plist")
        guard case let .done(entry) = try agent().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("not removed"); return
        }
        let stored = entry.storedPath(in: removedFolder(home: "/Users/me"))
        #expect(system.destinationOfSymbolicLink(atPath: stored) == "/Applications/Sync.app/Contents/Library/org.example.sync.plist")
        #expect(system.fileExists(atPath: "/Applications/Sync.app/Contents/Library/org.example.sync.plist"))   // the app's own copy stays
    }

    @Test func refusesWhatItShouldNotRemove() {
        var apple = agent()
        apple.signature = Signature(kind: .apple)
        #expect(apple.removalPlan(userID: 501) == .failure(.apple))
        let app = BackgroundItem(id: "x", name: "Lantern", kind: .app, isLegacy: false)
        #expect(app.removalPlan(userID: 501) == .failure(.opensAtLogin))
        var gone = agent()
        gone.missingFiles = [MissingFile(.plist, plist)]
        #expect(gone.removalPlan(userID: 501) == .failure(.plistGone))
    }

    @Test func listSkipsEntriesWithoutANote() throws {
        let system = FakeSystem()
        let folder = removedFolder(home: "/Users/me")
        try system.createDirectory(atPath: "\(folder)/stray")
        try system.writeFile(Data("not json".utf8), atPath: "\(folder)/broken/\(RemovedItem.noteName)")
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    /// The real file calls, in a temporary folder only.
    @Test func theLiveFileCallsWork() throws {
        let live = LiveSystem()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stowaway-removal-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        try live.createDirectory(atPath: "\(root)/a/b")
        try live.writeFile(Data("x".utf8), atPath: "\(root)/a/file")
        try live.moveItem(atPath: "\(root)/a/file", toPath: "\(root)/a/b/file")
        #expect(live.fileExists(atPath: "\(root)/a/b/file"))
        try live.writeFile(Data("y".utf8), atPath: "\(root)/a/other")
        #expect(throws: (any Error).self) { try live.moveItem(atPath: "\(root)/a/other", toPath: "\(root)/a/b/file") }
        #expect(live.contents(atPath: "\(root)/a/b/file") == Data("x".utf8))   // never overwritten
        try live.removeItem(atPath: "\(root)/a/b/file")
        #expect(!live.fileExists(atPath: "\(root)/a/b/file"))
    }
}

/// SW-47: putting a removed item back.
@Suite struct RestoreTests {
    private let plist = "/Users/me/Library/LaunchAgents/org.example.sync.plist"

    private func removed() throws -> (FakeSystem, RemovedItem) {
        let system = FakeSystem()
        try system.addPlist(plist, ["Label": "org.example.sync"])
        var item = BackgroundItem(id: "a", name: "org.example.sync", kind: .agent, isLegacy: true, uids: [501],
                                  job: LaunchdJob(path: plist, domain: .userAgent, label: "org.example.sync"), plistPath: plist)
        item.runState = .notLoaded
        guard case let .done(entry) = try item.removalPlan(userID: 501).get().perform(on: system) else {
            throw CocoaError(.featureUnsupported)
        }
        return (system, entry)
    }

    @Test func movesItBackLoadsItAndClearsTheEntry() throws {
        let (system, entry) = try removed()
        #expect(entry.restore(on: system) == .done)
        #expect(system.fileExists(atPath: plist))
        #expect(system.launchctlCommands.last == ["bootstrap", "gui/501", plist])
        #expect(RemovedItem.list(on: system).isEmpty)
        #expect(!system.fileExists(atPath: "\(removedFolder(home: "/Users/me"))/\(entry.id)"))
    }

    @Test func neverOverwritesANewCopy() throws {
        let (system, entry) = try removed()
        try system.addPlist(plist, ["Label": "org.example.sync", "New": true])
        guard case let .failed(message) = entry.restore(on: system) else { Issue.record("expected a refusal"); return }
        #expect(message.contains("already at"))
        #expect(RemovedItem.list(on: system).map(\.id) == [entry.id])   // still there to restore later
        #expect(system.launchctlCommands.isEmpty)
    }

    @Test func aSwitchedOffItemComesBackSwitchedOff() throws {
        // Switched off, then removed: launchd keeps the override, and won't
        // load it ("Bootstrap failed: 5: Input/output error").
        let (system, entry) = try removed()
        system.setLaunchdDomain("gui/501", "gui/501 = {\n\tdisabled services = {\n\t\t\"org.example.sync\" => disabled\n\t}\n}\n")
        system.failLaunchctl("bootstrap", with: "Bootstrap failed: 5: Input/output error")
        #expect(entry.restore(on: system) == .backAndStillOff)
        #expect(system.fileExists(atPath: plist))
        #expect(!system.launchctlCommands.contains { $0.first == "bootstrap" })
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    @Test func alreadyLoadedCountsAsDone() throws {
        let (system, entry) = try removed()
        system.failLaunchctl("bootstrap", with: "Bootstrap failed: service already loaded")
        #expect(entry.restore(on: system) == .done)
    }

    @Test func aFailedLoadStillPutsItBack() throws {
        let (system, entry) = try removed()
        system.failLaunchctl("bootstrap", with: "Bootstrap failed: 5: Input/output error")
        guard case let .backButNotLoaded(message) = entry.restore(on: system) else { Issue.record("expected back but not loaded"); return }
        #expect(message.contains("next login"))
        #expect(system.fileExists(atPath: plist))
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    @Test func aFolderThatWasDeletedIsMadeAgain() throws {
        let (system, entry) = try removed()
        try system.removeItem(atPath: "/Users/me/Library/LaunchAgents")   // empty once the plist moved out
        #expect(!system.fileExists(atPath: "/Users/me/Library/LaunchAgents"))
        #expect(entry.restore(on: system) == .done)
        #expect(system.fileExists(atPath: "/Users/me/Library/LaunchAgents"))
    }

    @Test func aMissingStoredPlistChangesNothing() throws {
        let (system, entry) = try removed()
        try system.removeItem(atPath: entry.storedPath(in: removedFolder(home: "/Users/me")))
        guard case .failed = entry.restore(on: system) else { Issue.record("expected a failure"); return }
        #expect(system.launchctlCommands.isEmpty)
    }
}

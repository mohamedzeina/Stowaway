import Foundation
import Testing
@testable import StowawayCore

/// SW-43: removing and restoring items in `/Library` behind the
/// administrator prompt, run for real in a sandbox folder. After the
/// security review: they're kept in a root-owned store, and the restore
/// checks paths, domain, owner and SHA-256 as root before trusting them.
@Suite struct SystemWideRemovalTests {
    private let plist = "/Library/LaunchDaemons/com.example.helper.plist"
    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    private func daemon(path: String? = nil, link: String? = nil) -> BackgroundItem {
        let path = path ?? plist
        var item = BackgroundItem(id: "d", name: "com.example.helper", kind: .daemon, isLegacy: true, uids: [0],
                                  job: LaunchdJob(path: path, domain: .daemon, linkDestination: link, label: "com.example.helper"),
                                  plistPath: path)
        item.runState = .running(pid: 4)
        return item
    }

    private func sandbox() throws -> SandboxSystem {
        let system = try SandboxSystem()
        try Data("<plist/>".utf8).write(to: URL(fileURLWithPath: system.real(plist)))
        return system
    }

    @Test func plansCheckWhereThePlistIs() throws {
        let plan = try daemon().removalPlan(userID: 501).get()
        #expect(plan.needsAdmin)
        #expect(plan.domain == "system")
        #expect(plan.explanation.contains("administrator password"))
        #expect(daemon(link: "/Applications/X.app/Contents/Library/x.plist").removalPlan(userID: 501) == .failure(.linkedSystemPlist))
        #expect(daemon(path: "/Library/LaunchDaemons/sub/x.plist").removalPlan(userID: 501) == .failure(.unexpectedLocation))
        #expect(daemon(path: "/opt/x.plist").removalPlan(userID: 501) == .failure(.unexpectedLocation))
    }

    @Test func pathAndDomainChecks() {
        #expect(isAllowedSystemPlistPath("/Library/LaunchDaemons/com.example.x.plist"))
        #expect(isAllowedSystemPlistPath("/Library/LaunchAgents/com.example.x.plist"))
        #expect(!isAllowedSystemPlistPath("/Library/LaunchDaemons/../../etc/sudoers"))
        #expect(!isAllowedSystemPlistPath("/Library/LaunchDaemons/"))
        #expect(!isAllowedSystemPlistPath("/Library/LaunchDaemons/.."))
        #expect(!isAllowedSystemPlistPath("/etc/sudoers"))
        #expect(isAllowedDomain("system"))
        #expect(isAllowedDomain("gui/501"))
        #expect(!isAllowedDomain("gui/"))
        #expect(!isAllowedDomain("gui/501; rm -rf /"))
        #expect(!isAllowedDomain("user/501"))
        #expect(!isAllowedEntryID("../x"))
        #expect(!isAllowedEntryID(".hidden"))
    }

    @Test func removesIntoTheRootStoreAndRestores() throws {
        let system = try sandbox()
        guard case let .done(entry) = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("not removed"); return
        }
        #expect(!system.fileExists(atPath: plist))
        let stored = entry.storedPath(in: systemRemovedFolder)
        #expect(system.fileExists(atPath: stored))
        #expect(!system.fileExists(atPath: removedFolder(home: "/Users/me")))   // nothing in the user's folder
        #expect(system.launchctlCommands == [["bootout", "system/com.example.helper"]])

        // The note was written by root, with the plist's hash.
        let listed = RemovedItem.list(on: system)
        #expect(listed.map(\.id) == [entry.id])
        #expect(listed.first?.sha256?.count == 64)
        #expect(listed.first?.needsAdmin == true)

        #expect(try #require(listed.first).restore(on: system) == .done)
        #expect(system.contents(atPath: plist) == Data("<plist/>".utf8))
        #expect(!system.fileExists(atPath: "\(systemRemovedFolder)/\(entry.id)"))
        #expect(system.launchctlCommands.last == ["bootstrap", "system", system.real(plist)])
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    @Test func aSwitchedOffDaemonComesBackWithoutLoading() throws {
        let system = try sandbox()
        guard case .done = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("not removed"); return
        }
        system.domains["system"] = "system = {\n\tdisabled services = {\n\t\t\"com.example.helper\" => disabled\n\t}\n}\n"
        #expect(try #require(RemovedItem.list(on: system).first).restore(on: system) == .backAndStillOff)
        #expect(system.contents(atPath: plist) == Data("<plist/>".utf8))
        #expect(!system.launchctlCommands.contains { $0.first == "bootstrap" })
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    @Test func aTamperedPlistIsNotPutBack() throws {
        let system = try sandbox()
        guard case .done = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now),
              let entry = RemovedItem.list(on: system).first else { Issue.record("not removed"); return }
        try Data("<plist>evil</plist>".utf8).write(to: URL(fileURLWithPath: system.real(entry.storedPath(in: systemRemovedFolder))))
        guard case let .failed(message) = entry.restore(on: system) else { Issue.record("expected a refusal"); return }
        #expect(message.contains("changed since it was removed"))
        #expect(!system.fileExists(atPath: plist))
    }

    @Test func aStoredFileNotOwnedByRootIsNotPutBack() throws {
        let system = try sandbox()
        guard case .done = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now),
              let entry = RemovedItem.list(on: system).first else { Issue.record("not removed"); return }
        system.storedOwner = "501"
        guard case let .failed(message) = entry.restore(on: system) else { Issue.record("expected a refusal"); return }
        #expect(message.contains("Not owned by root"))
        #expect(!system.fileExists(atPath: plist))
    }

    @Test func aNoteInTheUsersFolderClaimingRootIsIgnored() throws {
        let system = try sandbox()
        let folder = removedFolder(home: "/Users/me")
        let forged = RemovedItem(id: "forged", label: "x", title: "x", originalPath: "/Library/LaunchDaemons/evil.plist",
                                 domain: "system", removedAt: now, needsAdmin: true,
                                 sha256: String(repeating: "a", count: 64))
        try system.createDirectory(atPath: "\(folder)/forged")
        try system.writeFile(try RemovedItem.encoder.encode(forged), atPath: "\(folder)/forged/\(RemovedItem.noteName)")
        try system.writeFile(Data("evil".utf8), atPath: "\(folder)/forged/evil.plist")
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    @Test func anEntryWithAnOddPathOrDomainIsRefusedBeforeAnyPrompt() throws {
        let system = try sandbox()
        let odd = RemovedItem(id: "odd", label: "x", title: "x", originalPath: "/etc/sudoers", domain: "system",
                              removedAt: now, needsAdmin: true, sha256: String(repeating: "a", count: 64))
        try system.createDirectory(atPath: "\(systemRemovedFolder)/odd")
        try system.writeFile(Data("x".utf8), atPath: "\(systemRemovedFolder)/odd/sudoers")
        guard case .failed = odd.restore(on: system) else { Issue.record("expected a refusal"); return }
        #expect(system.contents(atPath: "/etc/sudoers") == nil)
    }

    @Test func aCancelledPromptChangesNothing() throws {
        let system = try sandbox()
        system.cancelNextPrompt = true
        #expect(try daemon().removalPlan(userID: 501).get().perform(on: system, now: now) == .cancelled)
        #expect(system.fileExists(atPath: plist))
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    @Test func neverOverwritesAtTheOldPath() throws {
        let system = try sandbox()
        guard case .done = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now),
              let entry = RemovedItem.list(on: system).first else { Issue.record("not removed"); return }
        try Data("new copy".utf8).write(to: URL(fileURLWithPath: system.real(plist)))
        guard case .failed = entry.restore(on: system) else { Issue.record("expected a refusal"); return }
        #expect(system.contents(atPath: plist) == Data("new copy".utf8))
        #expect(RemovedItem.list(on: system).map(\.id) == [entry.id])
    }

    @Test func refusesALinkPlantedAtThePlist() throws {
        let system = try SandboxSystem()
        try FileManager.default.createSymbolicLink(atPath: system.real(plist), withDestinationPath: "/etc/hosts")
        // The inventory would have seen the link; even if it didn't, root refuses.
        guard case .failed = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("expected a refusal"); return
        }
        #expect(system.destinationOfSymbolicLink(atPath: plist) == "/etc/hosts")
    }
}

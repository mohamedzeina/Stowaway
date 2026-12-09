import Foundation
import Testing
@testable import StowawayCore

/// SW-43: removing and restoring items in `/Library`, behind the
/// administrator prompt. The fake stands in for root; the scripts themselves
/// run through a real `sh` in a temporary folder.
@Suite struct SystemWideRemovalTests {
    private let plist = "/Library/LaunchDaemons/com.example.helper.plist"
    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    private func daemon(runState: RunState? = .running(pid: 4)) -> BackgroundItem {
        var item = BackgroundItem(id: "d", name: "com.example.helper", kind: .daemon, isLegacy: true, uids: [0],
                                  job: LaunchdJob(path: plist, domain: .daemon, label: "com.example.helper"), plistPath: plist)
        item.runState = runState
        return item
    }

    /// A fake whose administrator prompt moves files as the script says.
    private func system() throws -> FakeSystem {
        let system = FakeSystem()
        try system.addPlist(plist, ["Label": "com.example.helper"])
        system.onAdministrator = { fake, script in
            for line in script.split(separator: "\n") where line.hasPrefix("/bin/mv ") {
                let paths = line.dropFirst("/bin/mv ".count).components(separatedBy: "' '")
                let from = paths[0].trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                let to = paths[1].components(separatedBy: "' ||")[0].trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                try fake.moveItem(atPath: from, toPath: to)
            }
        }
        return system
    }

    @Test func aDaemonPlanNeedsTheAdministrator() throws {
        let plan = try daemon().removalPlan(userID: 501).get()
        #expect(plan.needsAdmin)
        #expect(plan.domain == "system")
        #expect(plan.stopStep?.arguments == ["bootout", "system/com.example.helper"])
        #expect(plan.explanation.contains("administrator password"))
        var agent = BackgroundItem(id: "g", name: "org.example.all", kind: .agent, isLegacy: true,
                                   job: LaunchdJob(path: "/Library/LaunchAgents/org.example.all.plist", domain: .globalAgent,
                                                   label: "org.example.all"), plistPath: "/Library/LaunchAgents/org.example.all.plist")
        agent.runState = .running(pid: 2)
        let allUsers = try agent.removalPlan(userID: 501).get()
        #expect(allUsers.needsAdmin)
        #expect(allUsers.domain == "gui/501")   // it runs in each user's own domain
    }

    @Test func removesBehindOnePromptAndRestoresBehindAnother() throws {
        let system = try system()
        guard case let .done(entry) = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("not removed"); return
        }
        #expect(system.adminScriptsRun.count == 1)
        #expect(system.launchctlCommands.isEmpty)   // everything ran as root
        #expect(!system.fileExists(atPath: plist))
        #expect(entry.needsAdmin == true)
        #expect(RemovedItem.list(on: system).map(\.id) == [entry.id])

        #expect(entry.restore(on: system) == .done)
        #expect(system.adminScriptsRun.count == 2)
        #expect(system.fileExists(atPath: plist))
        #expect(RemovedItem.list(on: system).isEmpty)
    }

    @Test func aCancelledPromptLeavesNothingBehind() throws {
        let system = try system()
        system.setAdminResult(.failure(.failed("/usr/bin/osascript", status: 1, message: "User canceled. (-128)")))
        #expect(try daemon().removalPlan(userID: 501).get().perform(on: system, now: now) == .cancelled)
        #expect(system.fileExists(atPath: plist))
        #expect(RemovedItem.list(on: system).isEmpty)
        #expect((try? system.contentsOfDirectory(atPath: removedFolder(home: "/Users/me"))) ?? [] == [])   // no stray note
    }

    @Test func aFailedScriptSaysNothingMoved() throws {
        let system = try system()
        system.setAdminResult(.failure(.failed("/usr/bin/osascript", status: 1, message: "Operation not permitted")))
        guard case let .failed(message) = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("expected a failure"); return
        }
        #expect(message.contains("Nothing was moved"))
    }

    @Test func aCancelledRestoreChangesNothing() throws {
        let system = try system()
        guard case let .done(entry) = try daemon().removalPlan(userID: 501).get().perform(on: system, now: now) else {
            Issue.record("not removed"); return
        }
        system.setAdminResult(.failure(.failed("/usr/bin/osascript", status: 1, message: "User canceled. (-128)")))
        #expect(entry.restore(on: system) == .cancelled)
        #expect(RemovedItem.list(on: system).map(\.id) == [entry.id])
    }

    @Test func oldNotesWithoutTheFlagRestoreAsTheUser() throws {
        let json = #"{"id":"x","label":"l","title":"t","originalPath":"/Users/me/Library/LaunchAgents/l.plist","domain":"gui/501","removedAt":"2026-12-09T12:00:00Z"}"#
        let entry = try RemovedItem.decoder.decode(RemovedItem.self, from: Data(json.utf8))
        #expect(entry.needsAdmin == nil)
    }

    // MARK: The scripts, in a real shell

    private func run(_ script: String, in folder: URL) throws -> (status: Int32, log: [String]) {
        let log = folder.appendingPathComponent("launchctl.log").path
        let stub = folder.appendingPathComponent("launchctl").path
        try """
            #!/bin/sh
            echo "$*" >> \(shellQuoted(log))
            if [ "$1" = bootout ]; then echo "Boot-out failed: 3: No such process"; exit 3; fi
            exit 0
            """.write(toFile: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub)
        let local = script.replacingOccurrences(of: "/bin/launchctl", with: stub)
            .replacingOccurrences(of: "/usr/sbin/chown", with: "/usr/bin/true")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", local]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let lines = ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        return (process.terminationStatus, lines)
    }

    @Test func theRemovalAndRestoreScriptsMoveFilesAndNeverOverwrite() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stowaway-sw43-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let daemons = root.appendingPathComponent("LaunchDaemons"), entry = root.appendingPathComponent("entry")
        try FileManager.default.createDirectory(at: daemons, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: true)
        let original = daemons.appendingPathComponent("com.example.it's.plist").path
        let stored = entry.appendingPathComponent("com.example.it's.plist").path
        try Data("plist".utf8).write(to: URL(fileURLWithPath: original))

        var item = daemon()
        item.job = LaunchdJob(path: original, domain: .daemon, label: "com.example.it's")
        item.plistPath = original
        let plan = try item.removalPlan(userID: 501).get()
        let removal = try run(plan.adminScript(storedPath: stored), in: root)
        #expect(removal.status == 0)   // "No such process" from bootout is fine
        #expect(removal.log == ["bootout system/com.example.it's"])
        #expect(!FileManager.default.fileExists(atPath: original))
        #expect(FileManager.default.fileExists(atPath: stored))

        let removed = RemovedItem(id: "entry", label: "com.example.it's", title: "t", originalPath: original,
                                  domain: "system", removedAt: now, needsAdmin: true)
        // Something new at the old path: the restore refuses and moves nothing.
        try Data("new".utf8).write(to: URL(fileURLWithPath: original))
        #expect(try run(removed.restoreScript(stored: stored), in: root).status == 1)
        #expect(FileManager.default.contents(atPath: original) == Data("new".utf8))
        #expect(FileManager.default.fileExists(atPath: stored))

        try FileManager.default.removeItem(atPath: original)
        let restore = try run(removed.restoreScript(stored: stored), in: root)
        #expect(restore.status == 0)
        #expect(restore.log.last == "bootstrap system \(original)")
        #expect(FileManager.default.contents(atPath: original) == Data("plist".utf8))
        let mode = try FileManager.default.attributesOfItem(atPath: original)[.posixPermissions] as? Int
        #expect(mode == 0o644)
    }

    @Test func aRemovalScriptRefusesToOverwriteTheEntry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stowaway-sw43-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let original = root.appendingPathComponent("a.plist").path, stored = root.appendingPathComponent("b.plist").path
        try Data("a".utf8).write(to: URL(fileURLWithPath: original))
        try Data("b".utf8).write(to: URL(fileURLWithPath: stored))
        var item = daemon(runState: .notLoaded)
        item.job = LaunchdJob(path: original, domain: .daemon, label: "x")
        item.plistPath = original
        #expect(try run(try item.removalPlan(userID: 501).get().adminScript(storedPath: stored), in: root).status == 1)
        #expect(FileManager.default.contents(atPath: stored) == Data("b".utf8))
        #expect(FileManager.default.fileExists(atPath: original))
    }
}

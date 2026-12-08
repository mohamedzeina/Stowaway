import Foundation
import Testing
@testable import StowawayCore

/// SW-41: switching a launchd job off and on, against the fake only.
@Suite struct SwitchingTests {
    private func agent(_ label: String = "org.example.sync", runState: RunState? = .running(pid: 9),
                       plist: String = "/Users/me/Library/LaunchAgents/org.example.sync.plist") -> BackgroundItem {
        var item = BackgroundItem(id: label, name: label, kind: .agent, isLegacy: true, uids: [501],
                                  job: LaunchdJob(path: plist, domain: .userAgent, label: label), plistPath: plist)
        item.runState = runState
        return item
    }

    private func daemon(_ label: String = "com.example.helper") -> BackgroundItem {
        let plist = "/Library/LaunchDaemons/\(label).plist"
        var item = BackgroundItem(id: label, name: label, kind: .daemon, isLegacy: true, uids: [0],
                                  job: LaunchdJob(path: plist, domain: .daemon, label: label), plistPath: plist)
        item.runState = .running(pid: 4)
        return item
    }

    @Test func switchingAnAgentOffBootsItOutAndDisablesIt() throws {
        let plan = try agent().switchPlan(.off, userID: 501).get()
        #expect(plan.domain == "gui/501")
        #expect(!plan.needsAdmin)
        #expect(plan.steps.map(\.arguments) == [["bootout", "gui/501/org.example.sync"], ["disable", "gui/501/org.example.sync"]])
        #expect(plan.explanation.contains("Nothing is deleted"))
        #expect(plan.explanation.contains("System Settings keeps showing"))
        #expect(!plan.explanation.contains("password"))
    }

    @Test func anAgentThatIsNotLoadedIsOnlyDisabled() throws {
        let plan = try agent(runState: .notLoaded).switchPlan(.off, userID: 501).get()
        #expect(plan.steps.map(\.arguments) == [["disable", "gui/501/org.example.sync"]])
    }

    @Test func switchingOnEnablesAndLoadsItAgain() throws {
        let plan = try agent(runState: .notLoaded).switchPlan(.on, userID: 501).get()
        #expect(plan.steps.map(\.arguments) == [["enable", "gui/501/org.example.sync"],
                                                ["bootstrap", "gui/501", "/Users/me/Library/LaunchAgents/org.example.sync.plist"]])
        // Already loaded: enabling is enough.
        let loaded = try agent(runState: .notRunning(lastExitStatus: 0)).switchPlan(.on, userID: 501).get()
        #expect(loaded.steps.map(\.arguments) == [["enable", "gui/501/org.example.sync"]])
    }

    @Test func aDaemonNeedsTheAdministratorPassword() throws {
        let plan = try daemon().switchPlan(.off, userID: 501).get()
        #expect(plan.domain == "system")
        #expect(plan.needsAdmin)
        #expect(plan.steps.map(\.arguments) == [["bootout", "system/com.example.helper"], ["disable", "system/com.example.helper"]])
        #expect(plan.explanation.contains("administrator password"))
    }

    @Test func refusesWhatItShouldNotTouch() {
        var apple = agent("com.apple.something")
        #expect(apple.switchPlan(.off, userID: 501) == .failure(.apple))
        apple = agent()
        apple.signature = Signature(kind: .apple)
        #expect(apple.switchPlan(.off, userID: 501) == .failure(.apple))
        let app = BackgroundItem(id: "a", name: "Lantern", kind: .app, isLegacy: false)
        #expect(app.switchPlan(.off, userID: 501) == .failure(.notALaunchdJob))
        var gone = agent(runState: .notLoaded)
        gone.missingFiles = [MissingFile(.plist, gone.plistPath!)]
        #expect(gone.switchPlan(.on, userID: 501) == .failure(.plistGone))
        #expect(SwitchRefusal.apple.description.contains("macOS"))
    }

    @Test func performsAnAgentsStepsAsTheUser() throws {
        let system = FakeSystem()
        let plan = try agent().switchPlan(.off, userID: 501).get()
        #expect(plan.perform(on: system) == .done)
        #expect(system.launchctlCommands == plan.steps.map(\.arguments))
        #expect(system.adminScriptsRun.isEmpty)
    }

    @Test func aJobThatWasAlreadyGoneStillSwitchesOff() throws {
        let system = FakeSystem()
        system.failLaunchctl("bootout", with: "Boot-out failed: 3: No such process")
        #expect(try agent().switchPlan(.off, userID: 501).get().perform(on: system) == .done)
        #expect(system.launchctlCommands.count == 2)
    }

    @Test func anyOtherFailureStopsAndSaysWhy() throws {
        let system = FakeSystem()
        system.failLaunchctl("bootout", with: "Operation not permitted")
        let outcome = try agent().switchPlan(.off, userID: 501).get().perform(on: system)
        guard case let .failed(message) = outcome else { Issue.record("expected a failure"); return }
        #expect(message.contains("Operation not permitted"))
        #expect(system.launchctlCommands.count == 1)   // didn't go on to disable it
    }

    @Test func aDaemonRunsBehindOnePasswordPrompt() throws {
        let system = FakeSystem()
        let plan = try daemon().switchPlan(.off, userID: 501).get()
        #expect(plan.perform(on: system) == .done)
        #expect(system.launchctlCommands.isEmpty)
        #expect(system.adminScriptsRun == [plan.shellScript])
    }

    @Test func aCancelledPasswordPromptChangesNothing() throws {
        let system = FakeSystem()
        system.setAdminResult(.failure(.failed("/usr/bin/osascript", status: 1, message: "execution error: User canceled. (-128)")))
        #expect(try daemon().switchPlan(.off, userID: 501).get().perform(on: system) == .cancelled)
        system.setAdminResult(.failure(.failed("/usr/bin/osascript", status: 1, message: "launchctl: Operation not permitted")))
        #expect(try daemon().switchPlan(.off, userID: 501).get().perform(on: system) != .done)
    }

    /// The administrator script, run by a real `sh` with a stand-in for
    /// launchctl that fails `bootout` as launchd does for an unloaded job.
    @Test(arguments: [("No such process", 0, ["bootout", "disable"]),
                      ("Operation not permitted", 1, ["bootout"])])
    func theAdministratorScriptToleratesOnlyAlreadyDone(bootoutMessage: String, exitStatus: Int32, ran: [String]) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stowaway-switch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("log").path
        let stub = folder.appendingPathComponent("launchctl").path
        try """
            #!/bin/sh
            echo "$1" >> \(shellQuoted(log))
            if [ "$1" = bootout ]; then echo "Boot-out failed: \(bootoutMessage)"; exit 3; fi
            exit 0
            """.write(toFile: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub)

        let script = try daemon("com.example.it's").switchPlan(.off, userID: 501).get().shellScript
            .replacingOccurrences(of: "/bin/launchctl", with: stub)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == exitStatus)
        let lines = (try String(contentsOfFile: log, encoding: .utf8)).split(separator: "\n").map(String.init)
        #expect(lines == ran)
    }

    @Test func aDisabledOverrideShowsAsSwitchedOff() {
        let domain = LaunchdDomain(services: [:], overrides: ["org.example.sync": false])
        let inventory = Inventory(groups: [ItemGroup(owner: nil, items: [agent(runState: nil)])])
            .readingRunStates(system: nil, user: domain)
        #expect(inventory.items.first?.switchState == .off)
        #expect(inventory.items.first?.runState == .notLoaded)
    }

    @Test func quotesForTheShell() {
        #expect(shellQuoted("plain") == "'plain'")
        #expect(shellQuoted("it's") == "'it'\\''s'")
    }
}

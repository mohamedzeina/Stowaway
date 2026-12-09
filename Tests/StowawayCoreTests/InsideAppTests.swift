import Foundation
import Testing
@testable import StowawayCore

/// SW-45: agents, daemons and login items registered from inside their app.
@Suite struct InsideAppTests {
    private func inside(_ kind: BTMItemType.Kind = .agent, label: String = "org.example.lantern.helper",
                        runState: RunState? = .running(pid: 7)) -> BackgroundItem {
        let number = kind == .daemon ? 16 : kind == .loginItem ? 4 : 8
        let record = BTMRecord(name: "Lantern Helper", identifier: "\(number).\(label)",
                               url: "Contents/Library/LaunchAgents/\(label).plist", parentIdentifier: "2.org.example.lantern")
        var item = BackgroundItem(id: record.identifier!, name: "Lantern Helper", kind: kind, isLegacy: false,
                                  uids: [501], record: record,
                                  plistPath: "/Applications/Lantern.app/Contents/Library/LaunchAgents/\(label).plist",
                                  ownerIdentifier: "2.org.example.lantern")
        item.runState = runState
        return item
    }

    private let lantern = ItemOwner(identifier: "2.org.example.lantern", name: "Lantern", kind: .app,
                                    appPath: "/Applications/Lantern.app")

    @Test func anAgentInsideItsAppIsRecognized() {
        #expect(inside().isInsideApp)
        #expect(inside(.loginItem).isInsideApp)
        #expect(inside(.daemon).isInsideApp)
        // Legacy plists, apps and plug-ins aren't.
        var legacy = inside()
        legacy.isLegacy = true
        legacy.job = LaunchdJob(path: "/Users/me/Library/LaunchAgents/a.plist", domain: .userAgent, label: "a")
        #expect(!legacy.isInsideApp)
        #expect(!BackgroundItem(id: "a", name: "Lantern", kind: .app, isLegacy: false).isInsideApp)
        #expect(!BackgroundItem(id: "p", name: "Preview", kind: .quickLook, isLegacy: false).isInsideApp)
    }

    @Test func switchingOffUsesTheLabelFromItsIdentifier() throws {
        let plan = try inside().switchPlan(.off, userID: 501).get()
        #expect(plan.isInsideApp)
        #expect(!plan.needsAdmin)
        #expect(plan.steps.map(\.arguments) == [["bootout", "gui/501/org.example.lantern.helper"],
                                                ["disable", "gui/501/org.example.lantern.helper"]])
        let notLoaded = try inside(runState: .notLoaded).switchPlan(.off, userID: 501).get()
        #expect(notLoaded.steps.map(\.arguments) == [["disable", "gui/501/org.example.lantern.helper"]])
    }

    @Test func switchingOnOnlyEnablesIt() throws {
        let plan = try inside(runState: .notLoaded).switchPlan(.on, userID: 501).get()
        #expect(plan.steps.map(\.arguments) == [["enable", "gui/501/org.example.lantern.helper"]])
        #expect(plan.explanation.contains("its app loads it"))
    }

    @Test func aDaemonInsideItsAppNeedsThePassword() throws {
        let plan = try inside(.daemon).switchPlan(.off, userID: 501).get()
        #expect(plan.domain == "system")
        #expect(plan.needsAdmin)
        #expect(plan.steps.first?.arguments == ["bootout", "system/org.example.lantern.helper"])
    }

    @Test func applesOwnAreStillRefused() {
        #expect(inside(label: "com.apple.something").switchPlan(.off, userID: 501) == .failure(.apple))
        #expect(inside(label: "com.apple.something").removalPlan(userID: 501) == .failure(.apple))
    }

    @Test func removingIsRefusedWithTheReason() {
        #expect(inside().removalPlan(userID: 501) == .failure(.insideApp))
        #expect(RemovalRefusal.insideApp.description.contains("remove the app"))
        let app = BackgroundItem(id: "a", name: "Lantern", kind: .app, isLegacy: false)
        #expect(app.removalPlan(userID: 501) == .failure(.opensAtLogin))
        #expect(app.switchPlan(.off, userID: 501) == .failure(.opensAtLogin))
    }

    @Test func theNoteNamesTheApp() throws {
        let note = try #require(inside().appNote(owner: lantern))
        #expect(note.text.contains("part of Lantern"))
        #expect(note.text.contains("remove Lantern"))
        #expect(note.action == .revealApp("/Applications/Lantern.app"))
        // Once the app is gone, the left-behind warning speaks for it.
        var leftBehind = inside()
        leftBehind.missingFiles = [MissingFile(.app, "/Applications/Lantern.app")]
        #expect(leftBehind.appNote(owner: lantern) == nil)
    }

    @Test func theNoteCopesWithNoOwner() throws {
        let note = try #require(inside().appNote(owner: nil))
        #expect(note.text.contains("its app"))
        #expect(note.action == nil)
    }

    @Test func anAppAtLoginPointsAtSettings() {
        let app = BackgroundItem(id: "a", name: "Lantern", kind: .app, isLegacy: false)
        #expect(app.appNote(owner: lantern)?.action == .openLoginItemsSettings)
        // Legacy plists and Apple's own get no note.
        #expect(inside(label: "com.apple.something").appNote(owner: nil) == nil)
        var legacy = inside()
        legacy.isLegacy = true
        legacy.job = LaunchdJob(path: "/Users/me/Library/LaunchAgents/a.plist", domain: .userAgent, label: "a")
        #expect(legacy.appNote(owner: lantern) == nil)
    }
}

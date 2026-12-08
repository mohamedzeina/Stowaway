import Foundation
import Testing
@testable import StowawayCore

/// SW-33: the actions that change nothing.
@Suite struct ItemActionsTests {
    private func item(plist: String? = nil, bundle: String? = nil, program: String? = nil, label: String? = nil,
                      missing: [MissingFile] = []) -> BackgroundItem {
        var item = BackgroundItem(id: "x", name: "x", kind: .agent, isLegacy: plist != nil, uids: [501])
        item.plistPath = plist
        item.bundlePath = bundle
        item.executablePath = program
        if let label {
            item.job = LaunchdJob(path: plist ?? "/tmp/x.plist", domain: .userAgent, label: label)
        }
        item.missingFiles = missing
        return item
    }

    @Test func aLegacyAgentRevealsItsPlistAndCopiesEverything() {
        let actions = item(plist: "/Users/me/Library/LaunchAgents/org.example.a.plist", program: "/usr/local/bin/a",
                           label: "org.example.a").actions
        #expect(actions.revealPath == "/Users/me/Library/LaunchAgents/org.example.a.plist")
        #expect(actions.copyables == [.init("Copy Plist Path", "/Users/me/Library/LaunchAgents/org.example.a.plist"),
                                      .init("Copy Program Path", "/usr/local/bin/a"),
                                      .init("Copy Label", "org.example.a")])
    }

    @Test func aLoginItemRevealsItsBundle() {
        let actions = item(bundle: "/Applications/Lantern.app").actions
        #expect(actions.revealPath == "/Applications/Lantern.app")
        #expect(actions.copyables.map(\.title) == ["Copy Bundle Path"])
    }

    @Test func aMissingPlistFallsBackToTheProgram() {
        let actions = item(plist: "/Library/LaunchDaemons/a.plist", program: "/usr/local/bin/a",
                           missing: [MissingFile(.plist, "/Library/LaunchDaemons/a.plist")]).actions
        #expect(actions.revealPath == "/usr/local/bin/a")
        #expect(actions.copyables.count == 2)   // a gone path can still be copied
    }

    @Test func filesInsideAMissingAppAreGoneToo() {
        let actions = item(bundle: "/Applications/Old.app/Contents/Library/LoginItems/Helper.app",
                           program: "/Applications/Old.app/Contents/Library/LoginItems/Helper.app/Contents/MacOS/Helper",
                           missing: [MissingFile(.app, "/Applications/Old.app")]).actions
        #expect(actions.revealPath == nil)
        // A sibling whose name merely starts the same isn't inside it.
        #expect(item(program: "/Applications/Older.app/x", missing: [MissingFile(.app, "/Applications/Old.app")])
            .actions.revealPath == "/Applications/Older.app/x")
    }

    @Test func theSamePathIsOfferedOnce() {
        let actions = item(bundle: "/Applications/A.app", program: "/Applications/A.app").actions
        #expect(actions.copyables.map(\.title) == ["Copy Bundle Path"])
    }

    @Test func nothingToRevealOrCopy() {
        let actions = item().actions
        #expect(actions.revealPath == nil)
        #expect(actions.copyables.isEmpty)
    }

    @Test func theSettingsLinkOpensLoginItems() {
        #expect(ItemActions.loginItemsSettingsURL.scheme == "x-apple.systempreferences")
        #expect(ItemActions.loginItemsSettingsURL.absoluteString.hasSuffix("com.apple.LoginItems-Settings.extension"))
    }
}

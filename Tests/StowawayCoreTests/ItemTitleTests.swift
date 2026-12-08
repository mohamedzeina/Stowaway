import Testing
@testable import StowawayCore

/// SW-37: names for people.
@Suite struct ItemTitleTests {
    @Test(arguments: [
        ("com.windscribe.helper.macos", "Windscribe Helper"),
        ("com.cloudflare.1dot1dot1dot1.macos.warp.daemon", "Warp Daemon"),
        ("com.teamviewer.UninstallerHelper", "Uninstaller Helper"),
        ("com.teamviewer.Helper", "Teamviewer Helper"),
        ("com.ea.app.backgroundAgent", "Background Agent"),
        ("pro.usage.mac.Helper.Updater", "Helper Updater"),
        ("org.xquartz.privileged_startx", "Privileged Startx"),
        ("homebrew.mxcl.redis", "Redis"),
        ("com.example.XPCHelper", "Example XPC Helper"), ("com.example.PDFRenderer", "PDF Renderer"),
        ("com.example.daemon", "Example Daemon"),
    ])
    func labelsBecomeNames(label: String, title: String) {
        #expect(BackgroundItem.humanized(label: label) == title)
    }

    @Test func aBareDomainAndGenericWordStaysUnchanged() {
        #expect(BackgroundItem.humanized(label: "com.helper") == "Helper")
    }

    @Test func namesThatAreNotLabelsAreKept() {
        #expect(BackgroundItem.humanized(label: "Lantern Notes") == nil)
        #expect(BackgroundItem.humanized(label: "Steam") == nil)
        #expect(BackgroundItem.humanized(label: "/usr/local/bin/x.y") == nil)
        #expect(BackgroundItem.humanized(label: "macos.app") == nil)
        let item = BackgroundItem(id: "a", name: "Lantern Notes", kind: .app, isLegacy: false)
        #expect(item.title == "Lantern Notes")
    }

    @Test func aKnownItemUsesItsName() throws {
        var item = BackgroundItem(id: "z", name: "us.zoom.updater", kind: .agent, isLegacy: true)
        let known = try #require(KnownItems.bundled.items.first { $0.id == "zoom-updater" })
        item.known = KnownMatch(item: known, signerMatches: true)
        #expect(item.title == known.name)
    }
}

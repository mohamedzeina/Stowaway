import Foundation
import Testing
@testable import StowawayCore

@Suite struct AppCatalogTests {
    private let zoom = AppInfo(path: "/Applications/zoom.us.app", bundleIdentifier: "us.zoom.xos", name: "Zoom")
    private let docker = AppInfo(path: "/Applications/Docker.app", bundleIdentifier: "com.docker.docker", name: "Docker")
    private let chrome = AppInfo(path: "/Applications/Google Chrome.app", bundleIdentifier: "com.google.Chrome", name: "Google Chrome")
    private let drive = AppInfo(path: "/Applications/Google Drive.app", bundleIdentifier: "com.google.drivefs", name: "Google Drive")
    private let usage = AppInfo(path: "/Applications/Usage.app", bundleIdentifier: "pro.usage.mac", name: "Usage")
    private let lantern = AppInfo(path: "/Applications/Lantern Notes.app", bundleIdentifier: "com.example.lanternnotes", name: "Lantern")

    private var catalog: AppCatalog { AppCatalog(installed: [zoom, docker, chrome, drive, usage, lantern]) }

    // MARK: Guessing

    @Test func findsTheOutermostApp() {
        #expect(outermostApp(in: "/Applications/zoom.us.app/Contents/Library/LaunchAgents/ZoomUpdater.app/Contents/MacOS/ZoomUpdater")
            == "/Applications/zoom.us.app")
        #expect(outermostApp(in: "/Applications/Docker.app") == "/Applications/Docker.app")
        #expect(outermostApp(in: "/Library/PrivilegedHelperTools/com.docker.vmnetd") == nil)
        #expect(outermostApp(in: "/opt/apps/not.application/bin/x") == nil)
    }

    @Test func aProgramInsideAnInstalledApp() throws {
        let (app, guess) = try #require(catalog.guessOwner(
            executable: "/Applications/zoom.us.app/Contents/Library/LaunchAgents/ZoomUpdater.app/Contents/MacOS/ZoomUpdater",
            label: "something.else.entirely"))
        #expect(app == zoom)
        #expect(guess == .programInsideApp)
    }

    @Test func aLabelLikeOneAppsBundleIdentifier() throws {
        let (app, guess) = try #require(catalog.guessOwner(executable: "/Library/PrivilegedHelperTools/com.docker.vmnetd", label: "com.docker.vmnetd"))
        #expect(app == docker)
        #expect(guess == .labelMatchesApp)
        #expect(catalog.guessOwner(executable: nil, label: "US.ZOOM.ZoomDaemon")?.0 == zoom)
    }

    @Test func aHelperAppOutsideTheApplicationsFolderFallsBackToTheLabel() {
        // Usage keeps its helper in Application Support; the helper isn't the owner.
        let guess = catalog.guessOwner(
            executable: "/Users/me/Library/Application Support/Usage/Usage Helper.app/Contents/MacOS/Usage Helper",
            label: "pro.usage.mac.Helper")
        #expect(guess?.0 == usage)
        #expect(guess?.1 == .labelMatchesApp)
    }

    @Test func noGuessWhenItIsntClear() {
        // Several Google apps share com.google: don't pick one.
        #expect(catalog.guessOwner(executable: nil, label: "com.google.GoogleUpdater.wake") == nil)
        // One part in common isn't enough.
        #expect(catalog.guessOwner(executable: nil, label: "com.valvesoftware.steamclean") == nil)
        #expect(catalog.guessOwner(executable: nil, label: "homebrew.mxcl.redis") == nil)
        #expect(catalog.guessOwner(executable: nil, label: nil) == nil)
        #expect(AppCatalog.none.guessOwner(executable: "/Applications/zoom.us.app/Contents/MacOS/zoom.us", label: "us.zoom.x") == nil)
    }

    @Test func aLongerMatchWins() {
        let helper = AppInfo(path: "/Applications/Google Updater.app", bundleIdentifier: "com.google.GoogleUpdater", name: "Google Updater")
        let catalog = AppCatalog(installed: [chrome, drive, helper])
        #expect(catalog.guessOwner(executable: nil, label: "com.google.GoogleUpdater.wake")?.0 == helper)
    }

    // MARK: In the merge

    @Test func ownersGetTheNameFinderShows() throws {
        let dump = BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt"))
        let weather = AppInfo(path: "/System/Applications/Weather.app", bundleIdentifier: "com.apple.weather", name: "Weather")
        let apps = AppCatalog(installed: [lantern, weather])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan(), apps: apps)
        let owners = inventory.groups.compactMap(\.owner)
        #expect(owners.first { $0.identifier == "2.com.example.lanternnotes" }?.name == "Lantern")
        // A parent the dump doesn't list, found by its bundle identifier.
        let placeholder = try #require(owners.first { $0.identifier == "2.com.apple.weather" })
        #expect(placeholder.name == "Weather")
        #expect(placeholder.appPath == "/System/Applications/Weather.app")
        // Developers keep their names.
        #expect(owners.contains { $0.name == "Harbor Labs Inc." })
    }

    @Test func anAppThatOpensAtLoginIsNamedLikeTheApp() {
        let record = BTMRecord(name: "zoom.us", type: BTMItemType(name: "app", rawValue: 0x2),
                               disposition: BTMDisposition(names: [], rawValue: 0xb), identifier: "2.us.zoom.xos",
                               url: "/Applications/zoom.us.app")
        let inventory = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [record])]),
                                        scan: LaunchdScan(), apps: catalog)
        #expect(inventory.items.map(\.name) == ["Zoom"])
        #expect(inventory.groups.map { $0.owner?.name } == ["Zoom"])
    }

    @Test func aMissingAppKeepsItsRecordedPath() {
        // Steam's login item pointed into the Trash; another copy is elsewhere.
        let record = BTMRecord(name: "Steam", type: BTMItemType(name: "app", rawValue: 0x2),
                               disposition: BTMDisposition(names: [], rawValue: 0xb), identifier: "2.com.valvesoftware.steam",
                               url: "/Users/me/.Trash/Steam.app", bundleIdentifier: "com.valvesoftware.steam")
        let copy = AppInfo(path: "/Volumes/Games/Steam.app", bundleIdentifier: "com.valvesoftware.steam", name: "Steam")
        let inventory = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [record])]),
                                        scan: LaunchdScan(), apps: AppCatalog(withBundleIdentifier: { $0 == copy.bundleIdentifier ? copy : nil }))
        #expect(inventory.groups[0].owner?.appPath == "/Users/me/.Trash/Steam.app")
    }

    @Test func guessedOwnersJoinTheAppsGroup() throws {
        let dump = BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt"))
        let extra = LaunchdJob(path: "/Library/LaunchAgents/com.example.lanternnotes.updater.plist", domain: .globalAgent,
                               label: "com.example.lanternnotes.updater", executable: "/Applications/Lantern Notes.app/Contents/Updater")
        let unknown = LaunchdJob(path: "/Library/LaunchAgents/org.nobody.thing.plist", domain: .globalAgent, label: "org.nobody.thing")
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan(jobs: [extra, unknown]), apps: catalog)

        let lanternGroup = try #require(inventory.groups.first { $0.owner?.identifier == "2.com.example.lanternnotes" })
        #expect(lanternGroup.items.count == 5)
        let updater = try #require(lanternGroup.items.first { $0.name == "com.example.lanternnotes.updater" })
        #expect(updater.ownerGuess == .programInsideApp)
        #expect(lanternGroup.items.filter { $0.ownerGuess == nil }.count == 4)
        #expect(inventory.groups.last?.owner == nil)
        #expect(inventory.groups.last?.items.map(\.name) == ["org.nobody.thing"])
    }

    @Test func withoutTheDumpOwnersAreGuessed() throws {
        let jobs = [
            LaunchdJob(path: "/Library/LaunchDaemons/com.docker.vmnetd.plist", domain: .daemon, label: "com.docker.vmnetd",
                       executable: "/Library/PrivilegedHelperTools/com.docker.vmnetd"),
            LaunchdJob(path: "/Library/LaunchAgents/us.zoom.updater.plist", domain: .globalAgent, label: "us.zoom.updater",
                       executable: "/Applications/zoom.us.app/Contents/Library/LaunchAgents/ZoomUpdater.app/Contents/MacOS/ZoomUpdater"),
        ]
        let inventory = Inventory.merge(dump: nil, scan: LaunchdScan(jobs: jobs), apps: catalog)
        #expect(inventory.groups.map { $0.owner?.name } == ["Docker", "Zoom"])
        #expect(inventory.groups[0].owner?.identifier == "2.com.docker.docker")
        #expect(inventory.groups[0].owner?.appPath == "/Applications/Docker.app")
        #expect(inventory.groups[0].owner?.record == nil)
        #expect(inventory.items.map(\.ownerGuess) == [.labelMatchesApp, .programInsideApp])

        let report = ListReport(inventory)
        #expect(report.text().contains("\nDocker (app, guessed)\n"))
        #expect(report.groups[1].items[0].ownerGuess == "program inside the app")
    }

    // MARK: Through the System protocol

    @Test func readUsesTheSystemsApps() throws {
        let system = FakeSystem()
        try system.addPlist("/Library/LaunchDaemons/com.docker.vmnetd.plist", ["Label": "com.docker.vmnetd"])
        system.addApp("/Applications/Docker.app", bundleIdentifier: "com.docker.docker", name: "Docker")
        system.addApp("/Users/me/Projects/Thing.app", bundleIdentifier: "com.docker.thing", name: "Thing", installed: false)
        let inventory = Inventory.read(from: system, includingDump: false)
        // Only installed apps are guessed from; com.docker.thing would tie otherwise.
        #expect(inventory.groups.map { $0.owner?.name } == ["Docker"])
    }

    @Test func liveSystemReadsAnApp() throws {
        let finder = try #require(LiveSystem().appInfo(atPath: "/System/Library/CoreServices/Finder.app"))
        #expect(finder.bundleIdentifier == "com.apple.finder")
        #expect(finder.name == "Finder")
        #expect(LiveSystem().appInfo(atPath: "/System/Library/CoreServices/No Such.app") == nil)
        #expect(LiveSystem().appInfo(atPath: "/bin") == nil)
    }

    @Test func liveSystemListsInstalledApps() {
        let apps = LiveSystem().installedApps()
        // Every Mac has these in /System/Applications.
        #expect(apps.contains { $0.bundleIdentifier == "com.apple.calculator" })
        #expect(apps.allSatisfy { $0.path.hasSuffix(".app") && !$0.name.hasSuffix(".app") })
    }
}

import Foundation
import Testing
@testable import StowawayCore

/// Merging is pure, so these build the launchd jobs in code instead of
/// writing plists to disk.
@Suite struct InventoryTests {
    private func fixtureDump() throws -> BTMDump {
        BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt"))
    }

    /// Jobs to go with the fixture: one matched by path, one by label (the
    /// fixture's home folder is made up), and one the dump doesn't list.
    private let fixtureJobs = [
        LaunchdJob(path: "/Library/LaunchDaemons/com.harborlabs.tunnel.daemon.plist", domain: .daemon,
                   label: "com.harborlabs.tunnel.daemon", executable: "/Applications/Harbor Tunnel.app/Contents/Resources/harbord"),
        LaunchdJob(path: "/Users/me/Library/LaunchAgents/org.example.cachewarmer.plist", domain: .userAgent,
                   label: "org.example.cachewarmer", executable: "/opt/homebrew/opt/cachewarmer/bin/cachewarmer"),
        LaunchdJob(path: "/Library/LaunchAgents/com.example.unlisted.plist", domain: .globalAgent,
                   label: "com.example.unlisted", executable: "/usr/local/bin/unlisted"),
    ]

    private func item(_ id: String, in inventory: Inventory) throws -> BackgroundItem {
        try #require(inventory.items.first { $0.id == id }, "no item \(id)")
    }

    // MARK: The fixture

    @Test func everyRecordThatIsntAnOwnerIsAnItem() throws {
        let inventory = Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan(jobs: fixtureJobs))
        // 14 records, 4 of them apps or developers (two "Unknown Developer"
        // records under different users), plus one job the dump misses.
        #expect(inventory.items.count == 11)
        #expect(!inventory.items.contains { [.app, .developer].contains($0.kind) })
    }

    @Test func groupsByOwnerLikeSystemSettings() throws {
        let inventory = Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan(jobs: fixtureJobs))
        let summary = inventory.groups.map { ($0.owner?.name ?? "-", $0.items.map(\.name)) }
        // Items of the unidentified developer are entries of their own, as in System Settings.
        #expect(summary.map(\.0) == ["backupd", "cachewarmer", "com.apple.weather", "Harbor Labs Inc.", "Lantern Notes", "OldMeet Inc.", "-"])
        #expect(summary[0].1 == ["backupd"])
        #expect(summary[1].1 == ["cachewarmer"])
        #expect(summary[3].1 == ["Harbor Tunnel", "harbor-helper"])
        #expect(summary[4].1 == ["Lantern Preview.appex", "Lantern Sync", "LanternImporter.mdimporter", "LanternLauncher"])
        #expect(summary[6].1 == ["com.example.unlisted"])
        #expect(inventory.groups[0].owner?.kind == .unidentifiedDeveloper)
        #expect(inventory.groups[0].owner?.identifier == "Unknown Developer")
    }

    @Test func describesOwners() throws {
        let inventory = Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan())
        let owners = Dictionary(inventory.groups.compactMap(\.owner).map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })

        let lantern = try #require(owners["2.com.example.lanternnotes"])
        #expect(lantern.kind == .app)
        #expect(lantern.appPath == "/Applications/Lantern Notes.app")
        #expect(lantern.bundleIdentifier == "com.example.lanternnotes")
        #expect(lantern.teamIdentifier == "LANTERN123")

        // No developer name: unsigned software.
        let unknown = try #require(inventory.groups.compactMap(\.owner).first { $0.identifier == "Unknown Developer" })
        #expect(unknown.kind == .unidentifiedDeveloper)

        let harbor = try #require(owners["Harbor Labs Inc."])
        #expect(harbor.kind == .developer)
        #expect(harbor.appPath == nil)

        // Named as a parent but not in the dump: Apple's app, for background app refresh.
        let weather = try #require(owners["2.com.apple.weather"])
        #expect(weather.kind == .app)
        #expect(weather.record == nil)
        #expect(weather.bundleIdentifier == "com.apple.weather")

        let oldMeet = try #require(owners["OldMeet Inc."])
        #expect(oldMeet.kind == .developer)
        #expect(oldMeet.record == nil)
    }

    @Test func matchesPlistsByPathThenByLabel() throws {
        let inventory = Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan(jobs: fixtureJobs))

        let tunnel = try item("16.com.harborlabs.tunnel.daemon", in: inventory)
        #expect(tunnel.source == .both)
        #expect(tunnel.job?.label == "com.harborlabs.tunnel.daemon")
        #expect(tunnel.isLegacy)
        #expect(tunnel.kind == .daemon)
        #expect(tunnel.uids == [-2])

        let warmer = try item("8.org.example.cachewarmer", in: inventory)
        #expect(warmer.source == .both)
        #expect(warmer.plistPath == "/Users/me/Library/LaunchAgents/org.example.cachewarmer.plist")

        // The record points at a plist that isn't there.
        let helper = try item("16.com.harborlabs.tunnel.helper", in: inventory)
        #expect(helper.source == .btmOnly)
        #expect(helper.plistPath == "/Library/LaunchDaemons/com.harborlabs.tunnel.helper.plist")

        let unlisted = try item("plist:/Library/LaunchAgents/com.example.unlisted.plist", in: inventory)
        #expect(unlisted.source == .launchdOnly)
        #expect(unlisted.kind == .agent)
        #expect(unlisted.ownerIdentifier == nil)
        #expect(unlisted.executablePath == "/usr/local/bin/unlisted")
    }

    @Test func resolvesPathsInsideTheApp() throws {
        let inventory = Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan())
        let sync = try item("8.com.example.lanternnotes.sync", in: inventory)
        #expect(sync.plistPath == "/Applications/Lantern Notes.app/Contents/Library/LaunchAgents/com.example.lanternnotes.sync.plist")
        #expect(sync.executablePath == "/Applications/Lantern Notes.app/Contents/MacOS/LanternSync")
        #expect(!sync.isLegacy)
        #expect(sync.source == .btmOnly)

        // Not a plist, so no plist path; the bundle is in the record's URL.
        let launcher = try item("4.com.example.lanternnotes.launcher", in: inventory)
        #expect(launcher.plistPath == nil)
        #expect(launcher.bundlePath == "/Applications/Lantern Notes.app/Contents/Library/LoginItems/LanternLauncher.app")
        #expect(sync.bundlePath == nil)
        #expect(launcher.kind == .loginItem)
    }

    @Test func modernItemsNeverTakeALegacyJob() throws {
        // Same label as the app's agent, but in a LaunchAgents folder.
        let lookalike = LaunchdJob(path: "/Library/LaunchAgents/com.example.lanternnotes.sync.plist",
                                   domain: .globalAgent, label: "com.example.lanternnotes.sync")
        let inventory = Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan(jobs: [lookalike]))
        #expect(try item("8.com.example.lanternnotes.sync", in: inventory).job == nil)
        #expect(inventory.items.contains { $0.id == "plist:" + lookalike.path })
    }

    @Test func keepsTheDumpsWarnings() throws {
        let dump = BTMDump.parse("nonsense\n" + (try Fixtures.text("dumpbtm-27.2.txt")))
        #expect(Inventory.merge(dump: dump, scan: LaunchdScan()).dumpWarnings.count == 1)
    }

    // MARK: Without the dump (SW-16)

    @Test func withoutTheDumpEveryJobIsAnItem() {
        let inventory = Inventory.merge(dump: nil, scan: LaunchdScan(jobs: fixtureJobs))
        #expect(inventory.groups.count == 1)
        #expect(inventory.groups[0].owner == nil)
        #expect(inventory.items.map(\.name) == ["com.example.unlisted", "com.harborlabs.tunnel.daemon", "org.example.cachewarmer"])
        #expect(inventory.items.allSatisfy { $0.source == .launchdOnly && $0.disposition == nil })
        #expect(inventory.items.first { $0.name == "com.harborlabs.tunnel.daemon" }?.kind == .daemon)
    }

    @Test func nothingAtAll() {
        #expect(Inventory.merge(dump: nil, scan: LaunchdScan()) == Inventory())
        #expect(Inventory.merge(dump: BTMDump(), scan: LaunchdScan()).groups.isEmpty)
    }

    // MARK: Awkward cases

    private func record(_ id: String?, name: String? = nil, type: String, _ raw: Int, url: String? = nil,
                        parent: String? = nil, embedded: [String] = []) -> BTMRecord {
        BTMRecord(name: name, type: BTMItemType(name: type, rawValue: raw), identifier: id, url: url,
                  parentIdentifier: parent, embeddedItemIdentifiers: embedded)
    }

    @Test func aRecordUnderSeveralUsersIsOneItem() {
        let agent = record("8.com.example.agent", type: "legacy agent", 0x10008, url: "/Library/LaunchAgents/com.example.agent.plist")
        let dump = BTMDump(groups: [BTMUserGroup(uid: 0, uuid: "a", records: [agent]),
                                    BTMUserGroup(uid: 501, uuid: "b", records: [agent])])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan())
        #expect(inventory.items.count == 1)
        #expect(inventory.items[0].uids == [0, 501])
    }

    @Test func labelMatchesStayInTheirFolder() {
        let daemon = record("16.com.example.tool", type: "legacy daemon", 0x10010, url: "/gone.plist")
        let agentJob = LaunchdJob(path: "/Library/LaunchAgents/com.example.tool.plist", domain: .globalAgent, label: "com.example.tool")
        let daemonJob = LaunchdJob(path: "/Library/LaunchDaemons/com.example.tool.plist", domain: .daemon, label: "com.example.tool")
        let dump = BTMDump(groups: [BTMUserGroup(uid: -2, uuid: "", records: [daemon])])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan(jobs: [agentJob, daemonJob]))
        #expect(inventory.items.first { $0.record != nil }?.job == daemonJob)
        #expect(inventory.items.filter { $0.source == .launchdOnly }.map(\.job) == [agentJob])
    }

    @Test func matchesWhereALinkPoints() {
        let agent = record("8.homebrew.mxcl.thing", type: "legacy agent", 0x10008,
                           url: "/opt/homebrew/opt/thing/homebrew.mxcl.thing.plist")
        let job = LaunchdJob(path: "/Users/me/Library/LaunchAgents/homebrew.mxcl.thing.plist", domain: .userAgent,
                             linkDestination: "/opt/homebrew/opt/thing/homebrew.mxcl.thing.plist", label: "something.else")
        let dump = BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [agent])])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan(jobs: [job]))
        #expect(inventory.items.count == 1)
        #expect(inventory.items[0].job == job)
    }

    @Test func attachesAnUnreadablePlistToItsRecord() {
        let agent = record("8.com.google.keystone.agent", type: "legacy agent", 0x10008,
                           url: "/Users/me/Library/LaunchAgents/com.google.keystone.agent.plist")
        let problems = [
            LaunchdProblem(path: "/Users/me/Library/LaunchAgents/com.google.keystone.agent.plist", reason: "empty, so launchd ignores it"),
            LaunchdProblem(path: "/Users/me/Library/LaunchAgents/com.google.keystone.xpcservice.plist", reason: "empty, so launchd ignores it"),
        ]
        let dump = BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [agent])])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan(problems: problems))
        #expect(inventory.items[0].plistProblem == "empty, so launchd ignores it")
        #expect(inventory.launchdProblems == [problems[1]])
    }

    @Test func findsTheParentFromTheEmbeddedList() {
        var developer = record("Acme", name: "Acme", type: "developer", 0x20, embedded: ["16.com.acme.d"])
        developer.developerName = "Acme"
        let daemon = record("16.com.acme.d", type: "legacy daemon", 0x10010)
        let dump = BTMDump(groups: [BTMUserGroup(uid: -2, uuid: "", records: [developer, daemon])])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan())
        #expect(inventory.groups.map { $0.owner?.name } == ["Acme"])
        #expect(inventory.items.map(\.name) == ["com.acme.d"])
    }

    @Test func recordsWithMissingFields() {
        let bare = BTMRecord(uuid: "U-1")
        let noType = BTMRecord(identifier: "com.example.mystery", url: "/Library/LaunchAgents/m.plist")
        let dump = BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [bare, noType])])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan())
        #expect(inventory.items.map(\.id).sorted() == ["U-1", "com.example.mystery"])
        #expect(inventory.items.allSatisfy { $0.kind == .unknown && !$0.isLegacy })
        #expect(inventory.items.first { $0.id == "U-1" }?.name == "Unnamed item")
        #expect(inventory.items.first { $0.id == "com.example.mystery" }?.name == "m.plist")
    }

    @Test func putsTheRealHomeFolderInPaths() throws {
        // The dump writes /Users/501/…; the user's home is /Users/me.
        let inventory = Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan(), homes: [501: "/Users/me"])
        let warmer = try item("8.org.example.cachewarmer", in: inventory)
        #expect(warmer.plistPath == "/Users/me/Library/LaunchAgents/org.example.cachewarmer.plist")
        // Other paths, and other users' IDs, are left alone.
        #expect(warmer.executablePath == "/opt/homebrew/opt/cachewarmer/bin/cachewarmer")
        let app = BTMRecord(name: "Mini", type: BTMItemType(name: "app", rawValue: 0x2),
                            disposition: BTMDisposition(names: [], rawValue: 0xb), identifier: "2.com.example.mini",
                            url: "/Users/501/Applications/Mini.app")
        let other = BTMRecord(type: BTMItemType(name: "legacy agent", rawValue: 0x10008), identifier: "8.com.example.other",
                              url: "/Users/502/Library/LaunchAgents/com.example.other.plist")
        let users = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [app, other])]),
                                    scan: LaunchdScan(), homes: [501: "/Users/me"])
        #expect(users.groups.compactMap(\.owner?.appPath) == ["/Users/me/Applications/Mini.app"])
        #expect(try item("2.com.example.mini", in: users).bundlePath == "/Users/me/Applications/Mini.app")
        #expect(try item("8.com.example.other", in: users).plistPath == "/Users/502/Library/LaunchAgents/com.example.other.plist")
        // Without the map, nothing changes.
        #expect(try item("8.org.example.cachewarmer", in: Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan())).plistPath
            == "/Users/501/Library/LaunchAgents/org.example.cachewarmer.plist")
    }

    // MARK: Users (SW-15)

    @Test func eachItemSaysWhoItRunsFor() throws {
        let inventory = Inventory.merge(dump: try fixtureDump(), scan: LaunchdScan(jobs: fixtureJobs))
        #expect(try item("16.com.harborlabs.tunnel.daemon", in: inventory).scope == .system)
        #expect(try item("16.com.harborlabs.tunnel.helper", in: inventory).scope == .system)    // its plist is gone
        #expect(try item("16.org.example.backupd", in: inventory).scope == .system)            // user group 0
        #expect(try item("8.org.example.cachewarmer", in: inventory).scope == .user)
        #expect(try item("8.com.example.lanternnotes.sync", in: inventory).scope == .user)     // inside the app
        #expect(try item("4.com.example.lanternnotes.launcher", in: inventory).scope == .user)
        #expect(try item("plist:/Library/LaunchAgents/com.example.unlisted.plist", in: inventory).scope == .allUsers)
        // A global agent known only from its record.
        let global = record("8.com.example.global", type: "legacy agent", 0x10008, url: "/Library/LaunchAgents/com.example.global.plist")
        let alone = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [global])]), scan: LaunchdScan())
        #expect(alone.items[0].scope == .allUsers)
    }

    @Test func otherUsersItemsAreLeftOutAndCounted() throws {
        var dump = try fixtureDump()
        let other = [
            record("Other Dev", type: "developer", 0x20),
            record("8.com.example.theirs", type: "legacy agent", 0x10008, url: "/Users/502/Library/LaunchAgents/com.example.theirs.plist"),
            record("4.com.example.theirlogin", type: "login item", 0x4),
        ]
        dump.groups.append(BTMUserGroup(uid: 502, uuid: "", records: other))

        let mine = Inventory.merge(dump: dump, scan: LaunchdScan(), currentUserID: 501)
        #expect(mine.items.count == 10)
        #expect(!mine.items.contains { $0.uids.contains(502) })
        #expect(mine.otherUsersItemCount == 2)

        // As user 502, user 501's items are the other ones; -2 and 0 stay.
        let theirs = Inventory.merge(dump: dump, scan: LaunchdScan(), currentUserID: 502)
        #expect(theirs.items.map(\.id).sorted() == ["16.com.harborlabs.tunnel.daemon", "16.com.harborlabs.tunnel.helper",
                                                     "16.org.example.backupd", "4.com.example.theirlogin", "8.com.example.theirs"])
        #expect(theirs.otherUsersItemCount == 7)

        // Without a current user, everything is shown.
        #expect(Inventory.merge(dump: dump, scan: LaunchdScan()).items.count == 12)
    }

    @Test func anEnabledAppIsAnAppThatOpensAtLogin() {
        func app(_ id: String, _ name: String, _ disposition: BTMDisposition) -> BTMRecord {
            BTMRecord(name: name, type: BTMItemType(name: "app", rawValue: 0x2), disposition: disposition,
                      identifier: id, url: "/Applications/\(name).app")
        }
        let opensAtLogin = app("2.com.example.opens", "Opens", BTMDisposition(names: ["enabled", "allowed", "notified"], rawValue: 0xb))
        let parentOnly = app("2.com.example.parent", "Parent", BTMDisposition(names: ["disabled", "allowed", "notified"], rawValue: 0xa))
        let noDisposition = BTMRecord(name: "Vague", type: BTMItemType(name: "app", rawValue: 0x2), identifier: "2.com.example.vague")
        let dump = BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [opensAtLogin, parentOnly, noDisposition])])
        let inventory = Inventory.merge(dump: dump, scan: LaunchdScan())
        #expect(inventory.items.map(\.id) == ["2.com.example.opens"])
        let item = inventory.items[0]
        #expect(item.kind == .app)
        #expect(item.name == "Opens")
        #expect(item.ownerIdentifier == "2.com.example.opens")
        #expect(item.bundlePath == "/Applications/Opens.app")
        #expect(inventory.groups.map { $0.owner?.appPath } == ["/Applications/Opens.app"])
    }
}

/// Checked by hand on a real Mac, read-only: a dump the user made and the
/// real launchd folders. Run with
/// `STOWAWAY_REAL_DUMP=<file> swift test --filter mergesARealDump`.
@Suite struct RealInventoryTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STOWAWAY_REAL_DUMP"] != nil))
    func mergesARealDump() throws {
        let path = try #require(ProcessInfo.processInfo.environment["STOWAWAY_REAL_DUMP"])
        let dump = BTMDump.parse(try String(contentsOfFile: path, encoding: .utf8))
        let scan = LaunchdScan.scan(LaunchdFolder.standard())
        let inventory = Inventory.merge(dump: dump, scan: scan, homes: [Int(getuid()): NSHomeDirectory()],
                                        currentUserID: Int(getuid()), apps: AppCatalog(LiveSystem()))
            .findingOrphans(exists: { FileManager.default.fileExists(atPath: $0) })
            .readingSignatures { LiveSystem().signature(atPath: $0) }
            .readingRunStates(system: LiveSystem().launchdDomain("system").map(LaunchdDomain.parse),
                              user: LiveSystem().launchdDomain("gui/\(getuid())").map(LaunchdDomain.parse))
        // No path is left with the dump's /Users/<user ID>.
        let paths = inventory.items.flatMap { [$0.plistPath, $0.bundlePath, $0.executablePath].compactMap { $0 } }
        #expect(!paths.contains { $0.hasPrefix("/Users/\(getuid())/") })
        // Every job ends up in exactly one item.
        #expect(inventory.items.compactMap(\.job).count == scan.jobs.count)
        #expect(Set(inventory.items.map(\.id)).count == inventory.items.count)
        let sources = Dictionary(grouping: inventory.items, by: \.source).mapValues(\.count)
        print("\(inventory.items.count) items in \(inventory.groups.count) groups; sources \(sources)")
        // In System Settings' order, to compare with Login Items & Extensions.
        print("groups: " + inventory.groups.map { $0.owner?.name ?? "(no known owner)" }.joined(separator: " · "))
        for item in inventory.items where item.source == .launchdOnly {
            print("not in the dump: \(item.name)")
        }
        for item in inventory.items {
            print("signer: \(item.name): \(item.signature.map { "\($0.kind) \($0.developerName ?? "")" } ?? "-")")
            print("running: \(item.name): \(item.runState.map { "\($0)" } ?? "-")")
        }
        for item in inventory.items where item.isOrphan {
            print("left behind: \(item.name): \(item.missingFiles.map { "\($0.kind) \($0.path)" })")
        }
        for item in inventory.items where item.isLegacy && item.source == .btmOnly {
            print("plist missing or unreadable: \(item.name) \(item.plistProblem ?? "")")
        }
    }
}

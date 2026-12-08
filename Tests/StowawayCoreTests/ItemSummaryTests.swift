import Foundation
import Testing
@testable import StowawayCore

/// SW-23: what each item does, in plain words.
@Suite struct ItemSummaryTests {
    private func job(_ domain: LaunchdFolder.Domain = .userAgent, label: String = "com.example.job", _ change: (inout LaunchdJob) -> Void = { _ in }) -> BackgroundItem {
        var job = LaunchdJob(path: "/x/\(label).plist", domain: domain, label: label)
        change(&job)
        return Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [job])).items[0]
    }

    @Test func whenAndForWhom() {
        #expect(job(.daemon) { $0.runAtLoad = true; $0.keepAlive = .always }.summary
            == "Starts when the Mac starts up and keeps running, as root for the whole Mac.")
        #expect(job(.userAgent) { $0.runAtLoad = true }.summary == "Starts when you log in, for you.")
        #expect(job(.globalAgent) { $0.runAtLoad = true; $0.keepAlive = .when(["SuccessfulExit"]) }.summary
            == "Starts when you log in and is restarted when needed, for every user who logs in.")
        #expect(job(.daemon) { $0.keepAlive = .always }.summary == "Keeps running, as root for the whole Mac.")
    }

    @Test func schedulesAndTriggers() {
        #expect(job { $0.startInterval = 3600 }.summary == "Runs every hour, for you.")
        #expect(job { $0.startInterval = 21600 }.summary == "Runs every 6 hours, for you.")
        #expect(job { $0.hasCalendarSchedule = true }.summary == "Runs on a schedule, for you.")
        #expect(job(.daemon) { $0.watchedPaths = ["/etc/hosts"] }.summary == "Runs when certain files change, as root for the whole Mac.")
        #expect(job { $0.runAtLoad = true; $0.startInterval = 600; $0.hasCalendarSchedule = true }.summary
            == "Starts when you log in, runs every 10 minutes and runs on a schedule, for you.")
    }

    @Test func onDemandOrNotAtAll() {
        #expect(job(.daemon) { $0.otherKeys = ["MachServices"] }.summary == "Starts when another program asks for it, as root for the whole Mac.")
        #expect(job { $0.otherKeys = ["Sockets"] }.summary == "Starts when another program asks for it, for you.")
        #expect(job().summary == "Doesn't start by itself, for you.")
        #expect(job { $0.startInterval = 0 }.summary == "Doesn't start by itself, for you.")
    }

    @Test func switchedOffAndUpdaters() {
        #expect(job { $0.runAtLoad = true; $0.disabledInPlist = true }.summary == "Starts when you log in, for you. Its plist switches it off.")
        #expect(job(label: "us.zoom.updater") { $0.startInterval = 3600 }.summary
            == "Runs every hour, for you. Its name suggests it checks for updates.")
        #expect(job(label: "com.example.helper") { $0.executable = "/Applications/X.app/Contents/MacOS/AutoUpdate" }.summary
            .hasSuffix("Its name suggests it checks for updates."))
    }

    @Test func itemsFromTheDump() throws {
        let inventory = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan())
        func summary(_ id: String) throws -> String { try #require(inventory.items.first { $0.id == id }).summary }
        #expect(try summary("4.com.example.lanternnotes.launcher") == "Starts when you log in.")
        #expect(try summary("8.com.example.lanternnotes.sync") == "Runs in the background when its app asks, for you.")
        #expect(try summary("64.com.example.lanternnotes.importer") == "A Spotlight plug-in: lets Spotlight search inside this app's files.")
        #expect(try summary("2048.com.example.lanternnotes.preview") == "A Quick Look plug-in: shows previews of this app's files.")
        #expect(try summary("4096.com.apple.weather") == "Lets the app refresh its content in the background.")
        // A legacy record whose plist wasn't found.
        #expect(try summary("16.com.harborlabs.tunnel.helper") == "Runs in the background, as root for the whole Mac.")
        #expect(try summary("8.com.oldmeet.updater").hasSuffix("Its name suggests it checks for updates."))
    }

    @Test func anAppThatOpensAtLoginAndAnUnknownKind() {
        let app = BTMRecord(name: "Opens", type: BTMItemType(name: "app", rawValue: 0x2),
                            disposition: BTMDisposition(names: [], rawValue: 0xb), identifier: "2.com.example.opens")
        let odd = BTMRecord(name: "Odd", type: BTMItemType(name: "something new", rawValue: 0x8000), identifier: "32768.odd")
        let inventory = Inventory.merge(dump: BTMDump(groups: [BTMUserGroup(uid: 501, uuid: "", records: [app, odd])]), scan: LaunchdScan())
        #expect(inventory.items.first { $0.name == "Opens" }?.summary == "Opens when you log in.")
        #expect(inventory.items.first { $0.name == "Odd" }?.summary == "A background item of a kind Stowaway doesn't know.")
    }

    @Test func durations() {
        #expect(duration(1) == "second")
        #expect(duration(45) == "45 seconds")
        #expect(duration(60) == "minute")
        #expect(duration(90) == "90 seconds")
        #expect(duration(86400) == "day")
        #expect(duration(172800) == "2 days")
    }

    @Test func theReportShowsIt() throws {
        let report = ListReport(Inventory.merge(dump: nil, scan: LaunchdScan(jobs: [
            LaunchdJob(path: "/Library/LaunchDaemons/d.plist", domain: .daemon, label: "d", runAtLoad: true),
        ])))
        #expect(report.groups[0].items[0].summary == "Starts when the Mac starts up, as root for the whole Mac.")
        #expect(report.text().contains("\n      Starts when the Mac starts up, as root for the whole Mac.\n"))
    }
}

import Foundation
import Testing
@testable import StowawayCore

@Suite struct SignatureTests {
    private let zoomSigner = Signature(kind: .developerID, teamIdentifier: "BJ4HAAB9B3", developerName: "Zoom Video Communications, Inc.")

    // MARK: Certificate names

    @Test func readsTheDeveloperFromTheCertificate() {
        #expect(Signature.developerName(fromCertificate: "Developer ID Application: Zoom Video Communications, Inc. (BJ4HAAB9B3)")
            == "Zoom Video Communications, Inc.")
        #expect(Signature.developerName(fromCertificate: "Apple Development: Jane Example (AB12CD34EF)") == "Jane Example")
        // A name with brackets of its own keeps them.
        #expect(Signature.developerName(fromCertificate: "Developer ID Application: Acme (Europe) Ltd (ACME123456)") == "Acme (Europe) Ltd")
        #expect(Signature.developerName(fromCertificate: "Software Signing") == nil)
        #expect(Signature.developerName(fromCertificate: "Developer ID Application: ") == nil)
    }

    // MARK: Attaching signatures

    @Test func checksTheProgramOrElseTheBundle() throws {
        let inventory = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan())
        var asked: [String] = []
        let signed = inventory.readingSignatures { asked.append($0); return zoomSigner }
        // Programs where there is one, bundles for plug-ins and login items;
        // background app refresh has neither.
        #expect(asked.contains("/Applications/Lantern Notes.app/Contents/MacOS/LanternSync"))
        #expect(asked.contains("/Applications/Lantern Notes.app/Contents/Library/Spotlight/LanternImporter.mdimporter"))
        #expect(asked.contains("/Applications/Harbor Tunnel.app/Contents/Resources/harbord"))
        #expect(!asked.contains { !$0.hasPrefix("/") })
        #expect(signed.items.first { $0.kind == .backgroundAppRefresh }?.signature == nil)
        #expect(signed.items.first { $0.id == "8.com.example.lanternnotes.sync" }?.signature == zoomSigner)
    }

    @Test func missingFilesArentChecked() throws {
        let inventory = Inventory.merge(dump: BTMDump.parse(try Fixtures.text("dumpbtm-27.2.txt")), scan: LaunchdScan())
            .findingOrphans(exists: { !$0.hasPrefix("/Applications/Lantern Notes.app") && $0 != "/usr/local/bin/backupd" })
        var asked: [String] = []
        _ = inventory.readingSignatures { asked.append($0); return nil }
        #expect(!asked.contains { $0.hasPrefix("/Applications/Lantern Notes.app") })
        #expect(!asked.contains("/usr/local/bin/backupd"))
        #expect(asked.contains("/Applications/Harbor Tunnel.app/Contents/Resources/harbord"))
    }

    @Test func readReadsSignaturesThroughTheSystem() throws {
        let system = FakeSystem()
        try system.addPlist("/Library/LaunchAgents/us.zoom.updater.plist", ["Label": "us.zoom.updater", "Program": "/Applications/zoom.us.app/Contents/MacOS/ZoomUpdater"])
        system.addFile("/Applications/zoom.us.app/Contents/MacOS/ZoomUpdater", Data())
        system.setSignature(zoomSigner, at: "/Applications/zoom.us.app/Contents/MacOS/ZoomUpdater")
        #expect(Inventory.read(from: system, includingDump: false).items[0].signature == zoomSigner)
    }

    // MARK: In the report

    @Test func theReportNamesTheSigner() throws {
        let job = LaunchdJob(path: "/Library/LaunchAgents/us.zoom.updater.plist", domain: .globalAgent, label: "us.zoom.updater",
                             executable: "/Applications/zoom.us.app/Contents/MacOS/ZoomUpdater")
        let others: [(String, Signature?)] = [
            ("apple", Signature(kind: .apple, developerName: "Apple")),
            ("adhoc", Signature(kind: .adHoc)),
            ("store", Signature(kind: .appStore, teamIdentifier: "YG56YK5RN5", certificateName: "Apple Mac OS Application Signing")),
            ("local", Signature(kind: .otherCertificate, certificateName: "MiniMe Local Signing")),
            ("root", Signature(kind: .unreadable)),
            ("none", nil),
        ]
        let jobs = [job] + others.map { LaunchdJob(path: "/Library/LaunchAgents/\($0.0).plist", domain: .globalAgent, label: $0.0, executable: "/bin/\($0.0)") }
        let signatures = Dictionary(uniqueKeysWithValues: others.map { ("/bin/\($0.0)", $0.1) } + [(job.executable!, zoomSigner)])
        let inventory = Inventory.merge(dump: nil, scan: LaunchdScan(jobs: jobs)).readingSignatures { signatures[$0] ?? nil }
        let report = ListReport(inventory)
        let zoom = try #require(report.groups[0].items.first { $0.name == "us.zoom.updater" })
        #expect(zoom.signer == ListReport.Signer(kind: "developer id", team: "BJ4HAAB9B3", developer: "Zoom Video Communications, Inc.", certificate: nil))

        let lines = report.text().split(separator: "\n")
        func line(_ name: String) throws -> Substring { try #require(lines.first { $0.hasPrefix("  \(name) ") }) }
        // Long names are cut to 30 characters.
        #expect(try line("us.zoom.updater").contains("  Zoom Video Communications, In…  "))
        #expect(try line("apple").contains("  Apple  "))
        #expect(try line("adhoc").contains("  ad hoc  "))
        #expect(try line("store").contains("  App Store  "))
        #expect(try line("local").contains("  MiniMe Local Signing  "))
        #expect(try line("root").contains("  can't read (admin only)  "))
        #expect(try line("none").contains("  -  "))
        #expect(try report.json().contains("\"kind\" : \"developer id\""))
    }

    // MARK: The live system

    @Suite struct Live {
        private let folder: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("stowaway-sign-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        private func cleanUp() { try? FileManager.default.removeItem(at: folder) }

        /// A copy of an Apple program, changed with `codesign`.
        private func copyOfEcho(_ name: String, codesign arguments: [String]?) throws -> String {
            let path = folder.appendingPathComponent(name).path
            try FileManager.default.copyItem(atPath: "/bin/echo", toPath: path)
            if let arguments { _ = try LiveSystem.run("/usr/bin/codesign", arguments + [path]) }
            return path
        }

        @Test func applesOwnPrograms() {
            defer { cleanUp() }
            #expect(LiveSystem().signature(atPath: "/bin/ls")?.kind == .apple)
            let finder = LiveSystem().signature(atPath: "/System/Library/CoreServices/Finder.app")
            #expect(finder?.kind == .apple)
            #expect(finder?.developerName == "Apple")
            #expect(finder?.certificateName?.hasSuffix("Software Signing") == true)   // "macOS Software Signing" on 27.2
        }

        @Test func adHocAndUnsigned() throws {
            defer { cleanUp() }
            let adHoc = try copyOfEcho("adhoc", codesign: ["--force", "--sign", "-"])
            #expect(LiveSystem().signature(atPath: adHoc) == Signature(kind: .adHoc))
            let unsigned = try copyOfEcho("unsigned", codesign: ["--remove-signature"])
            #expect(LiveSystem().signature(atPath: unsigned) == Signature(kind: .unsigned))
        }

        @Test func aFileOnlyRootCouldRead() throws {
            defer { cleanUp() }
            let path = try copyOfEcho("locked", codesign: nil)
            try FileManager.default.setAttributes([.posixPermissions: 0o111], ofItemAtPath: path)
            #expect(LiveSystem().signature(atPath: path) == Signature(kind: .unreadable))
        }

        @Test func aMissingFile() {
            defer { cleanUp() }
            #expect(LiveSystem().signature(atPath: folder.appendingPathComponent("gone").path) == nil)
        }
    }
}

import Foundation

/// One section of the detail pane (SW-31): a title and label–value rows.
public struct DetailSection: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public var label: String
        public var value: String
        /// A file path, which the app can reveal in Finder (SW-33).
        public var isPath: Bool
        /// The file isn't there (SW-22).
        public var isMissing: Bool
        /// An identifier, label or command line: shown as code, never hyphenated.
        public var isCode: Bool

        public init(_ label: String, _ value: String, isPath: Bool = false, isMissing: Bool = false, isCode: Bool = false) {
            self.label = label
            self.value = value
            self.isPath = isPath
            self.isMissing = isMissing
            self.isCode = isCode || isPath
        }
    }

    public var title: String
    public var rows: [Row]

    public init(_ title: String, _ rows: [Row]) {
        self.title = title
        self.rows = rows
    }
}

extension BackgroundItem {
    /// Everything Stowaway knows about the item, for the detail pane.
    /// Empty sections are left out; `timeZone` is for tests.
    public func details(owner: ItemOwner?, timeZone: TimeZone = .current) -> [DetailSection] {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = timeZone
        date.dateFormat = "yyyy-MM-dd HH:mm"
        let missing = Set(missingFiles.map(\.path))
        func path(_ label: String, _ value: String?) -> DetailSection.Row? {
            value.map { DetailSection.Row(label, $0, isPath: $0.hasPrefix("/"), isMissing: missing.contains($0)) }
        }

        let runsFor = switch scope {
        case .user: "You"
        case .allUsers: "Every user who logs in"
        case .system: "The whole Mac, as root"
        }
        let now: String? = runState.map {
            switch $0 {
            case let .running(pid): "Running (process \(pid))"
            case let .notRunning(status): "Not running" + (status.map { " (last exit status \($0))" } ?? "")
            case .notLoaded: "Not loaded by launchd"
            }
        }
        let how = switch ownerGuess {
        case .programInsideApp?: " (guessed: its program is inside the app)"
        case .labelMatchesApp?: " (guessed: its label matches the app's)"
        case nil: ""
        }
        let foundIn = switch source {
        case .both: "The system's list and a launchd folder"
        case .btmOnly: "The system's list"
        case .launchdOnly: "A launchd folder"
        }
        var about: [DetailSection.Row?] = [
            .init("Kind", isLegacy && [.agent, .daemon].contains(kind) ? "\(kind.displayName) (legacy plist)" : kind.displayName),
            .init("Runs for", runsFor),
            switchState == .unknown ? nil : .init("Switch", switchState.label.capitalized),
            now.map { .init("Now", $0) },
            lastUsed.map { .init("Last ran", date.string(from: $0)) },
            owner.map { .init("Belongs to", $0.name + how) },
            .init("Found in", foundIn),
        ]
        about += badges.map { .init($0.label, $0.explanation) }

        var sections = [DetailSection("About", about.compactMap { $0 })]

        if let known {
            var rows = [
                DetailSection.Row("What it does", known.item.does),
                DetailSection.Row("If removed", known.item.ifRemoved),
            ]
            if known.signerMatches == false {
                rows.append(.init("Signer", "Not the usual maker's Team ID (\(known.item.teamIdentifiers?.joined(separator: ", ") ?? ""))"))
            }
            rows += known.item.sources.map { .init("Source (\($0.kind))", "\($0.title): \($0.url)") }
            sections.append(DetailSection(known.item.name, rows))
        }

        let appPath = owner.flatMap { $0.kind == .app ? $0.appPath : nil }
        sections.append(DetailSection("Files", [
            path("Plist", plistPath),
            path("Program", executablePath),
            bundlePath == appPath ? nil : path("Bundle", bundlePath),
            path("App", appPath),
            job?.linkDestination.map { DetailSection.Row("Plist links to", $0, isPath: true) },
            plistProblem.map { DetailSection.Row("Plist problem", $0) },
        ].compactMap { $0 }))

        if let signature {
            let kind = switch signature.kind {
            case .apple: "Apple"
            case .appStore: "Mac App Store"
            case .developerID: "Developer ID"
            case .otherCertificate: "Other certificate"
            case .adHoc: "Ad hoc (no certificate)"
            case .unsigned: "Unsigned"
            case .unreadable: "Can't be read without admin rights"
            }
            sections.append(DetailSection("Signature", [
                .init("Signed", kind),
                signature.developerName.map { .init("Developer", $0) },
                signature.teamIdentifier.map { .init("Team ID", $0, isCode: true) },
                signature.certificateName.map { .init("Certificate", $0) },
                signedPath.map { .init("Checked", $0, isPath: true) },
            ].compactMap { $0 }))
        }

        if let job {
            let keepAlive: String? = switch job.keepAlive {
            case .no: nil
            case .always: "Always"
            case let .when(conditions): "When: " + conditions.joined(separator: ", ")
            }
            sections.append(DetailSection("Launch settings", [
                job.label.map { .init("Label", $0, isCode: true) },
                job.arguments.isEmpty ? nil : .init("Arguments", job.arguments.joined(separator: " "), isCode: true),
                job.runAtLoad ? .init("RunAtLoad", "Yes") : nil,
                keepAlive.map { .init("KeepAlive", $0) },
                job.startInterval.map { .init("StartInterval", "\($0) seconds (every \(duration($0)))") },
                job.hasCalendarSchedule ? .init("StartCalendarInterval", "Yes") : nil,
                job.watchedPaths.isEmpty ? nil : .init("Watches", job.watchedPaths.joined(separator: ", ")),
                job.disabledInPlist ? .init("Disabled", "Yes") : nil,
                job.otherKeys.isEmpty ? nil : .init("Other keys", job.otherKeys.joined(separator: ", ")),
            ].compactMap { $0 }))
        }

        if let record {
            func shown(_ type: BTMItemType?) -> String? {
                type.map { $0.name + ($0.rawValue.map { " (0x" + String($0, radix: 16) + ")" } ?? "") }
            }
            func shown(_ names: [String], _ raw: Int?) -> String {
                "[" + names.joined(separator: ", ") + "]" + (raw.map { " (0x" + String($0, radix: 16) + ")" } ?? "")
            }
            var rows: [DetailSection.Row?] = [
                record.uuid.map { .init("UUID", $0, isCode: true) },
                record.name.map { .init("Name", $0) },
                record.developerName.map { .init("Developer Name", $0) },
                record.teamIdentifier.map { .init("Team Identifier", $0, isCode: true) },
                shown(record.type).map { .init("Type", $0) },
                record.flags.map { .init("Flags", shown($0.names, $0.rawValue)) },
                record.disposition.map { .init("Disposition", shown($0.names, $0.rawValue)) },
                record.identifier.map { .init("Identifier", $0, isCode: true) },
                record.url.map { .init("URL", $0, isCode: true) },
                record.executablePath.map { .init("Executable Path", $0, isCode: true) },
                record.generation.map { .init("Generation", "\($0)") },
                record.lastUse.map { .init("Last Use", date.string(from: $0)) },
                record.bundleIdentifier.map { .init("Bundle Identifier", $0, isCode: true) },
                record.parentIdentifier.map { .init("Parent Identifier", $0, isCode: true) },
                uids.isEmpty ? nil : .init("User IDs", uids.map(String.init).joined(separator: ", ")),
            ]
            rows += record.otherFields.sorted { $0.key < $1.key }.map { .init($0.key, $0.value) }
            sections.append(DetailSection("BTM record", rows.compactMap { $0 }))
        }

        return sections.filter { !$0.rows.isEmpty }
    }
}

extension DetailSection.Row: Identifiable {
    /// A row's label and value: no section repeats both.
    public var id: String { label + "\u{1F}" + value }
}

extension DetailSection: Identifiable {
    public var id: String { title }
}

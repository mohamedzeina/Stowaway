import Foundation

/// What `stowaway list` prints (SW-14), as plain text or JSON. Built here,
/// not in the command-line tool, so it can be tested.
public struct ListReport: Sendable, Equatable, Codable {
    public struct Owner: Sendable, Equatable, Codable {
        public var identifier: String
        public var name: String
        public var kind: String
        public var bundleIdentifier: String?
        public var appPath: String?
        public var teamIdentifier: String?
    }

    public struct Item: Sendable, Equatable, Codable {
        public var id: String
        public var name: String
        /// `login item`, `agent`, `daemon`, `app`, `spotlight`, `quicklook`,
        /// `background app refresh` or `unknown`.
        public var kind: String
        public var legacy: Bool
        /// `user`, `all users` or `system`: who it runs for.
        public var scope: String
        /// `on`, `off` (switched off in System Settings), `disabled`, or
        /// `unknown` when only the plist was read.
        public var state: String
        /// `both`, `btm` or `launchd`: where Stowaway found it.
        public var source: String
        public var uids: [Int]
        public var plist: String?
        public var executable: String?
        public var bundle: String?
        public var problem: String?
        /// When no BTM record names the owner: `program inside the app` or
        /// `label matches the app` (SW-20).
        public var ownerGuess: String?
        /// Files it needs that aren't there: `app`, `program`, `plist` or
        /// `bundle`, with the path (SW-22).
        public var missing: [Missing]
        /// Who signed it, if that could be read (SW-21).
        public var signer: Signer?
        /// What it does, in plain words (SW-23).
        public var summary: String
        /// `running`, `not running` or `not loaded`; `nil` when unknown (SW-24).
        public var running: String?
        public var pid: Int?
        /// When it last ran, from the BTM dump.
        public var lastUsed: Date?
        /// Its entry in the list of known items (SW-25).
        public var known: Known?
    }

    public struct Signer: Sendable, Equatable, Codable {
        /// `apple`, `app store`, `developer id`, `other certificate`,
        /// `ad hoc`, `unsigned` or `unreadable` (only root can read the file).
        public var kind: String
        public var team: String?
        public var developer: String?
        public var certificate: String?

        /// For the text: who stands behind it, in a few words.
        var label: String {
            switch kind {
            case "apple": "Apple"
            case "developer id": developer ?? team ?? kind
            // Apple signs these for the developer, so the certificate doesn't name them.
            case "app store": developer ?? "App Store"
            case "other certificate": developer ?? certificate ?? team ?? kind
            case "unreadable": "can't read (admin only)"
            default: kind
            }
        }
    }

    public struct Known: Sendable, Equatable, Codable {
        public var id: String
        public var name: String
        public var does: String
        public var ifRemoved: String
        /// `false` when it isn't signed by the maker the list expects.
        public var signerMatches: Bool?
        public var sources: [KnownItems.Source]
    }

    public struct Missing: Sendable, Equatable, Codable {
        public var kind: String
        public var path: String
    }

    public struct Group: Sendable, Equatable, Codable {
        public var owner: Owner?
        public var items: [Item]
    }

    public struct Problem: Sendable, Equatable, Codable {
        public var path: String
        public var reason: String
    }

    public var version: String
    /// Whether the BTM dump was read. Without it the list holds only the
    /// launchd folders' jobs.
    public var includesDump: Bool
    /// Why the dump was asked for but not used, if it was (SW-16).
    public var dumpProblem: String?
    public var groups: [Group]
    public var dumpWarnings: [String]
    public var launchdProblems: [Problem]
    /// Items of other users on this Mac, left out (SW-15).
    public var otherUsersItemCount: Int

    public init(_ inventory: Inventory) {
        version = Stowaway.version
        includesDump = inventory.includesDump
        dumpProblem = inventory.dumpProblem?.description
        groups = inventory.groups.map { group in
            Group(owner: group.owner.map(Owner.init), items: group.items.map(Item.init))
        }
        dumpWarnings = inventory.dumpWarnings
        launchdProblems = inventory.launchdProblems.map { Problem(path: $0.path, reason: $0.reason) }
        otherUsersItemCount = inventory.otherUsersItemCount
    }

    public var itemCount: Int { groups.reduce(0) { $0 + $1.items.count } }

    public func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(self), as: UTF8.self) + "\n"
    }

    /// Read what `json()` wrote.
    public static func decode(_ data: Data) throws -> ListReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ListReport.self, from: data)
    }

    /// Grouped by owner, one line per item: name, kind, state, file.
    public func text() -> String {
        var lines: [String] = []
        let count = "\(itemCount) background item\(itemCount == 1 ? "" : "s")"
        if includesDump {
            lines.append("\(count).")
        } else if let dumpProblem {
            lines.append("The full list couldn't be read: \(dumpProblem).")
            lines.append("\(count) in the launchd folders only; items registered from inside apps aren't shown.")
        } else {
            lines.append("\(count) in the launchd folders. Items registered from inside apps aren't shown:")
            lines.append("run `stowaway list --all` for everything (it asks for an admin password).")
        }
        let nameWidth = min(36, groups.flatMap(\.items).map(\.name.count).max() ?? 0)
        let kindWidth = groups.flatMap(\.items).map { kindLabel($0).count }.max() ?? 0
        let scopeWidth = groups.flatMap(\.items).map(\.scope.count).max() ?? 0
        let signerWidth = groups.flatMap(\.items).map { signerLabel($0).count }.max() ?? 0
        for group in groups {
            lines.append("")
            if let owner = group.owner {
                let guessed = group.items.allSatisfy { $0.ownerGuess != nil }
                lines.append("\(owner.name) (\(owner.kind)\(guessed ? ", guessed" : ""))")
            } else {
                lines.append("No known owner")
            }
            for item in group.items {
                let file = item.plist ?? item.bundle ?? item.executable ?? ""
                var line = "  " + pad(item.name, nameWidth) + "  " + pad(kindLabel(item), kindWidth) + "  " + pad(item.scope, scopeWidth) + "  " + pad(item.state, 8) + "  " + pad(item.running ?? "-", 11) + "  " + pad(signerLabel(item), signerWidth) + "  " + file
                if let problem = item.problem { line += " (\(problem))" }
                if !item.missing.isEmpty {
                    line += "  ← left behind: " + item.missing.map { "\($0.kind) gone (\($0.path))" }.joined(separator: ", ")
                }
                while line.hasSuffix(" ") { line.removeLast() }
                lines.append(line)
                var summary = item.summary
                if let lastUsed = item.lastUsed { summary += " Last ran \(day(lastUsed))." }
                lines.append("      " + summary)
                if let known = item.known {
                    lines.append("      \(known.name): \(known.does) If removed: \(known.ifRemoved)")
                    if known.signerMatches == false {
                        lines.append("      ! Signed by someone other than the usual maker of \(known.name); look closer before trusting it.")
                    }
                }
            }
        }
        if !launchdProblems.isEmpty {
            lines.append("")
            lines.append("Files in the launchd folders that aren't jobs:")
            for problem in launchdProblems { lines.append("  \(problem.path): \(problem.reason)") }
        }
        if otherUsersItemCount > 0 {
            lines.append("")
            lines.append(otherUsersItemCount == 1
                ? "1 item of another user on this Mac isn't shown."
                : "\(otherUsersItemCount) items of other users on this Mac aren't shown.")
        }
        if !dumpWarnings.isEmpty {
            lines.append("")
            lines.append("\(dumpWarnings.count) line\(dumpWarnings.count == 1 ? "" : "s") of the BTM dump couldn't be read; see --json.")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// "2026-12-08", in the Mac's time zone.
    private func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// At most 30 characters, so the paths stay on screen.
    private func signerLabel(_ item: Item) -> String {
        guard let label = item.signer?.label else { return "-" }
        return label.count > 30 ? String(label.prefix(29)) + "…" : label
    }

    private func kindLabel(_ item: Item) -> String {
        switch item.kind {
        case "app": "opens at login"
        case "agent", "daemon": item.legacy ? "legacy \(item.kind)" : item.kind
        default: item.kind
        }
    }
}

extension ListReport.Owner {
    init(_ owner: ItemOwner) {
        self.init(identifier: owner.identifier, name: owner.name,
                  kind: owner.kind.word,
                  bundleIdentifier: owner.bundleIdentifier, appPath: owner.appPath,
                  teamIdentifier: owner.teamIdentifier)
    }
}

extension ListReport.Item {
    init(_ item: BackgroundItem) {
        let state: String
        if let disposition = item.disposition {
            state = !disposition.isAllowed ? "off" : disposition.isEnabled ? "on" : "disabled"
        } else if item.job?.disabledInPlist == true {
            state = "disabled"
        } else {
            state = "unknown"
        }
        let source = switch item.source {
        case .both: "both"
        case .btmOnly: "btm"
        case .launchdOnly: "launchd"
        }
        let scope = switch item.scope {
        case .user: "user"
        case .allUsers: "all users"
        case .system: "system"
        }
        self.init(id: item.id, name: item.name, kind: item.kind.word, legacy: item.isLegacy, scope: scope, state: state,
                  source: source, uids: item.uids, plist: item.plistPath, executable: item.executablePath,
                  bundle: item.bundlePath, problem: item.plistProblem,
                  ownerGuess: item.ownerGuess.map {
                      switch $0 {
                      case .programInsideApp: "program inside the app"
                      case .labelMatchesApp: "label matches the app"
                      }
                  },
                  missing: item.missingFiles.map { missing in
                      let kind = switch missing.kind {
                      case .app: "app"
                      case .program: "program"
                      case .plist: "plist"
                      case .bundle: "bundle"
                      }
                      return ListReport.Missing(kind: kind, path: missing.path)
                  },
                  signer: item.signature.map { signature in
                      let kind = switch signature.kind {
                      case .apple: "apple"
                      case .appStore: "app store"
                      case .developerID: "developer id"
                      case .otherCertificate: "other certificate"
                      case .adHoc: "ad hoc"
                      case .unsigned: "unsigned"
                      case .unreadable: "unreadable"
                      }
                      return ListReport.Signer(kind: kind, team: signature.teamIdentifier, developer: signature.developerName,
                                               certificate: signature.certificateName)
                  },
                  summary: item.summary,
                  running: item.runState.map {
                      switch $0 {
                      case .running: "running"
                      case .notRunning: "not running"
                      case .notLoaded: "not loaded"
                      }
                  },
                  pid: item.runState.flatMap { if case let .running(pid) = $0 { pid } else { nil } },
                  lastUsed: item.lastUsed,
                  known: item.known.map {
                      ListReport.Known(id: $0.item.id, name: $0.item.name, does: $0.item.does, ifRemoved: $0.item.ifRemoved,
                                       signerMatches: $0.signerMatches, sources: $0.item.sources)
                  })
    }
}

extension ItemOwner.Kind {
    public var word: String {
        switch self {
        case .app: "app"
        case .developer: "developer"
        case .unidentifiedDeveloper: "unidentified developer"
        }
    }
}

extension BTMItemType.Kind {
    /// The word `sfltool dumpbtm` uses for this kind.
    public var word: String {
        switch self {
        case .app: "app"
        case .loginItem: "login item"
        case .agent: "agent"
        case .daemon: "daemon"
        case .developer: "developer"
        case .spotlight: "spotlight"
        case .quickLook: "quicklook"
        case .backgroundAppRefresh: "background app refresh"
        case .unknown: "unknown"
        }
    }
}

private func pad(_ text: String, _ width: Int) -> String {
    text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
}

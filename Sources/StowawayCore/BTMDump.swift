import Foundation

/// What `sfltool dumpbtm` prints: the Background Task Management records
/// behind System Settings → General → Login Items & Extensions, grouped by
/// user. The format is meant for people and undocumented (SW-10), so
/// `BTMDump.parse` never fails: lines it can't read become `warnings`, and
/// fields it doesn't know are kept in `BTMRecord.otherFields`.
public struct BTMDump: Sendable, Equatable {
    public var groups: [BTMUserGroup]
    /// Lines that couldn't be read, with their line numbers.
    public var warnings: [String]

    public init(groups: [BTMUserGroup] = [], warnings: [String] = []) {
        self.groups = groups
        self.warnings = warnings
    }

    /// Every record in every group.
    public var records: [BTMRecord] { groups.flatMap(\.records) }
}

/// One "Records for UID n" block. On a real Mac there are three: `-2`
/// (nobody, used for system-wide items), `0` (root) and the user's own.
public struct BTMUserGroup: Sendable, Equatable {
    public var uid: Int
    public var uuid: String
    public var serviceManagementMigrated: Bool?
    public var launchServicesRegistered: Bool?
    public var records: [BTMRecord]
    /// Header lines other than the two above, by name.
    public var otherFields: [String: String]

    public init(uid: Int, uuid: String, serviceManagementMigrated: Bool? = nil,
                launchServicesRegistered: Bool? = nil, records: [BTMRecord] = [],
                otherFields: [String: String] = [:]) {
        self.uid = uid
        self.uuid = uuid
        self.serviceManagementMigrated = serviceManagementMigrated
        self.launchServicesRegistered = launchServicesRegistered
        self.records = records
        self.otherFields = otherFields
    }
}

/// One record ("#3:" and the fields under it). `(null)` values are `nil`.
public struct BTMRecord: Sendable, Equatable {
    public var uuid: String?
    public var name: String?
    public var developerName: String?
    public var teamIdentifier: String?
    public var type: BTMItemType?
    public var flags: BTMFlags?
    public var disposition: BTMDisposition?
    /// Unique within the dump: the type's value, a dot and an ID
    /// (`16.com.example.daemon`), or a developer's name for developer records.
    public var identifier: String?
    /// An app, a plist, or a path inside the parent app (`Contents/Library/…`).
    public var url: String?
    public var executablePath: String?
    public var generation: Int?
    public var lastUse: Date?
    public var bundleIdentifier: String?
    /// The identifier of the app or developer this record belongs to.
    public var parentIdentifier: String?
    /// For apps and developers: the identifiers of the records under them.
    public var embeddedItemIdentifiers: [String]
    /// Fields this parser doesn't know, by name, so nothing is lost.
    public var otherFields: [String: String]

    public init(uuid: String? = nil, name: String? = nil, developerName: String? = nil,
                teamIdentifier: String? = nil, type: BTMItemType? = nil, flags: BTMFlags? = nil,
                disposition: BTMDisposition? = nil, identifier: String? = nil, url: String? = nil,
                executablePath: String? = nil, generation: Int? = nil, lastUse: Date? = nil,
                bundleIdentifier: String? = nil, parentIdentifier: String? = nil,
                embeddedItemIdentifiers: [String] = [], otherFields: [String: String] = [:]) {
        self.uuid = uuid
        self.name = name
        self.developerName = developerName
        self.teamIdentifier = teamIdentifier
        self.type = type
        self.flags = flags
        self.disposition = disposition
        self.identifier = identifier
        self.url = url
        self.executablePath = executablePath
        self.generation = generation
        self.lastUse = lastUse
        self.bundleIdentifier = bundleIdentifier
        self.parentIdentifier = parentIdentifier
        self.embeddedItemIdentifiers = embeddedItemIdentifiers
        self.otherFields = otherFields
    }
}

/// A record's type, e.g. `legacy daemon (0x10010)`.
public struct BTMItemType: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case app, loginItem, agent, daemon, developer, spotlight, quickLook
        case backgroundAppRefresh
        case unknown
    }

    /// The name as printed, e.g. "legacy daemon".
    public var name: String
    /// The number in brackets, if there was one.
    public var rawValue: Int?

    public init(name: String, rawValue: Int?) {
        self.name = name
        self.rawValue = rawValue
    }

    static let legacyBit = 0x10000

    /// Legacy items are plist files in the LaunchAgents and LaunchDaemons
    /// folders, rather than ones registered from inside an app.
    public var isLegacy: Bool {
        if let rawValue { return rawValue & Self.legacyBit != 0 }
        return name.hasPrefix("legacy ")
    }

    public var kind: Kind {
        if let rawValue {
            switch rawValue & ~Self.legacyBit {
            case 0x2: return .app
            case 0x4: return .loginItem
            case 0x8: return .agent
            case 0x10: return .daemon
            case 0x20: return .developer
            case 0x40: return .spotlight
            case 0x800: return .quickLook
            case 0x1000: return .backgroundAppRefresh
            default: break
            }
        }
        // No number, or one we don't know: go by the name.
        switch name.replacingOccurrences(of: "legacy ", with: "") {
        case "app": return .app
        case "login item": return .loginItem
        case "agent": return .agent
        case "daemon": return .daemon
        case "developer": return .developer
        case "spotlight": return .spotlight
        case "quicklook": return .quickLook
        case "background app refresh": return .backgroundAppRefresh
        default: return .unknown
        }
    }
}

/// A record's flags, e.g. `[ legacy ] (0x1)`.
public struct BTMFlags: Sendable, Equatable {
    public var names: [String]
    public var rawValue: Int?

    public init(names: [String], rawValue: Int?) {
        self.names = names
        self.rawValue = rawValue
    }

    public var isLegacy: Bool { names.contains("legacy") }
    public var isSandboxed: Bool { names.contains("sandboxed") }
}

/// A record's state, e.g. `[enabled, allowed, notified] (0xb)`.
/// "Allowed" is the switch in System Settings.
public struct BTMDisposition: Sendable, Equatable {
    public var names: [String]
    public var rawValue: Int?

    public init(names: [String], rawValue: Int?) {
        self.names = names
        self.rawValue = rawValue
    }

    // Bits seen on macOS 27.2: 0xb = enabled, allowed, notified;
    // 0x2 = disabled, allowed, not notified; 0x9 = enabled, disallowed, notified.
    static let enabledBit = 0x1
    static let allowedBit = 0x2
    static let notifiedBit = 0x8

    public var isEnabled: Bool { flag(Self.enabledBit, on: "enabled", off: "disabled") }
    public var isAllowed: Bool { flag(Self.allowedBit, on: "allowed", off: "disallowed") }
    /// Whether macOS has told the user about it ("Background Items Added").
    public var isNotified: Bool { flag(Self.notifiedBit, on: "notified", off: "not notified") }

    private func flag(_ bit: Int, on: String, off: String) -> Bool {
        if let rawValue { return rawValue & bit != 0 }
        if names.contains(off) { return false }
        return names.contains(on)
    }
}

// MARK: - Parsing

extension BTMDump {
    /// Read `sfltool dumpbtm` output. Never throws; see `warnings`.
    public static func parse(_ text: String) -> BTMDump {
        var parser = Parser()
        // Any line ending: in Swift "\r\n" is one Character, so splitting
        // on "\n" alone would leave Windows-style text in one piece.
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            parser.read(line, number: index + 1)
        }
        return parser.finish()
    }
}

private struct Parser {
    var dump = BTMDump()
    var group: BTMUserGroup?
    var record: BTMRecord?
    /// After "Embedded Item Identifiers:", until a blank line or the next field.
    var inEmbeddedList = false

    mutating func read(_ line: Substring, number: Int) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            inEmbeddedList = false
            return
        }
        if trimmed.allSatisfy({ $0 == "=" }) || trimmed == "Items:" { return }

        if trimmed.hasPrefix("Records for UID ") {
            startGroup(trimmed, number: number)
            return
        }
        // " #3:" starts a record; "    #1: some.id" is an embedded list entry.
        if trimmed.hasPrefix("#"), let colon = trimmed.firstIndex(of: ":"),
           Int(trimmed[trimmed.index(after: trimmed.startIndex)..<colon]) != nil {
            let rest = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if rest.isEmpty {
                startRecord(number: number)
            } else if inEmbeddedList, record != nil {
                record?.embeddedItemIdentifiers.append(rest)
            } else {
                warn(number, line, "a list entry outside a list")
            }
            return
        }
        if trimmed == "Embedded Item Identifiers:" {
            if record == nil { warn(number, line, "a list outside a record") }
            inEmbeddedList = true
            return
        }
        guard let separator = trimmed.range(of: ": ") ?? (trimmed.hasSuffix(":") ? trimmed.range(of: ":", options: .backwards) : nil) else {
            warn(number, line, "not a field")
            return
        }
        inEmbeddedList = false
        let key = String(trimmed[..<separator.lowerBound])
        let value = String(trimmed[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
        if record != nil {
            setRecordField(key, value)
        } else if group != nil {
            setGroupField(key, value)
        } else {
            warn(number, line, "a field before any \"Records for UID\" line")
        }
    }

    mutating func finish() -> BTMDump {
        endGroup()
        return dump
    }

    private mutating func startGroup(_ line: String, number: Int) {
        endGroup()
        // "Records for UID 501 : 9525AF75-…"
        let rest = line.dropFirst("Records for UID ".count)
        let parts = rest.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let uid = parts.first.flatMap({ Int($0) }) else {
            warn(number, Substring(line), "a user group without a user ID")
            group = BTMUserGroup(uid: Int.min, uuid: parts.count > 1 ? parts[1] : "")
            return
        }
        group = BTMUserGroup(uid: uid, uuid: parts.count > 1 ? parts[1] : "")
    }

    private mutating func endGroup() {
        endRecord()
        if let group { dump.groups.append(group) }
        group = nil
    }

    private mutating func startRecord(number: Int) {
        endRecord()
        if group == nil {
            warn(number, "", "a record before any \"Records for UID\" line")
            // Keep it anyway, in a group of its own.
            group = BTMUserGroup(uid: Int.min, uuid: "")
        }
        record = BTMRecord()
    }

    private mutating func endRecord() {
        if let record { group?.records.append(record) }
        record = nil
        inEmbeddedList = false
    }

    private mutating func setGroupField(_ key: String, _ value: String) {
        switch key {
        case "ServiceManagement migrated": group?.serviceManagementMigrated = Bool(value)
        case "LaunchServices registered": group?.launchServicesRegistered = Bool(value)
        default: group?.otherFields[key] = value
        }
    }

    private mutating func setRecordField(_ key: String, _ value: String) {
        let text: String? = value == "(null)" || value.isEmpty ? nil : value
        switch key {
        case "UUID": record?.uuid = text
        case "Name": record?.name = text
        case "Developer Name": record?.developerName = text
        case "Team Identifier": record?.teamIdentifier = text
        case "Type": record?.type = text.map { let (n, r) = nameAndNumber($0); return BTMItemType(name: n, rawValue: r) }
        case "Flags": record?.flags = text.map { let (n, r) = listAndNumber($0); return BTMFlags(names: n, rawValue: r) }
        case "Disposition": record?.disposition = text.map { let (n, r) = listAndNumber($0); return BTMDisposition(names: n, rawValue: r) }
        case "Identifier": record?.identifier = text
        case "URL": record?.url = text
        case "Executable Path": record?.executablePath = text
        case "Generation": record?.generation = text.flatMap { Int($0) }
        case "Last Use": record?.lastUse = text.flatMap(parseDate)
        case "Bundle Identifier": record?.bundleIdentifier = text
        case "Parent Identifier": record?.parentIdentifier = text
        default: record?.otherFields[key] = value
        }
    }

    private mutating func warn(_ number: Int, _ line: Substring, _ why: String) {
        let shown = line.trimmingCharacters(in: .whitespaces)
        dump.warnings.append("line \(number): \(why)" + (shown.isEmpty ? "" : ": \(shown)"))
    }
}

/// "legacy daemon (0x10010)" → ("legacy daemon", 0x10010).
private func nameAndNumber(_ value: String) -> (String, Int?) {
    guard value.hasSuffix(")"), let open = value.range(of: " (", options: .backwards) else {
        return (value, nil)
    }
    let number = value[open.upperBound..<value.index(before: value.endIndex)]
    return (String(value[..<open.lowerBound]), parseNumber(number))
}

/// "[enabled, allowed, notified] (0xb)" → (["enabled", "allowed", "notified"], 0xb).
private func listAndNumber(_ value: String) -> ([String], Int?) {
    let (list, number) = nameAndNumber(value)
    let inside = list.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
    let names = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return (names, number)
}

private func parseNumber(_ text: Substring) -> Int? {
    if text.hasPrefix("0x") { return Int(text.dropFirst(2), radix: 16) }
    return Int(text)
}

/// "2026-12-08 21:29:50+03:00"
private func parseDate(_ text: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ssxxx"
    return formatter.date(from: text)
}

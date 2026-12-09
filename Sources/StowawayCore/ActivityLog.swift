import Foundation

/// One change Stowaway made (SW-48): what, to which item, and when.
public struct Activity: Sendable, Equatable, Codable, Identifiable {
    public enum Action: String, Sendable, Equatable, Codable {
        case switchedOff, switchedOn, removed, restored
    }

    public var date: Date
    public var action: Action
    public var title: String
    public var label: String
    /// `gui/<uid>` or `system`.
    public var domain: String
    /// The app or developer it belongs to, when known.
    public var ownerName: String?
    /// Anything that didn't go fully to plan, in plain words.
    public var note: String?

    public init(date: Date, action: Action, title: String, label: String, domain: String,
                ownerName: String? = nil, note: String? = nil) {
        self.ownerName = ownerName
        self.date = date
        self.action = action
        self.title = title
        self.label = label
        self.domain = domain
        self.note = note
    }

    public var id: String { "\(date.timeIntervalSince1970) \(action.rawValue) \(domain) \(label)" }

    /// "Switched off", "Removed"…
    public var actionName: String {
        switch action {
        case .switchedOff: "Switched off"
        case .switchedOn: "Switched on"
        case .removed: "Removed"
        case .restored: "Restored"
        }
    }

    public init(_ plan: SwitchPlan, title: String, ownerName: String?, date: Date = Date()) {
        self.init(date: date, action: plan.direction == .off ? .switchedOff : .switchedOn, title: title,
                  label: plan.label, domain: plan.domain, ownerName: ownerName)
    }

    public init(_ plan: RemovalPlan, date: Date = Date()) {
        self.init(date: date, action: .removed, title: plan.title, label: plan.label, domain: plan.domain,
                  ownerName: plan.ownerName)
    }

    public init(restored entry: RemovedItem, _ outcome: RestoreOutcome, date: Date = Date()) {
        let note: String? = switch outcome {
        case .backButNotLoaded: "Back in place, but not loaded: it starts at the next login."
        case .backAndStillOff: "Back in place, and still switched off, as it was when it was removed."
        case .done, .cancelled, .failed: nil
        }
        self.init(date: date, action: .restored, title: entry.title, label: entry.label, domain: entry.domain,
                  ownerName: entry.ownerName, note: note)
    }
}

/// The record of what Stowaway changed (SW-48), newest first, kept as JSON
/// in Stowaway's own folder. It's only for the user to read: nothing acts
/// on it, root least of all.
public enum ActivityLog {
    /// Older entries drop off past this many.
    public static let limit = 500

    public static func path(home: String) -> String {
        home + "/Library/Application Support/Stowaway/Activity.json"
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Everything recorded, newest first. Missing or unreadable: nothing.
    public static func read(on system: System) -> [Activity] {
        guard let data = system.contents(atPath: path(home: system.homeDirectory)),
              let entries = try? decoder.decode([Activity].self, from: data) else { return [] }
        return entries.sorted { $0.date > $1.date }
    }

    /// Add one at the top. A log that can't be read is kept beside the new
    /// one, as `Activity.json.unreadable`, rather than thrown away.
    public static func record(_ activity: Activity, on system: System) throws {
        let file = path(home: system.homeDirectory)
        try system.createDirectory(atPath: (file as NSString).deletingLastPathComponent)
        var entries: [Activity] = []
        if let data = system.contents(atPath: file) {
            if let read = try? decoder.decode([Activity].self, from: data) {
                entries = read
            } else {
                let aside = file + ".unreadable"
                if system.fileExists(atPath: aside) { try? system.removeItem(atPath: aside) }
                try system.moveItem(atPath: file, toPath: aside)
            }
        }
        entries.insert(activity, at: 0)
        entries.sort { $0.date > $1.date }
        try system.writeFile(encoder.encode(Array(entries.prefix(limit))), atPath: file)
    }
}

/// "Usage · Helper Updater": whose it is, then the item's title, for History
/// and the Removed list, the way the window lists apps first. Just the title when the owner is unknown or has the
/// same name (unsigned items are grouped under their own name).
public func titleWithOwner(_ title: String, _ ownerName: String?) -> String {
    guard let ownerName, !ownerName.isEmpty, ownerName != title else { return title }
    return "\(ownerName) · \(title)"
}

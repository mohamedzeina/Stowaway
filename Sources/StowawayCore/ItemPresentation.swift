import Foundation

/// What the window shows for an item at a glance (SW-37, Settings-style
/// cards): a short tag, a status, and a few plain facts.
extension BackgroundItem {
    /// One or two words for the row: "At login", "Every 6 hours",
    /// "Always on", "On demand".
    public var tag: String {
        switch kind {
        case .app, .loginItem: return "At login"
        case .spotlight: return "Spotlight"
        case .quickLook: return "Quick Look"
        case .backgroundAppRefresh: return "Refresh"
        case .developer, .unknown: return "Other"
        case .agent, .daemon: break
        }
        guard let job else { return "In background" }
        if job.keepAlive == .always { return "Always on" }
        if let interval = job.startInterval, interval > 0 {
            return switch interval {
            case 3600: "Hourly"
            case 86400: "Daily"
            default: "Every \(duration(interval))"
            }
        }
        if job.hasCalendarSchedule { return "Scheduled" }
        if job.runAtLoad { return kind == .daemon || scope == .system ? "At startup" : "At login" }
        if !job.watchedPaths.isEmpty { return "On file change" }
        if case .when = job.keepAlive { return "When needed" }
        return job.otherKeys.contains { ["MachServices", "Sockets", "LaunchEvents"].contains($0) } ? "On demand" : "Manual"
    }

    /// The one status the row and the detail header show.
    public enum Status: Sendable, Equatable {
        case running, off, notRunning, notLoaded, unknown

        public var label: String {
            switch self {
            case .running: "Running"
            case .off: "Off"
            case .notRunning: "Not running"
            case .notLoaded: "Not loaded"
            case .unknown: "Unknown"
            }
        }
    }

    /// Off wins over running: a switched-off item that's still running
    /// stops at the next login.
    public var status: Status {
        if switchState == .off { return .off }
        return switch runState {
        case .running?: .running
        case .notRunning?: .notRunning
        case .notLoaded?: .notLoaded
        case nil: .unknown
        }
    }

    /// Who it runs for, in two or three words.
    public var runsFor: String {
        switch scope {
        case .user: "You"
        case .allUsers: "Every user"
        case .system: "The whole Mac"
        }
    }

    /// Who signed it, in a few words.
    public var signedBy: String {
        switch signature?.kind {
        case .apple?: "Apple"
        case .unsigned?: "Not signed"
        case .adHoc?: "No developer (ad hoc)"
        case .unreadable?, nil: "Couldn't check"
        case .appStore?, .developerID?, .otherCertificate?: signature?.developerName ?? "A developer certificate"
        }
    }

    /// A plain description for the detail pane: the known item's, or what
    /// its name suggests. `nil` when the key facts already say everything.
    public var plainDescription: String? {
        if let known { return known.item.does }
        return looksLikeUpdater ? "Its name suggests it checks for updates." : nil
    }

    /// The facts the detail pane leads with; the rest is under Technical
    /// details.
    public func keyFacts(relativeTo now: Date = Date()) -> [(label: String, value: String)] {
        var facts: [(String, String)] = [("When", schedule), ("Runs for", runsFor), ("Signed by", signedBy)]
        if let lastUsed {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.unitsStyle = .full
            facts.append(("Last ran", formatter.localizedString(for: lastUsed, relativeTo: now)))
        }
        return facts
    }
}

extension ItemGroup: Identifiable {
    /// Stable across reloads: the owner's identifier, plus the item for the
    /// groups an unidentified developer is split into.
    public var id: String {
        guard let owner else { return "no-owner" }
        guard owner.kind == .unidentifiedDeveloper else { return owner.identifier }
        return owner.identifier + "/" + (items.first?.id ?? "")
    }
}

/// What to know about an item that belongs to its app (SW-45), for the
/// detail pane: why it can only be switched off, or where an app that opens
/// at login is set.
public struct AppNote: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        /// Show the app in Finder, to remove it from there.
        case revealApp(String)
        case openLoginItemsSettings
    }

    public var text: String
    public var action: Action?
}

extension BackgroundItem {
    public func appNote(owner: ItemOwner?) -> AppNote? {
        if kind == .app {
            return AppNote(text: "\(name) opens when you log in. That's set in Login Items & Extensions in System Settings, "
                           + "or in \(name)'s own settings.", action: .openLoginItemsSettings)
        }
        guard isInsideApp, !isProtected else { return nil }
        // Its app is gone: the left-behind warning says what that means.
        if let path = owner?.appPath, isGone(path) { return nil }
        let app = owner?.kind == .app ? owner?.name : nil
        let appPath = owner?.appPath
        let text = "It's part of \(app ?? "its app"), which registers it again whenever it runs. "
            + "You can switch it off here, but not remove it on its own: to get rid of it, remove \(app ?? "the app")."
        return AppNote(text: text, action: app != nil ? appPath.map(AppNote.Action.revealApp) : nil)
    }
}

import Foundation

/// The facts a list row shows at a glance (SW-30), worked out here so the
/// app and `stowaway list` agree and the logic is tested.
public enum ItemBadge: Sendable, Equatable, CaseIterable {
    /// Its app, program, plist or bundle is gone (SW-22).
    case leftBehind
    /// It has a known label but isn't signed by that maker (SW-25).
    case unexpectedSigner
    case unsigned
    /// Signed without a certificate: no developer stands behind it.
    case adHoc
    /// Runs as root for the whole Mac; changing it needs an admin password.
    case runsAsRoot

    public var label: String {
        switch self {
        case .leftBehind: "Left behind"
        case .unexpectedSigner: "Unexpected signer"
        case .unsigned: "Unsigned"
        case .adHoc: "Ad hoc"
        case .runsAsRoot: "Runs as root"
        }
    }

    /// One sentence for the badge's tooltip and VoiceOver.
    public var explanation: String {
        switch self {
        case .leftBehind: "Something it needs is gone: its app, program or file."
        case .unexpectedSigner: "Its name matches a well-known item, but someone else signed it."
        case .unsigned: "Its program isn't signed, so no developer stands behind it."
        case .adHoc: "Signed without a developer certificate, as local builds and Homebrew programs are."
        case .runsAsRoot: "Runs as root for the whole Mac; changing it needs an administrator password."
        }
    }

    /// Worth a closer look, rather than just a fact.
    public var isWarning: Bool { [.leftBehind, .unexpectedSigner, .unsigned].contains(self) }
}

/// The System Settings switch, as far as Stowaway knows it.
public enum SwitchState: Sendable, Equatable {
    /// Allowed and enabled.
    case on
    /// Switched off: in System Settings ("disallowed"), or with `launchctl disable` (SW-41).
    case off
    /// Allowed, but not enabled: registered without being started.
    case disabled
    /// Not in the BTM dump, so only the plist is known.
    case unknown

    public var label: String {
        switch self {
        case .on: "on"
        case .off: "off"
        case .disabled: "disabled"
        case .unknown: "unknown"
        }
    }
}

extension BackgroundItem {
    /// Badges, most important first.
    public var badges: [ItemBadge] {
        var badges: [ItemBadge] = []
        if isOrphan { badges.append(.leftBehind) }
        if known?.signerMatches == false { badges.append(.unexpectedSigner) }
        switch signature?.kind {
        case .unsigned?: badges.append(.unsigned)
        case .adHoc?: badges.append(.adHoc)
        default: break
        }
        if scope == .system { badges.append(.runsAsRoot) }
        return badges
    }

    public var switchState: SwitchState {
        // Switched off with launchctl (SW-41): launchd won't load it.
        if launchdOverride == false { return .off }
        if let disposition {
            return !disposition.isAllowed ? .off : disposition.isEnabled ? .on : .disabled
        }
        return job?.disabledInPlist == true ? .disabled : .unknown
    }
}

extension ItemGroup {
    /// The group's heading: the owner's name, or "No known owner".
    public var title: String { owner?.name ?? "No known owner" }

    /// "App", "Developer", "Unidentified developer", with "(guessed)" when
    /// every item's owner was guessed.
    public var subtitle: String? {
        guard let owner else { return nil }
        let kind = switch owner.kind {
        case .app: "App"
        case .developer: "Developer"
        case .unidentifiedDeveloper: "Unidentified developer"
        }
        return items.allSatisfy { $0.ownerGuess != nil } ? "\(kind) (guessed)" : kind
    }
}

extension Inventory {
    /// The line above the list: what was read, and what's missing (SW-16, SW-17).
    public var statusLine: String {
        let count = "\(items.count) background item\(items.count == 1 ? "" : "s")"
        if let dumpProblem {
            return "The full list couldn't be read (\(dumpProblem)). Showing the \(count) in the launchd folders."
        }
        if !includesDump {
            return "Showing the \(count) Stowaway can read without a password. Items inside apps aren't listed yet."
        }
        return "\(count), as System Settings lists them."
    }
}

extension BTMItemType.Kind {
    /// For people: "Login item", "Spotlight plug-in".
    public var displayName: String {
        switch self {
        case .app: "Opens at login"
        case .loginItem: "Login item"
        case .agent: "Agent"
        case .daemon: "Daemon"
        case .developer: "Developer"
        case .spotlight: "Spotlight plug-in"
        case .quickLook: "Quick Look plug-in"
        case .backgroundAppRefresh: "Background app refresh"
        case .unknown: "Unknown kind"
        }
    }
}

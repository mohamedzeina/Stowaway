import Foundation

/// An app on this Mac (SW-20).
public struct AppInfo: Sendable, Equatable {
    public var path: String
    public var bundleIdentifier: String?
    /// The name Finder and System Settings show: "Zoom" for `zoom.us.app`.
    public var name: String

    public init(path: String, bundleIdentifier: String?, name: String) {
        self.path = path
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

/// The apps `Inventory.merge` can name owners from. A value with lookups,
/// so tests can build one from a list.
public struct AppCatalog: Sendable {
    /// Apps in the Applications folders, which owners are guessed from.
    public var installed: [AppInfo]
    private let atPath: @Sendable (String) -> AppInfo?
    private let withBundleIdentifier: @Sendable (String) -> AppInfo?

    public init(installed: [AppInfo] = [],
                atPath: @escaping @Sendable (String) -> AppInfo? = { _ in nil },
                withBundleIdentifier: @escaping @Sendable (String) -> AppInfo? = { _ in nil }) {
        self.installed = installed
        self.atPath = atPath
        self.withBundleIdentifier = withBundleIdentifier
    }

    /// No apps at all: owners keep the names in the dump.
    public static let none = AppCatalog()

    /// What `system` knows about apps.
    public init(_ system: System) {
        self.init(installed: system.installedApps(),
                  atPath: { system.appInfo(atPath: $0) },
                  withBundleIdentifier: { id in system.applicationPath(forBundleIdentifier: id).flatMap { system.appInfo(atPath: $0) } })
    }

    public func app(atPath path: String) -> AppInfo? {
        installed.first { $0.path == path } ?? atPath(path)
    }

    public func app(bundleIdentifier: String) -> AppInfo? {
        installed.first { $0.bundleIdentifier == bundleIdentifier } ?? withBundleIdentifier(bundleIdentifier)
    }

    /// The installed app an item without a recorded owner most likely
    /// belongs to, and why; `nil` when there's no clear answer.
    func guessOwner(executable: String?, label: String?) -> (AppInfo, OwnerGuess)? {
        // 1. The program is inside an installed app: /Applications/zoom.us.app/Contents/….
        if let executable, let outer = outermostApp(in: executable),
           let app = installed.first(where: { $0.path == outer }) {
            return (app, .programInsideApp)
        }
        // 2. The label starts like exactly one app's bundle identifier, in
        //    at least two parts: com.docker.socket → com.docker.docker.
        guard let label else { return nil }
        let parts = label.split(separator: ".")
        let scored = installed.compactMap { app -> (AppInfo, Int)? in
            guard let id = app.bundleIdentifier else { return nil }
            let shared = zip(parts, id.split(separator: ".")).prefix { $0.0.lowercased() == $0.1.lowercased() }.count
            return shared >= 2 ? (app, shared) : nil
        }
        guard let best = scored.map(\.1).max() else { return nil }
        let winners = scored.filter { $0.1 == best }
        // Several apps from one company (com.google.Chrome, com.google.drivefs): don't guess.
        guard winners.count == 1 else { return nil }
        return (winners[0].0, .labelMatchesApp)
    }
}

/// How an item's owner was found when no BTM record says (SW-20).
public enum OwnerGuess: Sendable, Equatable {
    /// The program it runs is inside the app.
    case programInsideApp
    /// Its label starts like the app's bundle identifier.
    case labelMatchesApp
}

/// "/Applications/EA app.app/Contents/Applications/Agent.app/Contents/MacOS/Agent"
/// → "/Applications/EA app.app".
func outermostApp(in path: String) -> String? {
    guard let range = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app", options: .backwards) : nil) else {
        return nil
    }
    return String(path[..<range.lowerBound]) + ".app"
}

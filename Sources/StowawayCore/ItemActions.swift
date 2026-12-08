import Foundation

/// What the window can do with an item without changing anything (SW-33):
/// show its file in Finder, copy its paths or label, and open the System
/// Settings pane that lists it.
public struct ItemActions: Sendable, Equatable {
    /// A value to put on the clipboard, with the menu title for it.
    public struct Copyable: Sendable, Equatable {
        public var title: String
        public var value: String

        public init(_ title: String, _ value: String) {
            self.title = title
            self.value = value
        }
    }

    /// The file to select in Finder: the plist, else the bundle, else the
    /// program, skipping any that are gone. Nil when all of them are.
    public var revealPath: String?
    /// The paths and label, each once, in that order.
    public var copyables: [Copyable]

    /// System Settings → General → Login Items & Extensions.
    public static let loginItemsSettingsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
}

extension BackgroundItem {
    public var actions: ItemActions {
        let candidates: [(String, String?)] = [
            ("Copy Plist Path", plistPath),
            ("Copy Bundle Path", bundlePath),
            ("Copy Program Path", executablePath),
        ]
        var copyables: [ItemActions.Copyable] = []
        var seen = Set<String>()
        for case let (title, value?) in candidates where !value.isEmpty && seen.insert(value).inserted {
            copyables.append(.init(title, value))
        }
        let reveal = copyables.map(\.value).first { !isGone($0) }
        if let label = launchdLabel, !label.isEmpty { copyables.append(.init("Copy Label", label)) }
        return ItemActions(revealPath: reveal, copyables: copyables)
    }

    /// Whether `path` is a missing file, or inside one (an app's contents
    /// aren't listed again once the app itself is gone).
    func isGone(_ path: String) -> Bool {
        missingFiles.contains { path == $0.path || path.hasPrefix($0.path.hasSuffix("/") ? $0.path : $0.path + "/") }
    }
}

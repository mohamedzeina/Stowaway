import Foundation

/// A small, curated list of common background items: what each does and
/// what removing it costs, with sources (SW-25). Kept in `KnownItems.json`.
public struct KnownItems: Sendable, Equatable, Codable {
    public struct Source: Sendable, Equatable, Codable {
        public var title: String
        public var url: String
        /// `vendor` (the maker's own docs), `forum` or `research`.
        public var kind: String
    }

    public struct Item: Sendable, Equatable, Codable {
        public var id: String
        public var name: String
        /// launchd labels; one ending in `*` matches by prefix.
        public var labels: [String]
        /// The maker's Team IDs, when known: an item with the label but
        /// another signer is flagged, since anyone can name a file `com.google.…`.
        public var teamIdentifiers: [String]?
        public var does: String
        public var ifRemoved: String
        public var sources: [Source]

        func matches(label: String) -> Bool {
            labels.contains { pattern in
                pattern.hasSuffix("*") ? label.hasPrefix(pattern.dropLast()) : label == pattern
            }
        }
    }

    /// When the list was last checked against its sources.
    public var checked: String
    public var note: String?
    public var items: [Item]

    public init(checked: String, note: String? = nil, items: [Item]) {
        self.checked = checked
        self.note = note
        self.items = items
    }

    public static func decode(_ data: Data) throws -> KnownItems {
        try JSONDecoder().decode(KnownItems.self, from: data)
    }

    /// The list that ships with Stowaway, or an empty one if its file can't
    /// be found or read: notes are a nicety, never a reason to fail.
    public static let bundled: KnownItems = {
        guard let url = resourceBundle?.url(forResource: "KnownItems", withExtension: "json"),
              let data = try? Data(contentsOf: url), let list = try? decode(data) else {
            return KnownItems(checked: "", items: [])
        }
        return list
    }()

    /// SwiftPM's resource bundle, looked for where `swift run` and
    /// `scripts/bundle-app.sh` put it. Unlike `Bundle.module`, a missing
    /// bundle doesn't stop the program.
    private static var resourceBundle: Bundle? {
        let name = "Stowaway_StowawayCore.bundle"
        let places = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent(),
                      // Tests: next to the test bundle that holds this code.
                      Bundle(for: BundleToken.self).bundleURL.deletingLastPathComponent()]
        for case let place? in places {
            if let bundle = Bundle(url: place.appendingPathComponent(name)) { return bundle }
        }
        return nil
    }

    /// The entry for a launchd label, if any.
    public func item(forLabel label: String) -> Item? {
        items.first { $0.matches(label: label) }
    }
}

private final class BundleToken {}

/// A background item recognized from the list.
public struct KnownMatch: Sendable, Equatable {
    public var item: KnownItems.Item
    /// `false` when the list knows the maker's Team ID and the item is
    /// signed by someone else; `nil` when that can't be told.
    public var signerMatches: Bool?
}

extension Inventory {
    /// The same inventory with `known` filled in for items whose launchd
    /// label is on `list`. Run after `readingSignatures` so the signer can
    /// be compared.
    public func identifyingKnownItems(_ list: KnownItems) -> Inventory {
        var inventory = self
        for g in inventory.groups.indices {
            for i in inventory.groups[g].items.indices {
                let item = inventory.groups[g].items[i]
                guard let label = item.launchdLabel, let entry = list.item(forLabel: label) else { continue }
                var signerMatches: Bool?
                if let teams = entry.teamIdentifiers, let signature = item.signature, signature.kind != .unreadable {
                    signerMatches = signature.teamIdentifier.map(teams.contains) ?? false
                }
                inventory.groups[g].items[i].known = KnownMatch(item: entry, signerMatches: signerMatches)
            }
        }
        return inventory
    }
}

import Foundation

/// Search text and filters for the list (SW-32). All of them must match.
public struct InventoryFilter: Sendable, Equatable {
    /// Matched against names, labels, owners, paths, signers and known-item
    /// names, ignoring case and accents. Each word must appear somewhere.
    public var text: String = ""
    /// Only items left behind by something that's gone (SW-22).
    public var leftBehindOnly = false
    /// Only unsigned or ad-hoc items: no developer stands behind them.
    public var unsignedOnly = false
    /// Hide items switched off, in System Settings or in their plist.
    public var switchedOnOnly = false
    /// Only items that run for every user or as root.
    public var systemWideOnly = false

    public init(text: String = "", leftBehindOnly: Bool = false, unsignedOnly: Bool = false,
                switchedOnOnly: Bool = false, systemWideOnly: Bool = false) {
        self.text = text
        self.leftBehindOnly = leftBehindOnly
        self.unsignedOnly = unsignedOnly
        self.switchedOnOnly = switchedOnOnly
        self.systemWideOnly = systemWideOnly
    }

    /// Whether anything is being filtered.
    public var isActive: Bool { !words.isEmpty || leftBehindOnly || unsignedOnly || switchedOnOnly || systemWideOnly }

    /// How many of the toggles are on, for the filter button's badge.
    public var toggleCount: Int { [leftBehindOnly, unsignedOnly, switchedOnOnly, systemWideOnly].filter { $0 }.count }

    var words: [String] {
        text.split(whereSeparator: \.isWhitespace).map { String($0) }
    }

    func passesToggles(_ item: BackgroundItem) -> Bool {
        if leftBehindOnly && !item.isOrphan { return false }
        if unsignedOnly && ![.unsigned, .adHoc].contains(item.signature?.kind) { return false }
        if switchedOnOnly && [.off, .disabled].contains(item.switchState) { return false }
        if systemWideOnly && item.scope == .user { return false }
        return true
    }
}

extension BackgroundItem {
    /// Everything a search looks through.
    var searchableText: [String] {
        [name, title, launchdLabel, record?.identifier, plistPath, executablePath, bundlePath,
         signature?.developerName, signature?.teamIdentifier, known?.item.name, kind.displayName]
            .compactMap { $0 }
    }
}

extension Inventory {
    /// The same inventory with only the items `filter` lets through; groups
    /// left empty are dropped. A search for an owner's name keeps all of
    /// its items (that still pass the toggles).
    public func filtered(by filter: InventoryFilter) -> Inventory {
        guard filter.isActive else { return self }
        let words = filter.words
        func found(_ word: String, in texts: [String]) -> Bool {
            texts.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        var inventory = self
        inventory.groups = groups.compactMap { group in
            let ownerTexts = [group.owner?.name, group.owner?.developerName, group.owner?.bundleIdentifier].compactMap { $0 }
            let items = group.items.filter { item in
                filter.passesToggles(item) && words.allSatisfy { found($0, in: ownerTexts + item.searchableText) }
            }
            return items.isEmpty ? nil : ItemGroup(owner: group.owner, items: items)
        }
        // Files launchd ignores are shown only while searching for them.
        inventory.launchdProblems = filter.toggleCount == 0
            ? launchdProblems.filter { problem in words.allSatisfy { found($0, in: [problem.path, problem.reason]) } }
            : []
        return inventory
    }
}

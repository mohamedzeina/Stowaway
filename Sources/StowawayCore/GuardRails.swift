import Foundation

/// What Stowaway won't touch, and what it says before a change (SW-44).
extension BackgroundItem {
    /// Folders System Integrity Protection keeps even an administrator out of.
    static let protectedFolders = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"]
    /// `/usr/local` is the one part of `/usr` people install into.
    static let unprotectedInsideProtected = ["/usr/local/"]

    /// Whether `path` is in a folder SIP protects.
    static func isInProtectedFolder(_ path: String) -> Bool {
        protectedFolders.contains { path.hasPrefix($0) } && !unprotectedInsideProtected.contains { path.hasPrefix($0) }
    }

    /// Part of macOS: Apple's own, in a folder SIP protects, or marked
    /// restricted on disk. Never switched off or removed.
    public var isProtected: Bool {
        isApple || hasRestrictedFile
            || [plistPath, executablePath, job?.linkDestination].compactMap { $0 }.contains(where: Self.isInProtectedFolder)
    }

    /// Things to know before switching it off or removing it: what stops
    /// working, and whether its app will put it back. Shown with the
    /// confirmation, under the plan's own explanation.
    public func notesBeforeChange(_ change: ChangeKindForNotes, owner: ItemOwner?, ownerAppInstalled: Bool) -> [String] {
        var notes: [String] = []
        if let known {
            notes.append("Without it: " + known.item.ifRemoved)
        } else if let owner {
            let what = owner.kind == .app ? owner.name : "software from \(owner.name)"
            notes.append(scope == .system
                ? "Parts of \(what) that need administrator rights may stop working."
                : "Parts of \(what) may stop working, such as anything it does in the background.")
        } else {
            notes.append("Stowaway doesn't know what it belongs to, so it can't say what will stop working.")
        }
        if ownerAppInstalled, let owner, owner.kind == .app, change == .remove {
            notes.append("\(owner.name) is still installed, so it may add this back the next time it opens. "
                + "To be rid of it for good, uninstall \(owner.name).")
        }
        if ownerAppInstalled, let owner, owner.kind == .app, change == .switchOff {
            notes.append("\(owner.name) may not work fully, or may ask to turn it back on, while it's off.")
        }
        return notes
    }

    public enum ChangeKindForNotes: Sendable, Equatable {
        case switchOff, remove
    }
}

extension Inventory {
    /// The same inventory with `hasRestrictedFile` set for items whose plist
    /// or program carries the SIP `restricted` flag (SW-44).
    public func readingProtection(isRestricted: (String) -> Bool) -> Inventory {
        var inventory = self
        for g in inventory.groups.indices {
            for i in inventory.groups[g].items.indices {
                let item = inventory.groups[g].items[i]
                inventory.groups[g].items[i].hasRestrictedFile =
                    [item.plistPath, item.executablePath].compactMap { $0 }.contains(where: isRestricted)
            }
        }
        return inventory
    }
}

import Foundation

/// Removing a user's launchd job without deleting anything (SW-42): it's
/// stopped, and its plist is moved into Stowaway's own Removed folder with a
/// note of where it came from, so it can be put back (SW-47).
public struct RemovalPlan: Sendable, Equatable {
    public var label: String
    public var title: String
    /// The plist as launchd knows it (a link stays a link).
    public var plistPath: String
    public var domain: String
    /// `bootout`, unless it isn't loaded.
    public var stopStep: SwitchPlan.Step?

    public var explanation: String {
        "It stops now, and its plist moves to Stowaway's Removed folder, so it won't start again. "
            + "Nothing is deleted: you can put it back from the Removed list. "
            + "Whatever relies on it may stop working, and its app may add it again the next time it opens."
    }
}

public enum RemovalRefusal: Error, Sendable, Equatable, CustomStringConvertible {
    case notALaunchdJob
    case apple
    /// Daemons and agents for every user live in `/Library`; removing them
    /// takes an administrator password (SW-43).
    case needsAdmin
    case plistGone

    public var description: String {
        switch self {
        case .notALaunchdJob: "Stowaway can only remove items with a launchd plist of their own, for now."
        case .apple: "It's part of macOS, so Stowaway leaves it alone. macOS protects it, and other things rely on it."
        case .needsAdmin: "It's installed for the whole Mac. Removing those comes later; you can switch it off."
        case .plistGone: "Its plist is already gone."
        }
    }
}

/// One removed item, as its note in the Removed folder records it.
public struct RemovedItem: Sendable, Equatable, Codable, Identifiable {
    /// The entry's folder name in the Removed folder.
    public var id: String
    public var label: String
    public var title: String
    public var originalPath: String
    public var domain: String
    public var removedAt: Date

    /// The plist, inside the entry's folder.
    public func storedPath(in removedFolder: String) -> String {
        "\(removedFolder)/\(id)/\((originalPath as NSString).lastPathComponent)"
    }
}

public enum RemovalOutcome: Sendable, Equatable {
    case done(RemovedItem)
    case failed(String)
}

/// Stowaway's Removed folder, in the user's Application Support.
public func removedFolder(home: String) -> String {
    "\(home)/Library/Application Support/Stowaway/Removed"
}

extension BackgroundItem {
    public func removalPlan(userID: Int) -> Result<RemovalPlan, RemovalRefusal> {
        guard let job, let label = job.label ?? launchdLabel, !label.isEmpty else { return .failure(.notALaunchdJob) }
        if isProtected { return .failure(.apple) }
        guard scope == .user else { return .failure(.needsAdmin) }
        if isGone(job.path) { return .failure(.plistGone) }
        let domain = "gui/\(userID)"
        let stop = runState == .notLoaded
            ? nil
            : SwitchPlan.Step(["bootout", "\(domain)/\(label)"], alreadyDone: ["No such process", "Could not find specified service"])
        return .success(RemovalPlan(label: label, title: title, plistPath: job.path, domain: domain, stopStep: stop))
    }
}

extension RemovalPlan {
    /// Stop it, then move its plist into a new entry in the Removed folder
    /// with a note beside it. If the stop fails nothing is moved; if the move
    /// fails it's left stopped and says so.
    public func perform(on system: System, now: Date = Date()) -> RemovalOutcome {
        if let stopStep {
            do {
                _ = try system.launchctl(stopStep.arguments)
            } catch let SystemError.failed(_, _, message) where stopStep.alreadyDone.contains(where: message.contains) {
                // Not loaded: nothing to stop.
            } catch {
                return .failed("Couldn't stop it, so nothing was moved. \(error)")
            }
        }
        let folder = removedFolder(home: system.homeDirectory)
        let stamp = Self.stamp(now)
        var id = "\(stamp) \(label)"
        var n = 2
        while system.fileExists(atPath: "\(folder)/\(id)") {
            id = "\(stamp) \(label) \(n)"
            n += 1
        }
        let entry = RemovedItem(id: id, label: label, title: title, originalPath: plistPath, domain: domain, removedAt: now)
        do {
            try system.createDirectory(atPath: "\(folder)/\(id)")
            try system.writeFile(try RemovedItem.encoder.encode(entry), atPath: "\(folder)/\(id)/\(RemovedItem.noteName)")
            try system.moveItem(atPath: plistPath, toPath: entry.storedPath(in: folder))
        } catch {
            return .failed("It was stopped, but its plist couldn't be moved, so it may start again at the next login. \(error)")
        }
        return .done(entry)
    }

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        return formatter.string(from: date)
    }
}

extension RemovedItem {
    static let noteName = "Removed by Stowaway.json"

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Everything in the Removed folder, newest first. Entries without a
    /// readable note are skipped.
    public static func list(on system: System) -> [RemovedItem] {
        let folder = removedFolder(home: system.homeDirectory)
        let names = (try? system.contentsOfDirectory(atPath: folder)) ?? []
        return names.compactMap { name in
            system.contents(atPath: "\(folder)/\(name)/\(noteName)").flatMap { try? decoder.decode(RemovedItem.self, from: $0) }
        }
        .filter { system.fileExists(atPath: $0.storedPath(in: folder)) }
        .sorted { $0.removedAt > $1.removedAt }
    }
}

// MARK: - Putting it back (SW-47)

public enum RestoreOutcome: Sendable, Equatable {
    /// Back where it was, and loaded again.
    case done
    /// Back where it was, but launchd wouldn't load it now; it starts at
    /// the next login.
    case backButNotLoaded(String)
    case failed(String)
}

extension RemovedItem {
    /// Move the plist back, load it again, and clear the entry. Refuses if
    /// something is already at the old path (its app may have put a new
    /// copy there), so nothing is overwritten.
    public func restore(on system: System) -> RestoreOutcome {
        let folder = removedFolder(home: system.homeDirectory)
        let stored = storedPath(in: folder)
        guard system.fileExists(atPath: stored) || system.destinationOfSymbolicLink(atPath: stored) != nil else {
            return .failed("Its plist isn't in the Removed folder any more.")
        }
        if system.fileExists(atPath: originalPath) || system.destinationOfSymbolicLink(atPath: originalPath) != nil {
            return .failed("Something is already at \(originalPath), perhaps a new copy from its app, so nothing was changed.")
        }
        do {
            try system.createDirectory(atPath: (originalPath as NSString).deletingLastPathComponent)
            try system.moveItem(atPath: stored, toPath: originalPath)
        } catch {
            return .failed("It couldn't be moved back, so nothing was changed. \(error)")
        }
        // The entry is only Stowaway's note now.
        try? system.removeItem(atPath: "\(folder)/\(id)/\(Self.noteName)")
        try? system.removeItem(atPath: "\(folder)/\(id)")
        do {
            _ = try system.launchctl(["bootstrap", domain, originalPath])
        } catch let SystemError.failed(_, _, message) where message.contains("already loaded") {
            return .done
        } catch {
            return .backButNotLoaded("It's back in place and will start at the next login, but launchd didn't load it now. \(error)")
        }
        return .done
    }
}

import Foundation

/// Removing a launchd job without deleting anything (SW-42, SW-43): it's
/// stopped, and its plist is moved into Stowaway's own Removed folder with a
/// note of where it came from, so it can be put back (SW-47). The user's own
/// agents move as the user; items in `/Library` move behind one
/// administrator password prompt (SW-40).
public struct RemovalPlan: Sendable, Equatable {
    public var label: String
    public var title: String
    /// The plist as launchd knows it (a link stays a link).
    public var plistPath: String
    public var domain: String
    /// `bootout`, unless it isn't loaded.
    public var stopStep: SwitchPlan.Step?
    /// Installed for the whole Mac, in `/Library`: moving it needs root.
    public var needsAdmin: Bool

    public var explanation: String {
        "It stops now, and its plist moves to Stowaway's Removed folder, so it won't start again. "
            + "Nothing is deleted: you can put it back from the Removed list."
            + (needsAdmin ? " It's installed for the whole Mac, so macOS asks for an administrator password." : "")
    }
}

public enum RemovalRefusal: Error, Sendable, Equatable, CustomStringConvertible {
    case notALaunchdJob
    case apple
    case plistGone

    public var description: String {
        switch self {
        case .notALaunchdJob: "Stowaway can only remove items with a launchd plist of their own, for now."
        case .apple: "It's part of macOS, so Stowaway leaves it alone. macOS protects it, and other things rely on it."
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
    /// It came from `/Library`, so putting it back needs root too. Missing
    /// in notes written before SW-43, which were all the user's own.
    public var needsAdmin: Bool?

    /// The plist, inside the entry's folder.
    public func storedPath(in removedFolder: String) -> String {
        "\(removedFolder)/\(id)/\((originalPath as NSString).lastPathComponent)"
    }
}

public enum RemovalOutcome: Sendable, Equatable {
    case done(RemovedItem)
    /// The password prompt was cancelled: nothing changed.
    case cancelled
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
        if isGone(job.path) { return .failure(.plistGone) }
        // Agents for every user still run in each user's own domain.
        let domain = scope == .system ? "system" : "gui/\(userID)"
        let stop = runState == .notLoaded
            ? nil
            : SwitchPlan.Step(["bootout", "\(domain)/\(label)"], alreadyDone: ["No such process", "Could not find specified service"])
        return .success(RemovalPlan(label: label, title: title, plistPath: job.path, domain: domain, stopStep: stop,
                                    needsAdmin: scope != .user))
    }
}

/// An administrator prompt that was cancelled ("User canceled. (-128)").
func isCancelledPrompt(_ error: Error) -> Bool {
    let text = "\(error)"
    return text.contains("-128") || text.range(of: "cancel", options: .caseInsensitive) != nil
}

/// `[ -e path ] || [ -L path ]`: anything there, a broken link included.
private func exists(_ path: String) -> String {
    "{ [ -e \(shellQuoted(path)) ] || [ -L \(shellQuoted(path)) ]; }"
}

extension RemovalPlan {
    /// Stop it, then move its plist into a new entry in the Removed folder
    /// with a note beside it. If the stop fails nothing is moved; if the move
    /// fails it's left stopped and says so.
    public func perform(on system: System, now: Date = Date()) -> RemovalOutcome {
        let folder = removedFolder(home: system.homeDirectory)
        let stamp = Self.stamp(now)
        var id = "\(stamp) \(label)"
        var n = 2
        while system.fileExists(atPath: "\(folder)/\(id)") {
            id = "\(stamp) \(label) \(n)"
            n += 1
        }
        let entry = RemovedItem(id: id, label: label, title: title, originalPath: plistPath, domain: domain,
                                removedAt: now, needsAdmin: needsAdmin ? true : nil)
        return needsAdmin ? performAsAdministrator(entry, folder: folder, on: system) : performAsUser(entry, folder: folder, on: system)
    }

    private func performAsUser(_ entry: RemovedItem, folder: String, on system: System) -> RemovalOutcome {
        if let stopStep {
            do {
                _ = try system.launchctl(stopStep.arguments)
            } catch let SystemError.failed(_, _, message) where stopStep.alreadyDone.contains(where: message.contains) {
                // Not loaded: nothing to stop.
            } catch {
                return .failed("Couldn't stop it, so nothing was moved. \(error)")
            }
        }
        do {
            try writeNote(entry, folder: folder, on: system)
            try system.moveItem(atPath: plistPath, toPath: entry.storedPath(in: folder))
        } catch {
            discardNote(entry, folder: folder, on: system)
            return .failed("It was stopped, but its plist couldn't be moved, so it may start again at the next login. \(error)")
        }
        return .done(entry)
    }

    /// The note is written as the user first (the Removed folder is the
    /// user's), then one script stops the item and moves the plist as root.
    private func performAsAdministrator(_ entry: RemovedItem, folder: String, on system: System) -> RemovalOutcome {
        do {
            try writeNote(entry, folder: folder, on: system)
        } catch {
            return .failed("Stowaway couldn't write to its Removed folder, so nothing was changed. \(error)")
        }
        do {
            try system.runAsAdministrator(adminScript(storedPath: entry.storedPath(in: folder)))
        } catch {
            let moved = system.fileExists(atPath: entry.storedPath(in: folder))
                || system.destinationOfSymbolicLink(atPath: entry.storedPath(in: folder)) != nil
            if !moved { discardNote(entry, folder: folder, on: system) }
            if isCancelledPrompt(error) { return .cancelled }
            return .failed(moved ? "It was moved, but something after that failed. \(error)"
                                 : "Nothing was moved. \(error)")
        }
        return .done(entry)
    }

    /// Stop it (if it's loaded), then move the plist, refusing to overwrite.
    func adminScript(storedPath: String) -> String {
        var lines: [String] = []
        if let stopStep { lines.append(stopStep.shellLine) }
        lines.append("if \(exists(storedPath)); then echo 'Something is already in the Removed folder entry.' >&2; exit 1; fi")
        lines.append("/bin/mv \(shellQuoted(plistPath)) \(shellQuoted(storedPath)) || exit 1")
        return lines.joined(separator: "\n")
    }

    private func writeNote(_ entry: RemovedItem, folder: String, on system: System) throws {
        try system.createDirectory(atPath: "\(folder)/\(entry.id)")
        try system.writeFile(try RemovedItem.encoder.encode(entry), atPath: "\(folder)/\(entry.id)/\(RemovedItem.noteName)")
    }

    private func discardNote(_ entry: RemovedItem, folder: String, on system: System) {
        try? system.removeItem(atPath: "\(folder)/\(entry.id)/\(RemovedItem.noteName)")
        try? system.removeItem(atPath: "\(folder)/\(entry.id)")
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
    /// readable note or without their plist are skipped.
    public static func list(on system: System) -> [RemovedItem] {
        let folder = removedFolder(home: system.homeDirectory)
        let names = (try? system.contentsOfDirectory(atPath: folder)) ?? []
        return names.compactMap { name in
            system.contents(atPath: "\(folder)/\(name)/\(noteName)").flatMap { try? decoder.decode(RemovedItem.self, from: $0) }
        }
        .filter { system.fileExists(atPath: $0.storedPath(in: folder)) || system.destinationOfSymbolicLink(atPath: $0.storedPath(in: folder)) != nil }
        .sorted { $0.removedAt > $1.removedAt }
    }
}

// MARK: - Putting it back (SW-47)

public enum RestoreOutcome: Sendable, Equatable {
    /// Back where it was, and loaded again.
    case done
    /// Back where it was, but launchd wouldn't load it now; it starts at
    /// the next login or restart.
    case backButNotLoaded(String)
    /// The password prompt was cancelled: nothing changed.
    case cancelled
    case failed(String)
}

extension RemovedItem {
    /// launchd wants `/Library` plists owned by root and not writable by others.
    static let notLoadedMarker = "STOWAWAY_NOT_LOADED"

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
        if needsAdmin == true { return restoreAsAdministrator(stored: stored, folder: folder, on: system) }
        do {
            try system.createDirectory(atPath: (originalPath as NSString).deletingLastPathComponent)
            try system.moveItem(atPath: stored, toPath: originalPath)
        } catch {
            return .failed("It couldn't be moved back, so nothing was changed. \(error)")
        }
        clearEntry(folder: folder, on: system)
        do {
            _ = try system.launchctl(["bootstrap", domain, originalPath])
        } catch let SystemError.failed(_, _, message) where message.contains("already loaded") {
            return .done
        } catch {
            return .backButNotLoaded("It's back in place and will start at the next login, but launchd didn't load it now. \(error)")
        }
        return .done
    }

    private func restoreAsAdministrator(stored: String, folder: String, on system: System) -> RestoreOutcome {
        do {
            try system.runAsAdministrator(restoreScript(stored: stored))
        } catch {
            if isCancelledPrompt(error) { return .cancelled }
            let back = system.fileExists(atPath: originalPath) || system.destinationOfSymbolicLink(atPath: originalPath) != nil
            guard back else { return .failed("It couldn't be moved back, so nothing was changed. \(error)") }
            clearEntry(folder: folder, on: system)
            return .backButNotLoaded("It's back in place and will start at the next restart, but launchd didn't load it now.")
        }
        clearEntry(folder: folder, on: system)
        return .done
    }

    /// Move it back as root, give it the owner and mode launchd expects, then
    /// load it. A failed load exits with the marker, after the move.
    func restoreScript(stored: String) -> String {
        let original = shellQuoted(originalPath)
        let folderOfOriginal = shellQuoted((originalPath as NSString).deletingLastPathComponent)
        return [
            "if \(exists(originalPath)); then echo 'Something is already there.' >&2; exit 1; fi",
            "/bin/mkdir -p \(folderOfOriginal) || exit 1",
            "/bin/mv \(shellQuoted(stored)) \(original) || exit 1",
            "/usr/sbin/chown -h root:wheel \(original)",
            "[ -L \(original) ] || /bin/chmod 644 \(original)",
            "out=$(/bin/launchctl bootstrap \(shellQuoted(domain)) \(original) 2>&1) || case \"$out\" in *'already loaded'*) ;; "
                + "*) echo \"\(Self.notLoadedMarker) $out\" >&2; exit 4;; esac",
        ].joined(separator: "\n")
    }

    private func clearEntry(folder: String, on system: System) {
        // The entry is only Stowaway's note now.
        try? system.removeItem(atPath: "\(folder)/\(id)/\(Self.noteName)")
        try? system.removeItem(atPath: "\(folder)/\(id)")
    }
}

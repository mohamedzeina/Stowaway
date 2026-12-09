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
    /// The app or developer it belongs to, kept in the note so the Removed
    /// list and History can say whose it was (SW-48).
    public var ownerName: String? = nil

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
    /// A `/Library` plist that's a link into its app: removing the app is
    /// the way to remove it, and root never moves a link it can't vouch for.
    case linkedSystemPlist
    /// Not directly inside `/Library/LaunchDaemons` or `/Library/LaunchAgents`.
    case unexpectedLocation
    /// Registered from inside its app (SW-45): it comes back whenever the
    /// app runs, so the app is what to remove. It can be switched off.
    case insideApp
    /// An app that opens at login: there's no file of its own to move.
    case opensAtLogin

    public var description: String {
        switch self {
        case .linkedSystemPlist: "Its plist is a link into its app. To remove it, remove the app."
        case .unexpectedLocation: "Its plist isn't directly in a launchd folder, so Stowaway won't move it."
        case .notALaunchdJob: "It isn't something launchd starts, so there's nothing here to remove."
        case .insideApp: "It's part of its app, which registers it again whenever it runs. To remove it, remove the app; to stop it, switch it off."
        case .opensAtLogin: "It's an app that opens at login. To stop that, use Login Items & Extensions in System Settings, or the app's own settings."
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
    /// It came from `/Library`, so it's kept in the root-owned store and
    /// putting it back needs root too. Missing in the user's own notes.
    public var needsAdmin: Bool?
    /// The plist's SHA-256 when it was removed, checked as root before it's
    /// put back (system-wide items only).
    public var sha256: String?
    /// The app or developer it belonged to. Missing in older notes.
    public var ownerName: String? = nil

    /// The plist, inside the entry's folder.
    public func storedPath(in removedFolder: String) -> String {
        "\(removedFolder)/\(id)/\((originalPath as NSString).lastPathComponent)"
    }

    /// The folder this entry lives in: the user's, or the root-owned store.
    public func folder(home: String) -> String {
        needsAdmin == true ? systemRemovedFolder : removedFolder(home: home)
    }
}

public enum RemovalOutcome: Sendable, Equatable {
    case done(RemovedItem)
    /// The password prompt was cancelled: nothing changed.
    case cancelled
    case failed(String)
}

/// Stowaway's Removed folder for the user's own agents, in their
/// Application Support.
public func removedFolder(home: String) -> String {
    "\(home)/Library/Application Support/Stowaway/Removed"
}

/// Where system-wide items go (SW-43): owned by root and readable by all,
/// so the window can list them but nothing running as the user can change
/// what root will later put back into `/Library`.
public let systemRemovedFolder = "/Library/Application Support/Stowaway/Removed"

/// The only folders system-wide plists are moved out of and back into.
let systemLaunchdFolders = ["/Library/LaunchDaemons/", "/Library/LaunchAgents/"]

/// A plist directly inside one of `systemLaunchdFolders`: one plain file
/// name after the folder, no `..`, no further slashes.
func isAllowedSystemPlistPath(_ path: String) -> Bool {
    guard let folder = systemLaunchdFolders.first(where: { path.hasPrefix($0) }) else { return false }
    let name = path.dropFirst(folder.count)
    return !name.isEmpty && !name.contains("/") && name != "." && name != ".." && !name.hasPrefix(".")
}

/// `system` or `gui/<digits>`: the only domains root bootstraps into.
func isAllowedDomain(_ domain: String) -> Bool {
    if domain == "system" { return true }
    guard domain.hasPrefix("gui/") else { return false }
    let uid = domain.dropFirst(4)
    return !uid.isEmpty && uid.allSatisfy(\.isASCII) && uid.allSatisfy(\.isNumber)
}

/// An entry ID: a folder name with no slashes or dots that climb out.
func isAllowedEntryID(_ id: String) -> Bool {
    !id.isEmpty && !id.contains("/") && !id.hasPrefix(".")
}

extension BackgroundItem {
    public func removalPlan(userID: Int) -> Result<RemovalPlan, RemovalRefusal> {
        if kind == .app { return .failure(.opensAtLogin) }
        if isInsideApp { return .failure(isProtected ? .apple : .insideApp) }
        guard let job, let label = job.label ?? launchdLabel, !label.isEmpty else { return .failure(.notALaunchdJob) }
        if isProtected { return .failure(.apple) }
        if isGone(job.path) { return .failure(.plistGone) }
        if scope != .user {
            if job.linkDestination != nil { return .failure(.linkedSystemPlist) }
            if !isAllowedSystemPlistPath(job.path) { return .failure(.unexpectedLocation) }
        }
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
        let folder = needsAdmin ? systemRemovedFolder : removedFolder(home: system.homeDirectory)
        let stamp = Self.stamp(now)
        var id = "\(stamp) \(label)"
        var n = 2
        while system.fileExists(atPath: "\(folder)/\(id)") {
            id = "\(stamp) \(label) \(n)"
            n += 1
        }
        // The ID becomes a folder name in root's script: keep it plain.
        id = id.replacingOccurrences(of: "/", with: "-")
        let entry = RemovedItem(id: id, label: label, title: title, originalPath: plistPath, domain: domain,
                                removedAt: now, needsAdmin: needsAdmin ? true : nil, ownerName: ownerName)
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

    /// One root script does it all, into the root-owned store: checks the
    /// paths, stops the item, moves the plist, records its SHA-256 and writes
    /// the note. Nothing of it is ever in a folder the user can write to.
    private func performAsAdministrator(_ entry: RemovedItem, folder: String, on system: System) -> RemovalOutcome {
        guard isAllowedSystemPlistPath(plistPath), isAllowedDomain(domain), isAllowedEntryID(entry.id) else {
            return .failed("Stowaway won't move a plist from \(plistPath), so nothing was changed.")
        }
        let script: String
        do {
            script = try adminScript(entry: entry)
        } catch {
            return .failed("Stowaway couldn't prepare the change, so nothing was changed. \(error)")
        }
        do {
            try system.runAsAdministrator(script)
        } catch {
            let stored = entry.storedPath(in: folder)
            let moved = system.fileExists(atPath: stored) || system.destinationOfSymbolicLink(atPath: stored) != nil
            if isCancelledPrompt(error) { return .cancelled }
            return .failed(moved ? "It was moved, but something after that failed. \(error)" : "Nothing was moved. \(error)")
        }
        return .done(entry)
    }

    /// The root script for a system-wide removal.
    func adminScript(entry: RemovedItem) throws -> String {
        let store = systemRemovedFolder
        let entryFolder = "\(store)/\(entry.id)"
        let stored = entry.storedPath(in: store)
        let note = "\(entryFolder)/\(RemovedItem.noteName)"
        // The note's hash is filled in by the script itself, from the file it moved.
        let template = String(decoding: try RemovedItem.encoder.encode(entry), as: UTF8.self)
        var lines: [String] = [
            "set -u",
            "case \(shellQuoted(plistPath)) in *'/../'*|*'/..') echo 'Unexpected path.' >&2; exit 2;; esac",
            "case \(shellQuoted(plistPath)) in " + systemLaunchdFolders.map { shellQuoted($0) + "*" }.joined(separator: "|")
                + ") ;; *) echo 'Not a launchd folder.' >&2; exit 2;; esac",
            "if [ -L \(shellQuoted(plistPath)) ] || [ ! -f \(shellQuoted(plistPath)) ]; then echo 'Not a plain file.' >&2; exit 2; fi",
            "/bin/mkdir -p \(shellQuoted(store)) || exit 1",
            "/usr/sbin/chown root:wheel \(shellQuoted((store as NSString).deletingLastPathComponent)) \(shellQuoted(store)) || exit 1",
            "/bin/chmod 755 \(shellQuoted((store as NSString).deletingLastPathComponent)) \(shellQuoted(store)) || exit 1",
            "if \(exists(entryFolder)); then echo 'That Removed entry already exists.' >&2; exit 1; fi",
            "/bin/mkdir -m 755 \(shellQuoted(entryFolder)) || exit 1",
        ]
        if let stopStep { lines.append(stopStep.shellLine) }
        lines += [
            "/bin/mv \(shellQuoted(plistPath)) \(shellQuoted(stored)) || exit 1",
            "/usr/sbin/chown root:wheel \(shellQuoted(stored)) && /bin/chmod 644 \(shellQuoted(stored)) || exit 1",
            "hash=$(/usr/bin/shasum -a 256 \(shellQuoted(stored)) | /usr/bin/cut -d ' ' -f 1) || exit 1",
            // The note: the JSON with the hash added, written by root.
            "/usr/bin/printf '%s' \(shellQuoted(template)) | /usr/bin/sed \"s/^{/{\\\"sha256\\\":\\\"$hash\\\",/\" > \(shellQuoted(note)) || exit 1",
            "/bin/chmod 644 \(shellQuoted(note))",
        ]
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
    /// The user's folder holds only their own agents; an entry there that
    /// claims to need root is ignored, so a note the user can edit never
    /// reaches a root script.
    public static func list(on system: System) -> [RemovedItem] {
        let user = entries(in: removedFolder(home: system.homeDirectory), on: system).filter { $0.needsAdmin != true }
        let root = entries(in: systemRemovedFolder, on: system).filter { $0.needsAdmin == true }
        return (user + root).sorted { $0.removedAt > $1.removedAt }
    }

    private static func entries(in folder: String, on system: System) -> [RemovedItem] {
        let names = (try? system.contentsOfDirectory(atPath: folder)) ?? []
        return names.compactMap { name in
            system.contents(atPath: "\(folder)/\(name)/\(noteName)").flatMap { try? decoder.decode(RemovedItem.self, from: $0) }
        }
        .filter { $0.id == ($0.id as NSString).lastPathComponent && names.contains($0.id) }
        .filter { system.fileExists(atPath: $0.storedPath(in: folder)) || system.destinationOfSymbolicLink(atPath: $0.storedPath(in: folder)) != nil }
    }
}

// MARK: - Putting it back (SW-47)

public enum RestoreOutcome: Sendable, Equatable {
    /// Back where it was, and loaded again.
    case done
    /// Back where it was, but launchd wouldn't load it now; it starts at
    /// the next login or restart.
    case backButNotLoaded(String)
    /// Back where it was, and still switched off (SW-41), as it was when it
    /// was removed: launchd won't load a disabled job, so it wasn't asked to.
    case backAndStillOff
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
        let folder = folder(home: system.homeDirectory)
        let stored = storedPath(in: folder)
        guard system.fileExists(atPath: stored) || system.destinationOfSymbolicLink(atPath: stored) != nil else {
            return .failed("Its plist isn't in the Removed folder any more.")
        }
        if system.fileExists(atPath: originalPath) || system.destinationOfSymbolicLink(atPath: originalPath) != nil {
            return .failed("Something is already at \(originalPath), perhaps a new copy from its app, so nothing was changed.")
        }
        // Switched off before it was removed: launchd still says so, and
        // refuses to load it ("Input/output error"). Put it back as it was.
        let stillOff = system.launchdDomain(domain).map(LaunchdDomain.parse)?.overrides[label] == false
        if needsAdmin == true { return restoreAsAdministrator(stored: stored, folder: folder, load: !stillOff, on: system) }
        do {
            try system.createDirectory(atPath: (originalPath as NSString).deletingLastPathComponent)
            try system.moveItem(atPath: stored, toPath: originalPath)
        } catch {
            return .failed("It couldn't be moved back, so nothing was changed. \(error)")
        }
        clearEntry(folder: folder, on: system)
        if stillOff { return .backAndStillOff }
        do {
            _ = try system.launchctl(["bootstrap", domain, originalPath])
        } catch let SystemError.failed(_, _, message) where message.contains("already loaded") {
            return .done
        } catch {
            return .backButNotLoaded("It's back in place and will start at the next login, but launchd didn't load it now. \(error)")
        }
        return .done
    }

    private func restoreAsAdministrator(stored: String, folder: String, load: Bool, on system: System) -> RestoreOutcome {
        guard isAllowedSystemPlistPath(originalPath), isAllowedDomain(domain), isAllowedEntryID(id), let sha256,
              sha256.count == 64, sha256.allSatisfy(\.isHexDigit) else {
            return .failed("This entry doesn't look like one Stowaway made, so nothing was changed.")
        }
        do {
            try system.runAsAdministrator(restoreScript(stored: stored, sha256: sha256, load: load))
        } catch {
            if isCancelledPrompt(error) { return .cancelled }
            let back = system.fileExists(atPath: originalPath) || system.destinationOfSymbolicLink(atPath: originalPath) != nil
            guard back else { return .failed("It couldn't be moved back, so nothing was changed. \(error)") }
            return .backButNotLoaded("It's back in place and will start at the next restart, but launchd didn't load it now.")
        }
        return load ? .done : .backAndStillOff
    }

    /// The root script for putting a system-wide item back. It checks, as
    /// root, everything it's about to trust: the paths, the domain, that the
    /// stored plist is a plain root-owned file and that its SHA-256 matches.
    /// Then it moves it back with the owner and mode launchd expects, clears
    /// the entry, and loads it (unless it's switched off); a failed load
    /// exits with the marker.
    func restoreScript(stored: String, sha256: String, load: Bool = true) -> String {
        let original = shellQuoted(originalPath)
        let entryFolder = (stored as NSString).deletingLastPathComponent
        let lines = [
            "set -u",
            "owner_of() { /usr/bin/stat -f %u \"$1\"; }",
            "case \(original) in *'/../'*|*'/..') echo 'Unexpected path.' >&2; exit 2;; esac",
            "case \(original) in " + systemLaunchdFolders.map { shellQuoted($0) + "*" }.joined(separator: "|")
                + ") ;; *) echo 'Not a launchd folder.' >&2; exit 2;; esac",
            "case \(shellQuoted(domain)) in system|gui/[0-9]*) ;; *) echo 'Unexpected domain.' >&2; exit 2;; esac",
            "if [ -L \(shellQuoted(stored)) ] || [ ! -f \(shellQuoted(stored)) ]; then echo 'Not a plain file.' >&2; exit 2; fi",
            "[ \"$(owner_of \(shellQuoted(stored)))\" = 0 ] || { echo 'Not owned by root.' >&2; exit 2; }",
            "[ \"$(/usr/bin/shasum -a 256 \(shellQuoted(stored)) | /usr/bin/cut -d ' ' -f 1)\" = \(shellQuoted(sha256)) ] "
                + "|| { echo 'It changed since it was removed.' >&2; exit 2; }",
            "if \(exists(originalPath)); then echo 'Something is already there.' >&2; exit 1; fi",
            "/bin/mv \(shellQuoted(stored)) \(original) || exit 1",
            "/usr/sbin/chown root:wheel \(original)",
            "/bin/chmod 644 \(original)",
            "/bin/rm -f \(shellQuoted("\(entryFolder)/\(Self.noteName)"))",
            "/bin/rmdir \(shellQuoted(entryFolder))",
        ]
        let loadLine = "out=$(/bin/launchctl bootstrap \(shellQuoted(domain)) \(original) 2>&1) || case \"$out\" in *'already loaded'*) ;; "
            + "*) echo \"\(Self.notLoadedMarker) $out\" >&2; exit 4;; esac"
        return (lines + (load ? [loadLine] : [])).joined(separator: "\n")
    }

    private func clearEntry(folder: String, on system: System) {
        // The entry is only Stowaway's note now.
        try? system.removeItem(atPath: "\(folder)/\(id)/\(Self.noteName)")
        try? system.removeItem(atPath: "\(folder)/\(id)")
    }
}

import Foundation

/// One thing that starts or runs in the background (SW-12): a BTM record
/// matched to its launchd plist, or either one on its own. BTM records that
/// are apps or developers are the `ItemOwner`s items are grouped under, the
/// way System Settings groups them; an enabled app record is also an item
/// of its own, the app opening at login.
public struct BackgroundItem: Sendable, Equatable, Identifiable {
    public enum Source: Sendable, Equatable {
        /// A BTM record and the plist it points to.
        case both
        /// Only a BTM record: a modern item inside an app, or a plist that's gone.
        case btmOnly
        /// Only a plist: the dump wasn't read, or it doesn't list this job.
        case launchdOnly
    }

    /// The BTM identifier (`16.com.example.daemon`), or `plist:` and the
    /// plist's path for a job the dump doesn't list.
    public var id: String
    public var name: String
    public var kind: BTMItemType.Kind
    /// A plist in a LaunchAgents or LaunchDaemons folder, rather than
    /// something registered from inside an app.
    public var isLegacy: Bool
    /// The dump's user groups this item appears in (`-2`, `0`, `501`).
    public var uids: [Int]
    public var record: BTMRecord?
    public var job: LaunchdJob?
    /// The plist, as an absolute path (paths inside an app are resolved
    /// against the app).
    public var plistPath: String?
    /// The program it runs, as an absolute path when it can be resolved.
    public var executablePath: String?
    /// For items that are a bundle rather than a plist (login items,
    /// Spotlight and Quick Look plug-ins, apps that open at login): the
    /// bundle's path, resolved against the app.
    public var bundlePath: String?
    /// The identifier of the app or developer it belongs to.
    public var ownerIdentifier: String?
    /// Why the plist the record points to couldn't be read, if it couldn't.
    public var plistProblem: String?
    /// How the owner was guessed, when no BTM record names it (SW-20).
    public var ownerGuess: OwnerGuess?
    /// Files it needs that aren't there (SW-22); empty until
    /// `Inventory.findingOrphans` has looked.
    public var missingFiles: [MissingFile] = []
    /// Who signed `signedPath` (SW-21); `nil` until
    /// `Inventory.readingSignatures` has looked, or if it couldn't be read.
    public var signature: Signature?
    /// Whether it's running now (SW-24); `nil` when it can't be known or
    /// doesn't apply (plug-ins).
    public var runState: RunState?
    /// launchd's own override for its label: `false` after `launchctl
    /// disable` (SW-41), `true` after `enable`, `nil` when there's none.
    public var launchdOverride: Bool?
    /// Its plist or program has the SIP `restricted` flag (SW-44).
    public var hasRestrictedFile = false
    /// Its entry in the list of known items, if it has one (SW-25).
    public var known: KnownMatch?

    public init(id: String, name: String, kind: BTMItemType.Kind, isLegacy: Bool, uids: [Int] = [],
                record: BTMRecord? = nil, job: LaunchdJob? = nil, plistPath: String? = nil,
                executablePath: String? = nil, bundlePath: String? = nil, ownerIdentifier: String? = nil,
                plistProblem: String? = nil, ownerGuess: OwnerGuess? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isLegacy = isLegacy
        self.uids = uids
        self.record = record
        self.job = job
        self.plistPath = plistPath
        self.executablePath = executablePath
        self.bundlePath = bundlePath
        self.ownerIdentifier = ownerIdentifier
        self.plistProblem = plistProblem
        self.ownerGuess = ownerGuess
    }

    public var source: Source {
        switch (record, job) {
        case (.some, .some): .both
        case (.some, .none): .btmOnly
        default: .launchdOnly
        }
    }

    /// The BTM state, when the dump lists it. "Allowed" is the System Settings switch.
    public var disposition: BTMDisposition? { record?.disposition }

    /// Who it runs for (SW-15).
    public enum Scope: Sendable, Equatable {
        /// Only the current user: `~/Library/LaunchAgents`, items inside
        /// apps, apps that open at login.
        case user
        /// Every user who logs in: `/Library/LaunchAgents`.
        case allUsers
        /// The whole Mac, as root: `/Library/LaunchDaemons`. Changing it
        /// needs an admin password (SW-40).
        case system
    }

    public var scope: Scope {
        if let job {
            switch job.domain {
            case .daemon: return .system
            case .globalAgent: return .allUsers
            case .userAgent: return .user
            }
        }
        if kind == .daemon { return .system }
        if isLegacy, let plistPath, plistPath.hasPrefix("/Library/LaunchAgents/") { return .allUsers }
        return .user
    }
}

/// The app or developer a group of items belongs to.
public struct ItemOwner: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case app
        case developer
        /// A developer record with no developer name: unsigned software.
        /// System Settings lists each item under one as an entry of its own,
        /// so `Inventory` does too, each in a group named after the item.
        case unidentifiedDeveloper
    }

    /// The BTM identifier: `2.com.example.app` for apps, a name for developers.
    public var identifier: String
    public var name: String
    public var kind: Kind
    public var bundleIdentifier: String?
    /// For apps, the app bundle's path.
    public var appPath: String?
    public var developerName: String?
    public var teamIdentifier: String?
    /// The owner's own record, or `nil` when items name a parent the dump
    /// doesn't list (Apple's apps, for background app refresh).
    public var record: BTMRecord?

    public init(identifier: String, name: String, kind: Kind, bundleIdentifier: String? = nil,
                appPath: String? = nil, developerName: String? = nil, teamIdentifier: String? = nil,
                record: BTMRecord? = nil) {
        self.identifier = identifier
        self.name = name
        self.kind = kind
        self.bundleIdentifier = bundleIdentifier
        self.appPath = appPath
        self.developerName = developerName
        self.teamIdentifier = teamIdentifier
        self.record = record
    }
}

/// Items under one owner. `owner` is `nil` for items with no known owner,
/// which are always the last group; SW-20 will guess owners for them.
public struct ItemGroup: Sendable, Equatable {
    public var owner: ItemOwner?
    public var items: [BackgroundItem]

    public init(owner: ItemOwner?, items: [BackgroundItem]) {
        self.owner = owner
        self.items = items
    }
}

/// Everything Stowaway found, merged and grouped.
public struct Inventory: Sendable, Equatable {
    public var groups: [ItemGroup]
    /// Lines of the dump that couldn't be read (`BTMDump.warnings`).
    public var dumpWarnings: [String]
    /// Plists that couldn't be read and that no record points to.
    public var launchdProblems: [LaunchdProblem]
    /// Items in other users' groups of the dump, which aren't shown (SW-15).
    public var otherUsersItemCount: Int
    /// Whether the BTM dump was read. Without it, only the launchd
    /// folders' jobs are listed: no items inside apps, no states.
    public var includesDump: Bool
    /// Why the dump was asked for but couldn't be used (SW-16).
    public var dumpProblem: DumpProblem?

    public init(groups: [ItemGroup] = [], dumpWarnings: [String] = [], launchdProblems: [LaunchdProblem] = [],
                otherUsersItemCount: Int = 0, includesDump: Bool = false, dumpProblem: DumpProblem? = nil) {
        self.groups = groups
        self.dumpWarnings = dumpWarnings
        self.launchdProblems = launchdProblems
        self.otherUsersItemCount = otherUsersItemCount
        self.includesDump = includesDump
        self.dumpProblem = dumpProblem
    }

    public var items: [BackgroundItem] { groups.flatMap(\.items) }
}

/// Why the BTM dump couldn't be used, so the list falls back to the
/// launchd folders (SW-16).
public enum DumpProblem: Sendable, Equatable, CustomStringConvertible {
    /// The password dialog was cancelled.
    case cancelled
    /// `sfltool` couldn't be run, or failed.
    case failed(String)
    /// `sfltool` succeeded but printed nothing.
    case empty
    /// It printed something, but no records could be read from it.
    case unreadable(warnings: Int)

    public var description: String {
        switch self {
        case .cancelled: "the password dialog was cancelled"
        case let .failed(reason): reason
        case .empty: "sfltool dumpbtm printed nothing"
        case let .unreadable(warnings): "sfltool dumpbtm printed something Stowaway couldn't read (\(warnings) unreadable line\(warnings == 1 ? "" : "s"))"
        }
    }
}

// MARK: - Merging

extension Inventory {
    /// Merge the BTM dump (or `nil` when it couldn't be read, SW-16) with
    /// the launchd folders. Pure: touches no files.
    ///
    /// A legacy record is matched to a job by the plist's path (or where a
    /// link points), and failing that by label, within the same kind of
    /// folder. A record listed under several users is one item. Jobs no
    /// record matches become items of their own.
    ///
    /// The dump writes home folders as `/Users/<user ID>` (`/Users/501/…`),
    /// which don't exist; `homes` maps user IDs to their real home folders
    /// so those paths can be put right.
    ///
    /// With `currentUserID`, the dump's groups for other users are left out
    /// and only counted: the current user's items and the system-wide ones
    /// (`-2` and `0`) are shown, as in System Settings (SW-15).
    ///
    /// With `apps`, owners get the names Finder shows ("Zoom", not `zoom.us`),
    /// and items no record owns are given an owner when the program is
    /// inside an installed app or the label matches one app's bundle
    /// identifier (SW-20).
    public static func merge(dump: BTMDump?, scan: LaunchdScan, homes: [Int: String] = [:],
                             currentUserID: Int? = nil, apps: AppCatalog = .none) -> Inventory {
        var dump = dump
        var otherUsersItemCount = 0
        if let currentUserID, let full = dump {
            let isOther: (BTMUserGroup) -> Bool = { $0.uid > 0 && $0.uid != currentUserID }
            otherUsersItemCount = uniqueRecords(BTMDump(groups: full.groups.filter(isOther)))
                .filter { record, _ in !isOwner(record) || opensAtLogin(record) }.count
            dump?.groups.removeAll(where: isOther)
        }
        let records = (dump.map(uniqueRecords) ?? []).map { record, uids in
            (withHomes(record, homes), uids)
        }
        var owners = findOwners(records).mapValues { described($0, apps) }
        var matcher = JobMatcher(scan.jobs)
        var problemsByPath = Dictionary(scan.problems.map { (standardized($0.path), $0) }, uniquingKeysWith: { a, _ in a })

        var items: [BackgroundItem] = []
        for (record, uids) in records where !isOwner(record) {
            let ownerID = parentIdentifier(of: record, in: records)
            let appPath = ownerID.flatMap { owners[$0]?.appPath }
            let kind = record.type?.kind ?? .unknown
            let isLegacy = record.type?.isLegacy ?? record.flags?.isLegacy ?? false
            let url = record.url.map { resolve($0, in: appPath) }
            let job = isLegacy ? matcher.take(plist: url, label: label(of: record), kind: kind) : nil
            let plistPath = job?.path ?? url.flatMap { $0.hasSuffix(".plist") ? $0 : nil }
            let problem = plistPath.flatMap { problemsByPath.removeValue(forKey: standardized($0)) }
            items.append(BackgroundItem(
                id: record.identifier ?? record.uuid ?? url ?? record.name ?? "record",
                name: record.name ?? label(of: record) ?? url.map(fileName) ?? "Unnamed item",
                kind: kind,
                isLegacy: isLegacy,
                uids: uids,
                record: record,
                job: job,
                plistPath: plistPath,
                executablePath: record.executablePath.map { resolve($0, in: appPath) } ?? job?.executable,
                bundlePath: url.flatMap { $0.hasSuffix(".plist") ? nil : $0 },
                ownerIdentifier: ownerID,
                plistProblem: problem?.reason
            ))
        }
        // Parents the dump names but doesn't list, like 2.com.apple.weather.
        for id in Set(items.compactMap(\.ownerIdentifier)) where owners[id] == nil {
            owners[id] = described(placeholderOwner(id), apps)
        }
        // An enabled app record is the app itself opening at login (seen on
        // macOS 27.2: such records have nothing under them). Disabled ones
        // are only parents.
        for (record, uids) in records where opensAtLogin(record) {
            guard let id = record.identifier, let owner = owners[id] else { continue }
            items.append(BackgroundItem(id: id, name: owner.name, kind: .app, isLegacy: false, uids: uids,
                                        record: record, bundlePath: owner.appPath, ownerIdentifier: id))
        }
        for job in matcher.remaining {
            items.append(BackgroundItem(
                id: "plist:" + job.path,
                name: job.label ?? fileName(job.path),
                kind: job.domain == .daemon ? .daemon : .agent,
                isLegacy: true,
                job: job,
                plistPath: job.path,
                executablePath: job.executable
            ))
        }
        // Owners for items no record owns.
        for index in items.indices where items[index].ownerIdentifier == nil {
            let item = items[index]
            let label = item.job?.label ?? item.record.flatMap(label(of:))
            guard let (app, guess) = apps.guessOwner(executable: item.executablePath, label: label) else { continue }
            let id = app.bundleIdentifier.map { "2." + $0 } ?? app.path
            if owners[id] == nil {
                owners[id] = ItemOwner(identifier: id, name: app.name, kind: .app,
                                       bundleIdentifier: app.bundleIdentifier, appPath: app.path)
            }
            items[index].ownerIdentifier = id
            items[index].ownerGuess = guess
        }

        return Inventory(
            groups: group(items, owners: owners),
            dumpWarnings: dump?.warnings ?? [],
            launchdProblems: scan.problems.filter { problemsByPath[standardized($0.path)] != nil },
            otherUsersItemCount: otherUsersItemCount,
            includesDump: dump != nil
        )
    }

    /// Records in dump order, one per identifier, with every user group
    /// each appears in.
    private static func uniqueRecords(_ dump: BTMDump) -> [(BTMRecord, [Int])] {
        var result: [(BTMRecord, [Int])] = []
        var index: [String: Int] = [:]
        for group in dump.groups {
            for record in group.records {
                guard let key = record.identifier else {
                    result.append((record, [group.uid]))
                    continue
                }
                if let at = index[key] {
                    if !result[at].1.contains(group.uid) { result[at].1.append(group.uid) }
                } else {
                    index[key] = result.count
                    result.append((record, [group.uid]))
                }
            }
        }
        return result
    }

    /// The record with `/Users/<user ID>/` in its paths replaced by that
    /// user's real home folder, when `homes` knows it.
    private static func withHomes(_ record: BTMRecord, _ homes: [Int: String]) -> BTMRecord {
        guard !homes.isEmpty else { return record }
        func fix(_ path: String?) -> String? {
            guard let path, path.hasPrefix("/Users/") else { return path }
            let rest = path.dropFirst("/Users/".count)
            let id = rest.prefix { $0 != "/" }
            guard let uid = Int(id), let home = homes[uid] else { return path }
            return home + rest.dropFirst(id.count)
        }
        var record = record
        record.url = fix(record.url)
        record.executablePath = fix(record.executablePath)
        return record
    }

    private static func opensAtLogin(_ record: BTMRecord) -> Bool {
        record.type?.kind == .app && record.disposition?.isEnabled == true
    }

    private static func isOwner(_ record: BTMRecord) -> Bool {
        [.app, .developer].contains(record.type?.kind)
    }

    /// Owners by identifier: every app and developer record.
    private static func findOwners(_ records: [(BTMRecord, [Int])]) -> [String: ItemOwner] {
        var owners: [String: ItemOwner] = [:]
        for (record, _) in records where isOwner(record) {
            guard let id = record.identifier else { continue }
            let isApp = record.type?.kind == .app
            owners[id] = ItemOwner(
                identifier: id,
                name: record.name ?? record.bundleIdentifier ?? strippedIdentifier(id),
                kind: isApp ? .app : record.developerName == nil ? .unidentifiedDeveloper : .developer,
                bundleIdentifier: record.bundleIdentifier,
                appPath: isApp ? record.url : nil,
                developerName: record.developerName,
                teamIdentifier: record.teamIdentifier,
                record: record
            )
        }
        return owners
    }

    /// `Parent Identifier`, or else the owner whose embedded list names it.
    private static func parentIdentifier(of record: BTMRecord, in records: [(BTMRecord, [Int])]) -> String? {
        if let parent = record.parentIdentifier { return parent }
        guard let id = record.identifier else { return nil }
        return records.first { isOwner($0.0) && $0.0.embeddedItemIdentifiers.contains(id) }?.0.identifier
    }

    private static func group(_ items: [BackgroundItem], owners: [String: ItemOwner]) -> [ItemGroup] {
        var byOwner: [String: [BackgroundItem]] = [:]
        var unowned: [BackgroundItem] = []
        for item in items {
            if let id = item.ownerIdentifier { byOwner[id, default: []].append(item) } else { unowned.append(item) }
        }
        let byName: (BackgroundItem, BackgroundItem) -> Bool = {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        var groups: [ItemGroup] = byOwner.flatMap { id, items -> [ItemGroup] in
            let owner = owners[id] ?? placeholderOwner(id)
            guard owner.kind == .unidentifiedDeveloper else {
                return [ItemGroup(owner: owner, items: items.sorted(by: byName))]
            }
            return items.map { item in
                var named = owner
                named.name = item.name
                return ItemGroup(owner: named, items: [item])
            }
        }
        groups.sort { a, b in
            let order = a.owner!.name.localizedStandardCompare(b.owner!.name)
            return order == .orderedSame ? a.owner!.identifier < b.owner!.identifier : order == .orderedAscending
        }
        if !unowned.isEmpty { groups.append(ItemGroup(owner: nil, items: unowned.sorted(by: byName))) }
        return groups
    }

    /// An owner the dump names but doesn't list, like `2.com.apple.weather`.
    /// An app owner with the name Finder shows, and its path when the dump
    /// didn't say. A recorded path is kept even if the app is gone (SW-22).
    private static func described(_ owner: ItemOwner, _ apps: AppCatalog) -> ItemOwner {
        guard owner.kind == .app else { return owner }
        let app = owner.appPath.flatMap(apps.app(atPath:)) ?? owner.bundleIdentifier.flatMap(apps.app(bundleIdentifier:))
        guard let app else { return owner }
        var owner = owner
        owner.name = app.name
        if owner.appPath == nil { owner.appPath = app.path }
        if owner.bundleIdentifier == nil { owner.bundleIdentifier = app.bundleIdentifier }
        return owner
    }

    private static func placeholderOwner(_ id: String) -> ItemOwner {
        let isApp = typeValue(of: id) == 0x2
        return ItemOwner(identifier: id, name: strippedIdentifier(id), kind: isApp ? .app : .developer,
                         bundleIdentifier: isApp ? strippedIdentifier(id) : nil)
    }
}

/// Hands out each launchd job at most once.
private struct JobMatcher {
    private var jobs: [LaunchdJob]
    private var taken: Set<Int> = []

    init(_ jobs: [LaunchdJob]) { self.jobs = jobs }

    var remaining: [LaunchdJob] { jobs.indices.filter { !taken.contains($0) }.map { jobs[$0] } }

    mutating func take(plist: String?, label: String?, kind: BTMItemType.Kind) -> LaunchdJob? {
        let free = jobs.indices.filter { !taken.contains($0) }
        let byPath = plist.map(standardized).flatMap { path in
            free.first { standardized(jobs[$0].path) == path || jobs[$0].linkDestination.map(standardized) == path }
        }
        let byLabel = label.flatMap { label in
            free.first { jobs[$0].label == label && fits(jobs[$0].domain, kind) }
        }
        guard let index = byPath ?? byLabel else { return nil }
        taken.insert(index)
        return jobs[index]
    }

    /// Agents live in the LaunchAgents folders, daemons in LaunchDaemons.
    private func fits(_ domain: LaunchdFolder.Domain, _ kind: BTMItemType.Kind) -> Bool {
        switch kind {
        case .daemon: domain == .daemon
        case .agent: domain != .daemon
        default: true
        }
    }
}

// MARK: - Helpers

/// "16.com.example.daemon" → 16; nil when there's no number in front.
private func typeValue(of identifier: String) -> Int? {
    guard let dot = identifier.firstIndex(of: ".") else { return nil }
    return Int(identifier[..<dot])
}

/// "16.com.example.daemon" → "com.example.daemon"; other identifiers as they are.
private func strippedIdentifier(_ identifier: String) -> String {
    guard typeValue(of: identifier) != nil, let dot = identifier.firstIndex(of: ".") else { return identifier }
    return String(identifier[identifier.index(after: dot)...])
}

/// The launchd label a legacy record's identifier carries.
private func label(of record: BTMRecord) -> String? {
    record.identifier.flatMap { typeValue(of: $0) != nil ? strippedIdentifier($0) : nil }
}

/// Paths in the dump inside an app (`Contents/…`) are relative to the app.
private func resolve(_ path: String, in appPath: String?) -> String {
    guard !path.hasPrefix("/"), let appPath else { return path }
    return (appPath as NSString).appendingPathComponent(path)
}

private func standardized(_ path: String) -> String { (path as NSString).standardizingPath }

private func fileName(_ path: String) -> String { (path as NSString).lastPathComponent }

// MARK: - Orphans (SW-22)

/// A file an item needs that isn't there.
public struct MissingFile: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// The owner app: it was deleted, or moved since it registered.
        case app
        /// The program the item runs.
        case program
        /// The launchd plist a BTM record points to.
        case plist
        /// The login item, plug-in or app bundle itself.
        case bundle
    }

    public var kind: Kind
    public var path: String

    public init(_ kind: Kind, _ path: String) {
        self.kind = kind
        self.path = path
    }
}

extension BackgroundItem {
    /// Left behind by something that's gone: the main thing people want to
    /// clean up (SW-22). Set by `Inventory.findingOrphans`.
    public var isOrphan: Bool { !missingFiles.isEmpty }
}

extension Inventory {
    /// The same inventory with `missingFiles` filled in for every item,
    /// checking files with `exists`. A file inside a missing app isn't
    /// listed again; relative paths and bare command names aren't checked.
    public func findingOrphans(exists: (String) -> Bool) -> Inventory {
        var inventory = self
        for g in inventory.groups.indices {
            let appPath = inventory.groups[g].owner.flatMap { $0.kind == .app ? $0.appPath : nil }
            let appGone = appPath.map { !exists($0) } ?? false
            for i in inventory.groups[g].items.indices {
                let item = inventory.groups[g].items[i]
                var missing: [MissingFile] = []
                if appGone, let appPath { missing.append(MissingFile(.app, appPath)) }
                let insideGoneApp: (String) -> Bool = { path in
                    appGone && appPath.map { path == $0 || path.hasPrefix($0 + "/") } == true
                }
                let candidates: [(MissingFile.Kind, String?)] = [
                    (.bundle, item.bundlePath),
                    // A plist that's there but unreadable has `plistProblem` instead.
                    (.plist, item.plistProblem == nil ? item.plistPath : nil),
                    (.program, item.executablePath),
                ]
                for case let (kind, path?) in candidates where path.hasPrefix("/") && !insideGoneApp(path) && !exists(path) {
                    if !missing.contains(MissingFile(kind, path)) { missing.append(MissingFile(kind, path)) }
                }
                inventory.groups[g].items[i].missingFiles = missing
            }
        }
        return inventory
    }
}
